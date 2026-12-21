#!/usr/bin/env python3
"""Release Autosubmit SIM/DN splits day-by-day as storyline forcing data lands.

Assumes CHUNKSIZEUNIT=month, CHUNKSIZE=1 and SPLITSIZEUNIT=day, SPLITSIZE=1, so
chunk N is a calendar month and split K is day K of it. DATELIST must be the
1st of a month. Job names are {EXPID}_{DATELIST}_{member}_{chunk}_{split}_{TYPE}.

Forcing files are rlxmlsh<YYYYMMDDHHMM>, HH in 00/06/12/18: four per day, all
the same size at a given resolution. Day D is released once its records and
those of day D+1 are on the HPC.

A release is installed as pkl/updated_list_<EXPID>.txt, which Autosubmit applies
mid-loop on a live run and at startup on a stopped one, so no lock is needed.
Run this under Autosubmit's own python: reading pkl/job_list_<EXPID>.pkl needs
the autosubmit package.

Exit codes: 0 released or nothing to do, 1 configuration error, 2 the
forcing-data probe failed (which is not the same as "no new data").
"""

from __future__ import annotations

import argparse
import os
import pickle
import re
import subprocess
import sys
import time
from collections import Counter, defaultdict
from datetime import date, timedelta
from pathlib import Path

from ruamel.yaml import YAML

FORCING_PREFIX = "rlxmlsh"
FORCING_HOURS = ("00", "06", "12", "18")

# Only `end-to-end` defines DN jobs, and there DN is gated with SIM: AS 4.1.16
# ranks SUSPENDED above RUNNING, so a suspended SIM would satisfy DN's
# "STATUS: RUNNING" dependency and release the DN chain early.
GATED_JOB_TYPES = ("SIM",)
JOB_TYPES_BY_WORKFLOW = {"end-to-end": ("SIM", "DN")}

# Autosubmit's Status constants, as stored in the job-list pkl.
STATUS_BY_VALUE = {
    -3: "SUSPENDED",
    -2: "UNKNOWN",
    -1: "FAILED",
    0: "WAITING",
    1: "READY",
    2: "SUBMITTED",
    3: "QUEUING",
    4: "RUNNING",
    5: "COMPLETED",
    6: "HELD",
    7: "PREPARED",
    8: "SKIPPED",
    9: "DELAYED",
}


class ProbeError(RuntimeError):
    """The forcing-data probe could not be run (not: found no data)."""


def _parse_date(s: str) -> date:
    return date(int(s[:4]), int(s[4:6]), int(s[6:8]))


def chunk_split(sim_start: date, day: date) -> tuple[int, int]:
    """(chunk, split) of *day*: months since *sim_start* plus one, day of month."""
    months = (day.year - sim_start.year) * 12 + day.month - sim_start.month
    return months + 1, day.day


def listed_job_names(
    expid: str,
    members: list[str],
    job_types: list[str],
    sim_start: date,
    first_day: date,
    last_day: date,
    listed: dict[str, str],
) -> dict[date, list[str]]:
    """Gated job names per day, up to the first day the job list lacks one of.

    The job list, not NUMCHUNKS, is what says where the experiment ends.
    """
    names_by_day: dict[date, list[str]] = {}
    day = first_day
    while day <= last_day:
        chunk, split = chunk_split(sim_start, day)
        names = [
            f"{expid}_{sim_start:%Y%m%d}_{member}_{chunk}_{split}_{job_type}"
            for member in members
            for job_type in job_types
        ]
        if not all(name in listed for name in names):
            break
        names_by_day[day] = names
        day += timedelta(days=1)
    return names_by_day


def read_frontier_state(state_file: Path) -> date | None:
    """Last released day from the state file, or None when absent/invalid."""
    try:
        return _parse_date(state_file.read_text().strip())
    except (OSError, ValueError):
        return None


def write_frontier_state(state_file: Path, frontier: date) -> None:
    state_file.parent.mkdir(parents=True, exist_ok=True)
    state_file.write_text(frontier.strftime("%Y%m%d") + "\n")


def init_pause(
    expid: str,
    dry_run: bool = False,
    as_cmd: str = "autosubmit",
    job_types: tuple[str, ...] = GATED_JOB_TYPES,
) -> bool:
    """Suspend every gated job, whatever its status: fresh experiments only.

    One ``setstatus -ft <type>`` per type, since Autosubmit 4.1.16 takes a
    single filter flag per call.
    """
    for job_type in job_types:
        cmd = [as_cmd, "setstatus", expid, "-t", "SUSPENDED", "-ft", job_type]
        cmd += ["-np", "-s"]
        if dry_run:
            print(f"[dry-run] {' '.join(cmd)}")
            continue
        print(f"$ {' '.join(cmd)}")
        if subprocess.run(cmd).returncode != 0:
            return False
    return True


def _section_keys(data: dict, section: str, keys: tuple[str, ...]) -> dict[str, str]:
    """Scalar *keys* of *section*, without the unset and the unresolved.

    A value still carrying a `%PLACEHOLDER%` would reach ssh verbatim.
    """
    block = data.get(section) or {}
    found = {}
    for key in keys:
        value = block.get(key)
        if value in (None, "", [], {}):
            continue
        text = (
            " ".join(str(item) for item in value)
            if isinstance(value, (list, tuple))
            else str(value)
        )
        if "%" not in text:
            found[key] = text
    return found


def platform_host(data: dict) -> str:
    """ssh alias of `DEFAULT.HPCARCH`'s platform (`PLATFORMS.<HPCARCH>.HOST`).

    Never the `-TRANSFER` platform: on MN5 that is the datamover, not a login node.
    """
    arch = _section_keys(data, "DEFAULT", ("HPCARCH",)).get("HPCARCH", "")
    if not arch:
        return ""
    return _section_keys(data.get("PLATFORMS") or {}, arch, ("HOST",)).get("HOST", "")


def experiment_settings(expid: str, basepath: str) -> dict[str, str]:
    """What the release reads from *expid*'s config; unresolved keys are absent."""
    conf = Path(basepath) / expid / "conf"
    # experiment_data.yml is the config as `autosubmit create` resolved it;
    # main.yml only serves an experiment that has not been created yet.
    candidates = (conf / "metadata" / "experiment_data.yml", conf / "main.yml")
    path = next((p for p in candidates if p.is_file()), None)
    if path is None:
        print(
            "ERROR: neither conf/metadata/experiment_data.yml nor conf/main.yml "
            f"under {conf.parent}",
            file=sys.stderr,
        )
        return {}
    try:
        with open(path) as handle:
            data = YAML(typ="safe").load(handle) or {}
    except Exception as err:
        print(f"ERROR: cannot parse {path}: {err}", file=sys.stderr)
        return {}
    settings = {"SOURCE": str(path)}
    # NUMCHUNKS only bounds the tick's forcing request; the release ends with
    # the job list.
    settings.update(
        _section_keys(data, "EXPERIMENT", ("DATELIST", "MEMBERS", "NUMCHUNKS"))
    )
    # `_` is accepted for `-`, so a hand-written end_to_end still gates DN.
    workflow = _section_keys(data, "RUN", ("WORKFLOW",)).get("WORKFLOW", "")
    settings["JOB_TYPES"] = " ".join(
        JOB_TYPES_BY_WORKFLOW.get(workflow.lower().replace("_", "-"), GATED_JOB_TYPES)
    )
    model = _section_keys(data, "MODEL", ("INPUTS", "GRID_ATM"))
    if len(model) == 2:
        settings["DATA_DIR"] = (
            f"{model['INPUTS'].rstrip('/')}/storyline_forcing/{model['GRID_ATM']}"
        )
    host = platform_host(data)
    if host:
        settings["DATA_HOST"] = host
    return settings


def datelist_day(datelist: str) -> str:
    """The first YYYYMMDD in a DATELIST value: a day, a list, or a range."""
    match = re.search(r"\d{8}", datelist)
    return match.group(0) if match else ""


def complete_data_days(listing: str) -> set[date]:
    """Days with all four forcing records in an ``ls -l`` dump.

    A file whose size differs from the most common one counts as a partial
    transfer, so its day is not complete.
    """
    records: list[tuple[str, str, int]] = []  # (day, hour, size)
    for line in listing.splitlines():
        fields = line.split()
        if not fields or not fields[-1].startswith(FORCING_PREFIX):
            continue
        stamp = fields[-1][len(FORCING_PREFIX) :]
        if len(stamp) != 12 or not stamp.isdigit():
            continue
        day, hour = stamp[:8], stamp[8:10]
        if hour not in FORCING_HOURS:
            continue
        # 0 for bare `ls` listings, which disables the size check
        size = int(fields[4]) if len(fields) >= 5 and fields[4].isdigit() else 0
        records.append((day, hour, size))

    if not records:
        return set()

    modal_size = Counter(size for _, _, size in records).most_common(1)[0][0]
    hours_by_day: dict[str, set[str]] = defaultdict(set)
    for day, hour, size in records:
        if size == modal_size:
            hours_by_day[day].add(hour)

    return {
        _parse_date(day)
        for day, hours in hours_by_day.items()
        if len(hours) == len(FORCING_HOURS)
    }


def verified_release_frontier(
    complete: set[date],
    first_day: date,
    last_day: date,
) -> date | None:
    """Last day of the unbroken complete run from *first_day*, at most *last_day*.

    A gap in a forcing batch is never jumped: split N needs split N-1.
    """
    released: date | None = None
    day = first_day
    while day <= last_day and day in complete:
        released = day
        day += timedelta(days=1)
    return released


def discover_complete_days(host: str, data_dir: str, timeout: int = 120) -> set[date]:
    """Complete forcing days on *host*, from one ``ssh <host> ls -l``.

    Raises ProbeError when the probe itself fails, so a broken ssh route never
    reads as "no new data".
    """
    try:
        result = subprocess.run(
            ["ssh", host, f"ls -l {data_dir}"],
            capture_output=True,
            text=True,
            timeout=timeout,
        )
    except (OSError, subprocess.TimeoutExpired) as err:
        raise ProbeError(f"ssh {host} ls -l {data_dir}: {err}") from err
    if result.returncode != 0:
        raise ProbeError(
            f"ssh {host} ls -l {data_dir} exited {result.returncode}: "
            f"{result.stderr.strip()}"
        )
    return complete_data_days(result.stdout)


def read_job_statuses(pkl_file: Path) -> dict[str, str]:
    """Job name to status token, from the Autosubmit job-list pkl."""
    limit = sys.getrecursionlimit()
    sys.setrecursionlimit(100000)
    try:
        with open(pkl_file, "rb") as fd:
            data = pickle.load(fd)
    finally:
        sys.setrecursionlimit(limit)
    if not isinstance(data, dict):
        raise ValueError(f"unexpected pkl layout: {type(data).__name__}, expected dict")
    return {
        name: STATUS_BY_VALUE.get(state.get("_status"), "UNKNOWN")
        for name, state in data.items()
    }


def install_update_file(update_file: Path, names: list[str]) -> None:
    """Write the update file through a temp file, so a run never reads half of it.

    Jobs go to WAITING: READY would bypass the previous-split dependency.
    """
    tmp = update_file.with_name(f".nrt_upd.{os.getpid()}")
    tmp.write_text("".join(f"{name} WAITING\n" for name in names))
    os.replace(tmp, update_file)


def wait_for_consumption(update_file: Path, timeout: int, interval: int = 3) -> bool:
    """True once Autosubmit has renamed the update file away."""
    deadline = time.monotonic() + timeout
    while update_file.exists():
        if time.monotonic() >= deadline:
            return False
        time.sleep(interval)
    return True


def _fail(message: str, code: int = 1) -> int:
    print(f"ERROR: {message}", file=sys.stderr)
    return code


def _done(message: str, released: int = 0, pending: bool = False) -> int:
    """Print *message* and the two lines the cron wrapper reads back."""
    print(message)
    print(f"RELEASED_COUNT={released}")
    print(f"PENDING_UPDATE_FILE={1 if pending else 0}")
    return 0


def _build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="Options marked [config] default to the experiment's own config.",
    )
    p.add_argument("--expid", required=True, help="Autosubmit experiment ID")
    p.add_argument(
        "--start-date",
        default="",
        metavar="YYYYMMDD",
        help="[config] EXPERIMENT.DATELIST, the 1st of a month",
    )
    p.add_argument(
        "--members",
        nargs="+",
        default=[],
        metavar="MEMBER",
        help="[config] EXPERIMENT.MEMBERS, else fc0",
    )
    p.add_argument(
        "--job-types",
        nargs="+",
        default=[],
        metavar="TYPE",
        help="[config] gated job types: SIM DN for RUN.WORKFLOW end-to-end, else SIM",
    )
    p.add_argument(
        "--data-host",
        default="",
        metavar="HOST",
        help="[config] ssh host of the forcing probe, PLATFORMS.<HPCARCH>.HOST",
    )
    p.add_argument(
        "--data-dir",
        default="",
        metavar="DIR",
        help="[config] forcing directory on that host, "
        "<MODEL.INPUTS>/storyline_forcing/<MODEL.GRID_ATM>",
    )
    p.add_argument(
        "--date",
        default="",
        metavar="YYYYMMDD",
        help="Release no further than this day (default: today)",
    )
    p.add_argument(
        "--lag",
        type=int,
        default=0,
        metavar="DAYS",
        help="Hold the ceiling this many days behind --date (default: 0)",
    )
    p.add_argument(
        "--exp-basepath",
        required=True,
        metavar="DIR",
        help="Autosubmit experiments basepath ([local] path in autosubmitrc)",
    )
    p.add_argument(
        "--consume-timeout",
        type=int,
        default=60,
        metavar="SECONDS",
        help="How long to wait for Autosubmit to apply the update file (default: 60)",
    )
    p.add_argument(
        "--autosubmit",
        default="autosubmit",
        metavar="CMD",
        help="Autosubmit executable, used by --init-pause (default: autosubmit)",
    )
    p.add_argument(
        "--init-pause",
        action="store_true",
        help="Suspend all gated jobs first (once, right after `autosubmit create`)",
    )
    p.add_argument(
        "--print-settings",
        action="store_true",
        help="Print the KEY=value settings read from the config and exit",
    )
    p.add_argument(
        "--dry-run",
        action="store_true",
        help="Print what would be released without changing any status",
    )
    return p


def apply_config_defaults(args: argparse.Namespace, settings: dict) -> str | None:
    """Fill unset options from the experiment's config; what is still missing."""
    args.start_date = args.start_date or datelist_day(settings.get("DATELIST", ""))
    args.members = args.members or settings.get("MEMBERS", "fc0").split()
    args.job_types = (
        args.job_types or settings.get("JOB_TYPES", "").split() or list(GATED_JOB_TYPES)
    )
    args.data_host = args.data_host or settings.get("DATA_HOST", "")
    args.data_dir = args.data_dir or settings.get("DATA_DIR", "")
    for option, key in (
        ("start_date", "EXPERIMENT.DATELIST"),
        ("data_host", "PLATFORMS.<HPCARCH>.HOST"),
        ("data_dir", "MODEL.INPUTS / MODEL.GRID_ATM"),
    ):
        if not getattr(args, option):
            return (
                f"no --{option.replace('_', '-')}, and no {key} in "
                f"{settings.get('SOURCE', '<no experiment config>')}"
            )
    return None


def release(
    args: argparse.Namespace,
    sim_start: date,
    last_released: date,
    ceiling: date,
    state_file: Path,
    update_file: Path,
) -> int:
    """Release the SUSPENDED jobs of the verified days after *last_released*."""
    first_day = max(last_released + timedelta(days=1), sim_start)
    if ceiling < first_day:
        return _done(f"Ceiling {ceiling} is not past last released {last_released}")

    pkl_file = update_file.with_name(f"job_list_{args.expid}.pkl")
    try:
        statuses = read_job_statuses(pkl_file)
    except Exception as err:
        return _fail(
            f"cannot read {pkl_file}: {err}\n       run this under Autosubmit's "
            "own python (the interpreter in the `autosubmit` shebang)"
        )
    names_by_day = listed_job_names(
        args.expid,
        args.members,
        args.job_types,
        sim_start,
        first_day,
        ceiling,
        statuses,
    )
    if not names_by_day:
        return _done(
            f"Day {first_day} has gated jobs missing from the job list "
            "(the experiment ended, or wrong members/job types): nothing to release"
        )

    try:
        complete = discover_complete_days(args.data_host, args.data_dir)
    except ProbeError as err:
        return _fail(f"forcing-data probe failed: {err}", code=2)
    # Day D runs to D+1 00:00, so it also needs the next day's records.
    complete = {day for day in complete if day + timedelta(days=1) in complete}
    frontier = verified_release_frontier(complete, first_day, max(names_by_day))
    if frontier is None:
        return _done(f"Forcing for {first_day} not yet complete on {args.data_host}")
    print(f"Forcing verified and job list checked through {frontier}")

    names = [n for day in names_by_day if day <= frontier for n in names_by_day[day]]
    # A dry-run --init-pause suspended nothing, so every job is still unsuspended.
    if args.dry_run and args.init_pause:
        releasable = names
    else:
        releasable = [n for n in names if statuses[n] == "SUSPENDED"]
    if len(releasable) < len(names):
        held = Counter(statuses[n] for n in names if statuses[n] != "SUSPENDED")
        print(
            f"{len(names) - len(releasable)} of {len(names)} job(s) are not "
            "SUSPENDED, so they have run or been released already: "
            + ", ".join(f"{k}={v}" for k, v in sorted(held.items()))
        )
    if not releasable:
        if not args.dry_run:
            write_frontier_state(state_file, frontier)
        return _done(f"Days {first_day}..{frontier} need no release")

    print(
        f"Releasing days {first_day}..{frontier} ({len(releasable)} jobs) "
        f"via {update_file}"
    )
    if args.dry_run:
        for name in releasable[:10]:
            print(f"[dry-run]   {name} WAITING")
        return _done(f"[dry-run]   {len(releasable)} job(s) in all", len(releasable))

    install_update_file(update_file, releasable)
    if wait_for_consumption(update_file, args.consume_timeout):
        write_frontier_state(state_file, frontier)
        return _done("Update file consumed by Autosubmit", len(releasable))
    return _done(
        f"Update file still present after {args.consume_timeout}s: the next "
        f"`autosubmit run` startup applies it; frontier stays at {last_released}",
        len(releasable),
        pending=True,
    )


def main() -> int:
    args = _build_parser().parse_args()
    settings = experiment_settings(args.expid, args.exp_basepath)
    if args.print_settings:
        for key, value in settings.items():
            print(f"{key}={value}")
        return 0 if settings.get("DATA_DIR") else 1
    missing = apply_config_defaults(args, settings)
    if missing:
        return _fail(missing)

    sim_start = _parse_date(args.start_date)
    today = _parse_date(args.date) if args.date else date.today()
    ceiling = today - timedelta(days=args.lag)
    print(
        f"{'[dry-run] ' if args.dry_run else ''}expid={args.expid}  start={sim_start}"
        f"  ceiling={ceiling}  members={args.members}  jobs={args.job_types}"
        f"  data={args.data_host}:{args.data_dir}"
    )
    exp_dir = Path(args.exp_basepath) / args.expid
    state_file = exp_dir / "tmp" / "nrt_frontier.date"
    update_file = exp_dir / "pkl" / f"updated_list_{args.expid}.txt"

    # Writing over an unconsumed file would drop the previous release silently.
    if update_file.exists():
        age = int(time.time() - update_file.stat().st_mtime)
        pending = f"update file {update_file} has not been consumed yet ({age}s old)"
        if args.init_pause:
            return _fail(
                f"{pending}, so --init-pause would leave the experiment ungated; "
                "apply it with `autosubmit run` or remove it first"
            )
        return _done(
            f"{pending}: releasing nothing this tick; the next `autosubmit run` "
            "startup applies it",
            pending=True,
        )

    if args.init_pause:
        if read_frontier_state(state_file) is not None:
            return _fail(
                f"state file {state_file} already exists, so this experiment "
                "looks bootstrapped and --init-pause would suspend released "
                "(possibly COMPLETED) jobs too; delete the state file to force it"
            )
        print(f">>> --init-pause: suspending all {'/'.join(args.job_types)} jobs")
        if not init_pause(args.expid, args.dry_run, args.autosubmit, args.job_types):
            return _fail("setstatus SUSPENDED failed")
        if not args.dry_run:
            write_frontier_state(state_file, sim_start - timedelta(days=1))

    last_released = read_frontier_state(state_file)
    if last_released is None:
        if not (args.dry_run and args.init_pause):
            return _fail(f"no state file at {state_file}: run --init-pause first")
        last_released = sim_start - timedelta(days=1)

    return release(args, sim_start, last_released, ceiling, state_file, update_file)


if __name__ == "__main__":
    sys.exit(main())
