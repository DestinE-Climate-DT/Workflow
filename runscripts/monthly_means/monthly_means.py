import argparse
import calendar
import concurrent.futures
import datetime as dt
import sys
from pathlib import Path

import eccodes as ecc
import numpy as np
import pyfdb
from gsv.iterator import MessageIterator

MARS_KEYS = (
    "class",
    "dataset",
    "activity",
    "experiment",
    "generation",
    "model",
    "realization",
    "expver",
)
GRIB_ID_KEYS = (
    "discipline",
    "parameterCategory",
    "parameterNumber",
    "typeOfFirstFixedSurface",
)


def parse_arguments(argv=None) -> argparse.Namespace:  # pragma: no cover
    parser = argparse.ArgumentParser(
        description="Recompute a month's clmn records from its clte data and overwrite them in the FDB."
    )
    for key in MARS_KEYS:
        parser.add_argument(f"--{key}", required=True)
    parser.add_argument("--year", type=int, required=True)
    parser.add_argument("--month", type=int, required=True)
    parser.add_argument(
        "--workdir",
        type=Path,
        default=Path.cwd(),
        help="where the new records are staged",
    )
    parser.add_argument("--workers", type=int, default=1)
    parser.add_argument(
        "--dry-run", action="store_true", help="compute and stage, archive nothing"
    )
    return parser.parse_args(argv)


def month_bounds(year, month):
    start = dt.datetime(year, month, 1, tzinfo=dt.timezone.utc)
    return start, start + dt.timedelta(days=calendar.monthrange(year, month)[1])


def message_window(handle):
    """(start, end) of a message; equal for an instantaneous field."""
    ecc.codes_set(handle, "stepUnits", "h")
    date, time = (
        ecc.codes_get(handle, "validityDate"),
        ecc.codes_get(handle, "validityTime"),
    )
    end = dt.datetime.strptime(f"{date}{time:04d}", "%Y%m%d%H%M").replace(
        tzinfo=dt.timezone.utc
    )
    hours = ecc.codes_get(handle, "endStep") - ecc.codes_get(handle, "startStep")
    return end - dt.timedelta(hours=hours), end


def in_month(window, month_start, month_end):
    """Instantaneous samples in (start, end], periods within [start, end]."""
    start, end = window
    if start == end:
        return month_start < end <= month_end
    return month_start <= start and end <= month_end


def weight(window):
    start, end = window
    return 1.0 if start == end else (end - start).total_seconds()


def check_coverage(windows, month_start, month_end):
    """Raise ValueError unless the samples cover the month evenly."""
    if not windows:
        raise ValueError("no sample inside the month")
    windows = sorted(windows)
    instant = [start == end for start, end in windows]
    if any(instant) and not all(instant):
        raise ValueError("instantaneous and period samples mixed")
    if all(instant):
        times = [end for _, end in windows]
        step = times[0] - month_start
        if (
            times != [month_start + step * (k + 1) for k in range(len(times))]
            or times[-1] != month_end
        ):
            raise ValueError(
                f"instantaneous samples do not cover the month every {step}"
            )
        return
    ends = [month_start] + [end for _, end in windows]
    if [start for start, _ in windows] != ends[:-1] or ends[-1] != month_end:
        raise ValueError("periods do not tile the month")


def restamp(handle, month_start, month_end):
    """Stamp as the month's mean: date = month start, step 0 to its hours."""
    ecc.codes_set(handle, "dataDate", int(month_start.strftime("%Y%m%d")))
    ecc.codes_set(handle, "dataTime", 0)
    ecc.codes_set(handle, "stepUnits", "h")
    ecc.codes_set(
        handle,
        "stepRange",
        f"0-{int((month_end - month_start).total_seconds() // 3600)}",
    )


def set_values(handle, values):
    if np.isnan(values).any():
        missing = ecc.codes_get(handle, "missingValue")
        ecc.codes_set(handle, "bitmapPresent", 1)
        values = np.where(np.isnan(values), missing, values)
    ecc.codes_set_values(handle, values)


def decode(message):
    handle = ecc.codes_new_from_message(message)
    values = ecc.codes_get_values(handle).astype("float64")
    if ecc.codes_get(handle, "bitmapPresent"):
        values[values == ecc.codes_get(handle, "missingValue")] = np.nan
    return handle, values


def grib_id(handle):
    return tuple(ecc.codes_get(handle, key) for key in GRIB_ID_KEYS)


def pick_source(candidates, wanted_id, wanted_name):
    """clte param with the clmn record's GRIB2 identity, by name when several share it."""
    matches = [
        param
        for param, (ident, step_type, _) in candidates.items()
        if ident == wanted_id and step_type == "instant"
    ]
    if len(matches) > 1:
        name = wanted_name.removeprefix("avg_")
        matches = [param for param in matches if candidates[param][2] == name]
    if len(matches) != 1:
        raise ValueError(f"no unique clte source for {wanted_name}: {matches}")
    return matches[0]


def listed(fdb, request):  # pragma: no cover
    return [item["keys"] for item in fdb.list(request, keys=True)]


def source_param(
    fdb, base, record, clmn_handle, sample_date, cache
):  # pragma: no cover
    """clte paramId of a clmn record: the same one, or its instantaneous field."""
    query = {
        **base,
        "stream": "clte",
        "levtype": record["levtype"],
        "resolution": record["resolution"],
        "date": sample_date,
        "time": "0000",
    }
    key = (record["levtype"], record["resolution"])
    if key not in cache:
        cache[key] = {}
        for keys in listed(fdb, query):
            if int(keys["param"]) in cache[key]:
                continue
            level = {"levelist": keys["levelist"]} if "levelist" in keys else {}
            handle = ecc.codes_new_from_message(
                next(
                    MessageIterator(
                        fdb.retrieve({**query, "param": keys["param"], **level})
                    )
                )
            )
            cache[key][int(keys["param"])] = (
                grib_id(handle),
                ecc.codes_get(handle, "stepType"),
                ecc.codes_get(handle, "shortName"),
            )
            ecc.codes_release(handle)
    if int(record["param"]) in cache[key]:
        return int(record["param"])
    return pick_source(
        cache[key], grib_id(clmn_handle), ecc.codes_get(clmn_handle, "shortName")
    )


def recompute(fdb, base, record, month_start, month_end, cache):  # pragma: no cover
    clmn_request = {**base, **{k: v for k, v in record.items() if k not in base}}
    old = list(MessageIterator(fdb.retrieve(clmn_request)))
    if len(old) != 1:
        raise ValueError(
            f"expected one clmn record for {clmn_request}, found {len(old)}"
        )
    template, old_values = decode(old[0])
    old_mean = np.nanmean(old_values)
    del old_values
    last_day = (month_end - dt.timedelta(days=1)).strftime("%Y%m%d")
    param = source_param(fdb, base, record, template, last_day, cache)
    dates = [
        (month_start + dt.timedelta(days=d)).strftime("%Y%m%d")
        for d in range((month_end - month_start).days + 1)
    ]
    level = {"levelist": record["levelist"]} if "levelist" in record else {}
    query = {
        **base,
        "stream": "clte",
        "levtype": record["levtype"],
        "resolution": record["resolution"],
        "param": str(param),
        "date": dates,
        **level,
    }
    query["time"] = sorted({keys["time"] for keys in listed(fdb, query)})
    windows, total = [], None
    for message in MessageIterator(fdb.retrieve(query)):
        handle, values = decode(message)
        window = message_window(handle)
        ecc.codes_release(handle)
        if in_month(window, month_start, month_end):
            windows.append(window)
            total = (
                weight(window) * values
                if total is None
                else total + weight(window) * values
            )
    check_coverage(windows, month_start, month_end)
    mean = total / sum(weight(w) for w in windows)
    restamp(template, month_start, month_end)
    set_values(template, mean)
    print(
        f"{record['levtype']:4} {record['resolution']:8} {record['param']:>7} <- {param:<7} "
        f"{record.get('levelist', ''):>5} n={len(windows):4} old={old_mean:.6g} new={np.nanmean(mean):.6g}",
        flush=True,
    )
    message = ecc.codes_get_message(template)
    ecc.codes_release(template)
    return message


_worker = {}


def _init_worker(base, month_start, month_end):  # pragma: no cover
    _worker.update(
        fdb=pyfdb.FDB(), base=base, start=month_start, end=month_end, cache={}
    )


def _recompute(record):  # pragma: no cover
    return recompute(
        _worker["fdb"],
        _worker["base"],
        record,
        _worker["start"],
        _worker["end"],
        _worker["cache"],
    )


def main(argv=None):  # pragma: no cover
    args = parse_arguments(argv)
    fdb = pyfdb.FDB()
    base = {key: str(getattr(args, key)).lower() for key in MARS_KEYS}
    base["type"] = "fc"
    month_start, month_end = month_bounds(args.year, args.month)
    records = listed(
        fdb,
        {**base, "stream": "clmn", "year": str(args.year), "month": str(args.month)},
    )
    if not records:
        print(
            f"ERROR: no clmn records for {args.year}-{args.month:02d}", file=sys.stderr
        )
        return 1
    records.sort(key=lambda r: tuple(sorted(r.items())))

    args.workdir.mkdir(parents=True, exist_ok=True)
    staged = (
        args.workdir
        / f"clmn_{base['expver']}_{base['realization']}_{args.year}{args.month:02d}.grib"
    )
    with concurrent.futures.ProcessPoolExecutor(
        max_workers=args.workers,
        initializer=_init_worker,
        initargs=(base, month_start, month_end),
    ) as executor:
        with open(staged, "wb") as out:
            out.writelines(executor.map(_recompute, records))
    print(f"{len(records)} records staged in {staged}")
    if args.dry_run:
        return 0
    with open(staged, "rb") as staged_file:
        for message in MessageIterator(staged_file):
            fdb.archive(message)
    fdb.flush()
    print(f"archived {len(records)} clmn records for {args.year}-{args.month:02d}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
