"""Unit tests for runscripts/nrt/nrt_advance.py (NRT day-level split release)."""

import pickle
import sys
from datetime import date

import pytest

from runscripts.nrt import nrt_advance
from runscripts.nrt.nrt_advance import (
    ProbeError,
    chunk_split,
    complete_data_days,
    datelist_day,
    discover_complete_days,
    experiment_settings,
    init_pause,
    install_update_file,
    listed_job_names,
    main,
    platform_host,
    read_frontier_state,
    read_job_statuses,
    verified_release_frontier,
    wait_for_consumption,
    write_frontier_state,
)

SIM_START = date(2017, 1, 1)


class TestChunkSplit:
    def test_first_day(self):
        assert chunk_split(SIM_START, SIM_START) == (1, 1)

    def test_month_end(self):
        assert chunk_split(SIM_START, date(2017, 1, 31)) == (1, 31)

    def test_next_month(self):
        assert chunk_split(SIM_START, date(2017, 2, 3)) == (2, 3)

    def test_multi_year(self):
        assert chunk_split(SIM_START, date(2026, 6, 1)) == (114, 1)

    def test_mid_year_start_wraps(self):
        assert chunk_split(date(2025, 11, 1), date(2026, 1, 31)) == (3, 31)


class TestInitPause:
    # Autosubmit 4.1.16 allows one filter flag per setstatus call: -ft, no -fs.
    def test_init_pause_dry_run(self, capsys):
        assert init_pause("a001", dry_run=True, job_types=("SIM", "DN"))
        out = capsys.readouterr().out
        assert "autosubmit setstatus a001 -t SUSPENDED -ft SIM -np -s" in out
        assert "autosubmit setstatus a001 -t SUSPENDED -ft DN -np -s" in out
        assert "-fs" not in out

    def test_init_pause_model_workflow(self, capsys):
        assert init_pause("a001", dry_run=True, job_types=("SIM",))
        out = capsys.readouterr().out
        assert "-ft SIM" in out
        assert "-ft DN" not in out


def _listed(first_day, last_day, listed, members=("fc0",), job_types=("SIM",)):
    return listed_job_names(
        "a001",
        list(members),
        list(job_types),
        SIM_START,
        first_day,
        last_day,
        dict.fromkeys(listed, "SUSPENDED"),
    )


class TestListedJobNames:
    JAN_31_FEB_1 = ("a001_20170101_fc0_1_31_SIM", "a001_20170101_fc0_2_1_SIM")

    def test_range_crosses_chunk_boundary(self):
        assert _listed(date(2017, 1, 31), date(2017, 2, 1), self.JAN_31_FEB_1) == {
            date(2017, 1, 31): ["a001_20170101_fc0_1_31_SIM"],
            date(2017, 2, 1): ["a001_20170101_fc0_2_1_SIM"],
        }

    def test_every_member_and_job_type_of_a_day(self):
        names = [
            "a001_20170101_fc0_1_1_SIM",
            "a001_20170101_fc0_1_1_DN",
            "a001_20170101_fc1_1_1_SIM",
            "a001_20170101_fc1_1_1_DN",
        ]
        assert _listed(
            SIM_START, SIM_START, names, members=("fc0", "fc1"), job_types=("SIM", "DN")
        ) == {SIM_START: names}

    def test_stops_where_the_job_list_ends(self):
        # A job list holding one chunk: February is not there to be released.
        assert _listed(date(2017, 1, 31), date(2017, 2, 2), self.JAN_31_FEB_1[:1]) == {
            date(2017, 1, 31): ["a001_20170101_fc0_1_31_SIM"]
        }

    def test_a_day_with_one_job_missing_is_not_listed(self):
        assert (
            _listed(
                date(2017, 1, 31),
                date(2017, 2, 1),
                self.JAN_31_FEB_1[:1],
                job_types=("SIM", "DN"),
            )
            == {}
        )


class TestFrontierState:
    def test_roundtrip(self, tmp_path):
        state = tmp_path / "sub" / "nrt_frontier.date"
        write_frontier_state(state, date(2017, 1, 15))
        assert read_frontier_state(state) == date(2017, 1, 15)

    def test_missing_file_is_none(self, tmp_path):
        assert read_frontier_state(tmp_path / "absent") is None

    def test_garbage_is_none(self, tmp_path):
        state = tmp_path / "state"
        state.write_text("not-a-date\n")
        assert read_frontier_state(state) is None


def _ls_line(name: str, size: int = 1347968208) -> str:
    return f"-rw-r--r-- 1 user grp {size} Jun 11 09:43 {name}"


def _full_days(*days: date) -> str:
    """ls -l dump with all four hourly records for each given day."""
    return "\n".join(
        _ls_line(f"rlxmlsh{d.strftime('%Y%m%d')}{h}00")
        for d in days
        for h in ("00", "06", "12", "18")
    )


class TestCompleteDataDays:
    def test_complete_days_set(self):
        listing = _full_days(date(2017, 1, 1), date(2017, 1, 2))
        assert complete_data_days(listing) == {date(2017, 1, 1), date(2017, 1, 2)}

    def test_incomplete_trailing_day_excluded(self):
        lines = [_ls_line(f"rlxmlsh20170101{h}00") for h in ("00", "06", "12", "18")]
        lines += [_ls_line("rlxmlsh201701020000"), _ls_line("rlxmlsh201701020600")]
        assert complete_data_days("\n".join(lines)) == {date(2017, 1, 1)}

    def test_partial_transfer_invalidates_day(self):
        lines = [_ls_line(f"rlxmlsh20170101{h}00") for h in ("00", "06", "12", "18")]
        lines += [_ls_line(f"rlxmlsh20170102{h}00") for h in ("00", "06", "12")]
        # day 2's 18:00 file is mid-rsync (truncated size)
        lines.append(_ls_line("rlxmlsh201701021800", size=12345))
        assert complete_data_days("\n".join(lines)) == {date(2017, 1, 1)}

    def test_gap_in_batch_kept_as_separate_days(self):
        # days 1, 2, 4 complete; day 3 missing entirely
        listing = _full_days(date(2017, 1, 1), date(2017, 1, 2), date(2017, 1, 4))
        assert complete_data_days(listing) == {
            date(2017, 1, 1),
            date(2017, 1, 2),
            date(2017, 1, 4),
        }

    def test_noise_ignored(self):
        lines = [
            "total 18113444496",
            _ls_line("l.txt", size=99),
            _ls_line("rlxmlsh_notadate"),
            _ls_line("rlxmlsh2017010109zz"),
        ]
        lines += [_ls_line(f"rlxmlsh20170101{h}00") for h in ("00", "06", "12", "18")]
        assert complete_data_days("\n".join(lines)) == {date(2017, 1, 1)}

    def test_empty_listing(self):
        assert complete_data_days("") == set()
        assert complete_data_days("total 0\n") == set()

    def test_bare_ls_without_sizes(self):
        listing = "\n".join(f"rlxmlsh20170101{h}00" for h in ("00", "06", "12", "18"))
        assert complete_data_days(listing) == {date(2017, 1, 1)}


class TestVerifiedReleaseFrontier:
    def test_contiguous_run_released_to_cap(self):
        complete = {date(2017, 1, d) for d in (1, 2, 3, 4, 5)}
        assert verified_release_frontier(
            complete, date(2017, 1, 1), date(2017, 1, 3)
        ) == date(2017, 1, 3)

    def test_stops_before_mid_range_gap(self):
        # days 1, 2 present, day 3 missing, day 4 present: must stop at day 2
        complete = {date(2017, 1, 1), date(2017, 1, 2), date(2017, 1, 4)}
        assert verified_release_frontier(
            complete, date(2017, 1, 1), date(2017, 1, 5)
        ) == date(2017, 1, 2)

    def test_first_day_missing_releases_nothing(self):
        complete = {date(2017, 1, 2), date(2017, 1, 3)}
        assert (
            verified_release_frontier(complete, date(2017, 1, 1), date(2017, 1, 3))
            is None
        )

    def test_capped_below_available_data(self):
        complete = {date(2017, 1, d) for d in range(1, 11)}
        assert verified_release_frontier(
            complete, date(2017, 1, 1), date(2017, 1, 4)
        ) == date(2017, 1, 4)

    def test_newest_day_released_no_lag(self):
        # data present exactly through the cap: the last day is not held back
        complete = {date(2017, 1, 1), date(2017, 1, 2), date(2017, 1, 3)}
        assert verified_release_frontier(
            complete, date(2017, 1, 1), date(2017, 1, 3)
        ) == date(2017, 1, 3)


MAIN_YML = """\
RUN:
  WORKFLOW: end-to-end
MODEL:
  NAME: ifs-fesom
  SIMULATION: ifs-fesom-story-nudging-hist-nrt-tco79
  GRID_ATM: tco79l137
  PATH: /gpfs/projects/ehpc01/models/some_model
  INPUTS: /gpfs/scratch/ehpc01/some_user/inproot  # trailing comment

CONFIGURATION:
  DATA_PORTFOLIO: full
# PLATFORMS:
#   MARENOSTRUM5:
#     INPUTS: /should/never/be/read
"""


class TestExperimentSettings:
    # What `autosubmit create` writes, with keys main.yml never holds (DATELIST).
    RESOLVED = """\
EXPERIMENT:
  DATELIST: 20170101
  MEMBERS: fc0 fc1
  NUMCHUNKS: 12
RUN:
  WORKFLOW: end-to-end
MODEL:
  GRID_ATM: tco79l137
  INPUTS: /gpfs/scratch/ehpc01/some_user/inproot
DEFAULT:
  HPCARCH: MARENOSTRUM5
PLATFORMS:
  MARENOSTRUM5:
    HOST: mn5-cluster1
  MARENOSTRUM5-TRANSFER:
    HOST: mn5-prod-client1
"""

    def _expid(self, tmp_path, *, resolved=None, main=None):
        conf = tmp_path / "a001" / "conf"
        conf.mkdir(parents=True)
        if main is not None:
            (conf / "main.yml").write_text(main)
        if resolved is not None:
            (conf / "metadata").mkdir()
            (conf / "metadata" / "experiment_data.yml").write_text(resolved)
        return str(tmp_path)

    def test_reads_the_resolved_config(self, tmp_path):
        basepath = self._expid(tmp_path, resolved=self.RESOLVED, main=MAIN_YML)
        settings = experiment_settings("a001", basepath)
        assert settings["DATELIST"] == "20170101"
        assert settings["MEMBERS"] == "fc0 fc1"
        assert settings["NUMCHUNKS"] == "12"
        assert settings["DATA_DIR"] == (
            "/gpfs/scratch/ehpc01/some_user/inproot/storyline_forcing/tco79l137"
        )
        assert settings["DATA_HOST"] == "mn5-cluster1"
        assert settings["JOB_TYPES"] == "SIM DN"
        assert settings["SOURCE"].endswith("metadata/experiment_data.yml")

    @pytest.mark.parametrize(
        "workflow, expected",
        [
            ("end-to-end", "SIM DN"),
            ("model", "SIM"),
            ("apps", "SIM"),
            ("End_To_End", "SIM DN"),
            ("", "SIM"),
        ],
    )
    def test_job_types_follow_the_workflow_type(self, tmp_path, workflow, expected):
        # DN jobs are defined by conf/jobs_end-to-end.yml only, so gating them
        # in a model run would suspend a job name that is not in the job list.
        basepath = self._expid(
            tmp_path,
            resolved=f"RUN:\n  WORKFLOW: {workflow}\n" if workflow else "RUN: {}\n",
        )
        assert experiment_settings("a001", basepath)["JOB_TYPES"] == expected

    def test_resolved_config_wins_over_main(self, tmp_path):
        basepath = self._expid(tmp_path, resolved=self.RESOLVED, main=MAIN_YML)
        assert experiment_settings("a001", basepath)["SOURCE"].endswith(
            "metadata/experiment_data.yml"
        )

    def test_falls_back_to_main_before_create(self, tmp_path):
        basepath = self._expid(tmp_path, main=MAIN_YML)
        settings = experiment_settings("a001", basepath)
        assert settings["SOURCE"].endswith("conf/main.yml")
        assert "DATELIST" not in settings
        assert settings["DATA_DIR"].endswith("storyline_forcing/tco79l137")

    def test_no_config_at_all(self, tmp_path, capsys):
        assert experiment_settings("a001", str(tmp_path)) == {}
        assert "conf/main.yml" in capsys.readouterr().err

    def test_no_forcing_dir_without_both_model_keys(self, tmp_path):
        basepath = self._expid(tmp_path, main="MODEL:\n  GRID_ATM: tco79l137\n")
        assert "DATA_DIR" not in experiment_settings("a001", basepath)

    def test_unresolved_placeholder_is_not_a_path(self, tmp_path):
        # A %PLACEHOLDER% reaching ssh would probe a directory that cannot
        # exist, which reads as a feed that never lands.
        basepath = self._expid(
            tmp_path,
            main="MODEL:\n  GRID_ATM: tco79l137\n  INPUTS: '%MODEL.ROOT_PATH%/inidata'\n",
        )
        assert "DATA_DIR" not in experiment_settings("a001", basepath)

    def test_list_values_flatten(self, tmp_path):
        basepath = self._expid(
            tmp_path,
            resolved="EXPERIMENT:\n  DATELIST: [20170101]\n  MEMBERS: [fc0, fc1]\n",
        )
        settings = experiment_settings("a001", basepath)
        assert settings["DATELIST"] == "20170101"
        assert settings["MEMBERS"] == "fc0 fc1"


class TestPlatformHost:
    def test_takes_the_hpcarch_platform(self):
        assert (
            platform_host(
                {
                    "DEFAULT": {"HPCARCH": "LUMI"},
                    "PLATFORMS": {
                        "LUMI": {"HOST": "lumi-cluster"},
                        "MARENOSTRUM5": {"HOST": "mn5-cluster1"},
                    },
                }
            )
            == "lumi-cluster"
        )

    def test_ignores_the_transfer_platform(self):
        # MARENOSTRUM5-TRANSFER is the databridge datamover, not a login node.
        assert (
            platform_host(
                {
                    "DEFAULT": {"HPCARCH": "MARENOSTRUM5"},
                    "PLATFORMS": {
                        "MARENOSTRUM5": {"HOST": "mn5-cluster1"},
                        "MARENOSTRUM5-TRANSFER": {"HOST": "mn5-prod-client1"},
                    },
                }
            )
            == "mn5-cluster1"
        )

    def test_no_hpcarch(self):
        assert platform_host({"PLATFORMS": {"LUMI": {"HOST": "lumi-cluster"}}}) == ""

    def test_hpcarch_without_a_platform_entry(self):
        assert platform_host({"DEFAULT": {"HPCARCH": "JUPITER"}, "PLATFORMS": {}}) == ""

    def test_unresolved_host_is_not_a_host(self):
        assert (
            platform_host(
                {
                    "DEFAULT": {"HPCARCH": "MARENOSTRUM5"},
                    "PLATFORMS": {"MARENOSTRUM5": {"HOST": "%HPC.HOST%"}},
                }
            )
            == ""
        )


class TestDatelistDay:
    @pytest.mark.parametrize(
        "value, expected",
        [
            ("20170101", "20170101"),
            ("[20170101]", "20170101"),
            ("20170101 20170201", "20170101"),
            ("", ""),
            ("not-a-date", ""),
        ],
    )
    def test_first_day(self, value, expected):
        assert datelist_day(value) == expected


class TestProbeFailure:
    # An ssh failure must never read as "no complete day yet": that turns a
    # broken probe into a feed that looks stalled and stays stalled.
    def test_ssh_failure_raises(self, monkeypatch):
        class _Result:
            returncode = 255
            stdout = ""
            stderr = "ssh: connect to host mn5 port 22: Connection refused"

        monkeypatch.setattr(nrt_advance.subprocess, "run", lambda *a, **k: _Result())
        with pytest.raises(ProbeError, match="255"):
            discover_complete_days("mn5", "/inp")

    def test_empty_dir_is_not_a_failure(self, monkeypatch):
        class _Result:
            returncode = 0
            stdout = "total 0\n"
            stderr = ""

        monkeypatch.setattr(nrt_advance.subprocess, "run", lambda *a, **k: _Result())
        assert discover_complete_days("mn5", "/inp") == set()


class TestUpdateFileInstall:
    def test_two_columns_written(self, tmp_path):
        target = tmp_path / "updated_list_a001.txt"
        install_update_file(target, ["a001_20170101_fc0_1_1_SIM"])
        assert target.read_text() == "a001_20170101_fc0_1_1_SIM WAITING\n"

    def test_no_temp_file_left_behind(self, tmp_path):
        target = tmp_path / "updated_list_a001.txt"
        install_update_file(target, ["a001_20170101_fc0_1_1_SIM"])
        assert [p.name for p in tmp_path.iterdir()] == ["updated_list_a001.txt"]


class TestWaitForConsumption:
    def test_already_gone_is_consumed(self, tmp_path):
        assert wait_for_consumption(tmp_path / "absent", timeout=0) is True

    def test_still_present_times_out(self, tmp_path):
        target = tmp_path / "updated_list_a001.txt"
        target.write_text("a001_20170101_fc0_1_1_SIM WAITING\n")
        assert wait_for_consumption(target, timeout=0) is False


class TestReadJobStatuses:
    def test_status_values_map_to_tokens(self, tmp_path):
        pkl = tmp_path / "job_list_a001.pkl"
        with open(pkl, "wb") as fd:
            pickle.dump(
                {
                    "a001_20170101_fc0_1_1_SIM": {"_status": -3},
                    "a001_20170101_fc0_1_2_SIM": {"_status": 5},
                },
                fd,
            )
        assert read_job_statuses(pkl) == {
            "a001_20170101_fc0_1_1_SIM": "SUSPENDED",
            "a001_20170101_fc0_1_2_SIM": "COMPLETED",
        }

    def test_unexpected_layout_rejected(self, tmp_path):
        pkl = tmp_path / "job_list_a001.pkl"
        with open(pkl, "wb") as fd:
            pickle.dump(["not", "a", "dict"], fd)
        with pytest.raises(ValueError, match="unexpected pkl layout"):
            read_job_statuses(pkl)


EXPID = "a001"
SUSPENDED, WAITING, COMPLETED = -3, 0, 5
DAY_1_2_JOBS = (
    f"{EXPID}_20170101_fc0_1_1_SIM",
    f"{EXPID}_20170101_fc0_1_1_DN",
    f"{EXPID}_20170101_fc0_1_2_SIM",
    f"{EXPID}_20170101_fc0_1_2_DN",
)


def _fake_experiment(tmp_path, statuses, frontier="20161231"):
    """Enough of an experiment on disk for main() to run: conf, pkl, state."""
    exp = tmp_path / EXPID
    (exp / "conf").mkdir(parents=True)
    (exp / "pkl").mkdir()
    (exp / "tmp").mkdir()
    (exp / "conf" / "main.yml").write_text(MAIN_YML)
    with open(exp / "pkl" / f"job_list_{EXPID}.pkl", "wb") as fd:
        pickle.dump({name: {"_status": st} for name, st in statuses.items()}, fd)
    if frontier is not None:
        (exp / "tmp" / "nrt_frontier.date").write_text(frontier + "\n")
    return exp, tmp_path


def _tick(monkeypatch, base, *extra, forcing_days=(1, 2, 3)):
    """One tick up to 2017-01-02; the probe fails when *forcing_days* is None."""

    def _probe(*args, **kwargs):
        if forcing_days is None:
            raise ProbeError("ssh hpc: Connection refused")
        return {date(2017, 1, d) for d in forcing_days}

    argv = [
        "nrt_advance.py",
        "--expid",
        EXPID,
        "--exp-basepath",
        str(base),
        "--start-date",
        "20170101",
        "--date",
        "20170102",
        "--data-host",
        "hpc",
        "--consume-timeout",
        "0",
        *extra,
    ]
    monkeypatch.setattr(sys, "argv", argv)
    monkeypatch.setattr(nrt_advance, "discover_complete_days", _probe)
    return main()


class TestReleaseTick:
    """The release path end to end, against a fake experiment on disk."""

    def test_suspended_days_written_to_update_file(self, tmp_path, monkeypatch, capsys):
        exp, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, SUSPENDED))
        assert _tick(monkeypatch, base) == 0
        update_file = exp / "pkl" / f"updated_list_{EXPID}.txt"
        assert update_file.read_text().splitlines() == [
            f"{name} WAITING" for name in DAY_1_2_JOBS
        ]
        out = capsys.readouterr().out
        assert "RELEASED_COUNT=4" in out
        # Nothing consumed the file, so the frontier must not have moved.
        assert "PENDING_UPDATE_FILE=1" in out
        assert read_frontier_state(exp / "tmp" / "nrt_frontier.date") == date(
            2016, 12, 31
        )

    def test_unconsumed_file_blocks_the_next_tick(self, tmp_path, monkeypatch, capsys):
        exp, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, SUSPENDED))
        update_file = exp / "pkl" / f"updated_list_{EXPID}.txt"
        update_file.write_text(f"{DAY_1_2_JOBS[0]} WAITING\n")
        assert _tick(monkeypatch, base) == 0
        out = capsys.readouterr().out
        assert "has not been consumed yet" in out
        assert "RELEASED_COUNT=0" in out
        assert "PENDING_UPDATE_FILE=1" in out
        # the waiting release is left exactly as it was
        assert update_file.read_text() == f"{DAY_1_2_JOBS[0]} WAITING\n"

    def test_frontier_advances_only_on_consumption(self, tmp_path, monkeypatch, capsys):
        exp, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, SUSPENDED))
        monkeypatch.setattr(nrt_advance, "wait_for_consumption", lambda *a, **k: True)
        assert _tick(monkeypatch, base) == 0
        assert "PENDING_UPDATE_FILE=0" in capsys.readouterr().out
        assert read_frontier_state(exp / "tmp" / "nrt_frontier.date") == date(
            2017, 1, 2
        )

    def test_days_that_already_ran_are_not_re_released(
        self, tmp_path, monkeypatch, capsys
    ):
        # A restored pkl or a recovery must not replay days.
        statuses = dict.fromkeys(DAY_1_2_JOBS, COMPLETED)
        exp, base = _fake_experiment(tmp_path, statuses)
        assert _tick(monkeypatch, base) == 0
        out = capsys.readouterr().out
        assert "COMPLETED=4" in out
        assert "RELEASED_COUNT=0" in out
        assert not (exp / "pkl" / f"updated_list_{EXPID}.txt").exists()
        # nothing to release, so the frontier catches up to the checked days
        assert read_frontier_state(exp / "tmp" / "nrt_frontier.date") == date(
            2017, 1, 2
        )

    def test_only_the_suspended_jobs_are_released(self, tmp_path, monkeypatch, capsys):
        statuses = dict.fromkeys(DAY_1_2_JOBS, SUSPENDED)
        statuses[DAY_1_2_JOBS[0]] = WAITING
        exp, base = _fake_experiment(tmp_path, statuses)
        assert _tick(monkeypatch, base) == 0
        update_file = exp / "pkl" / f"updated_list_{EXPID}.txt"
        assert update_file.read_text().splitlines() == [
            f"{name} WAITING" for name in DAY_1_2_JOBS[1:]
        ]
        assert "RELEASED_COUNT=3" in capsys.readouterr().out

    def test_unreadable_job_list_is_a_hard_error(self, tmp_path, monkeypatch, capsys):
        exp, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, SUSPENDED))
        (exp / "pkl" / f"job_list_{EXPID}.pkl").write_text("not a pickle")
        assert _tick(monkeypatch, base) == 1
        assert "Autosubmit's own python" in capsys.readouterr().err

    def test_day_needs_the_next_days_forcing(self, tmp_path, monkeypatch, capsys):
        # Day D runs to D+1 00:00, so day 2 waits for day 3's records.
        exp, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, SUSPENDED))
        assert _tick(monkeypatch, base, forcing_days=(1, 2)) == 0
        update_file = exp / "pkl" / f"updated_list_{EXPID}.txt"
        assert update_file.read_text().splitlines() == [
            f"{name} WAITING" for name in DAY_1_2_JOBS[:2]
        ]

    def test_no_forcing_releases_nothing(self, tmp_path, monkeypatch, capsys):
        exp, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, SUSPENDED))
        assert _tick(monkeypatch, base, forcing_days=()) == 0
        assert "RELEASED_COUNT=0" in capsys.readouterr().out
        assert not (exp / "pkl" / f"updated_list_{EXPID}.txt").exists()

    def test_probe_failure_is_not_an_empty_feed(self, tmp_path, monkeypatch, capsys):
        _, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, SUSPENDED))
        assert _tick(monkeypatch, base, forcing_days=None) == 2
        assert "probe failed" in capsys.readouterr().err

    def test_day_missing_from_the_job_list_holds_the_frontier(
        self, tmp_path, monkeypatch, capsys
    ):
        # A job list that ends before the ceiling: the days it lacks were never
        # released, so the frontier must stop at the last day it holds.
        exp, base = _fake_experiment(
            tmp_path, dict.fromkeys(DAY_1_2_JOBS[:2], COMPLETED)
        )
        assert _tick(monkeypatch, base) == 0
        assert read_frontier_state(exp / "tmp" / "nrt_frontier.date") == date(
            2017, 1, 1
        )

    def test_past_the_job_list_nothing_is_probed(self, tmp_path, monkeypatch, capsys):
        exp, base = _fake_experiment(
            tmp_path, dict.fromkeys(DAY_1_2_JOBS[:2], COMPLETED), frontier="20170101"
        )
        assert _tick(monkeypatch, base, forcing_days=None) == 0
        out = capsys.readouterr().out
        assert "missing from the job list" in out
        assert "RELEASED_COUNT=0" in out
        assert read_frontier_state(exp / "tmp" / "nrt_frontier.date") == date(
            2017, 1, 1
        )

    def test_no_forcing_directory_is_a_config_error(
        self, tmp_path, monkeypatch, capsys
    ):
        exp, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, SUSPENDED))
        (exp / "conf" / "main.yml").write_text("MODEL:\n  GRID_ATM: tco79l137\n")
        assert _tick(monkeypatch, base) == 1
        assert "no --data-dir" in capsys.readouterr().err


class TestInitPauseGuards:
    """--init-pause must never report success without having gated anything."""

    def test_refuses_a_pending_update_file(self, tmp_path, monkeypatch, capsys):
        # Skipping here would report success with every split still runnable.
        exp, base = _fake_experiment(
            tmp_path, dict.fromkeys(DAY_1_2_JOBS, WAITING), frontier=None
        )
        (exp / "pkl" / f"updated_list_{EXPID}.txt").write_text(
            f"{DAY_1_2_JOBS[0]} WAITING\n"
        )
        assert _tick(monkeypatch, base, "--init-pause") == 1
        assert "would leave the experiment ungated" in capsys.readouterr().err

    def test_refuses_an_already_bootstrapped_experiment(
        self, tmp_path, monkeypatch, capsys
    ):
        _, base = _fake_experiment(tmp_path, dict.fromkeys(DAY_1_2_JOBS, COMPLETED))
        assert _tick(monkeypatch, base, "--init-pause") == 1
        assert "already exists" in capsys.readouterr().err

    def test_dry_run_previews_and_changes_nothing(self, tmp_path, monkeypatch, capsys):
        exp, base = _fake_experiment(
            tmp_path, dict.fromkeys(DAY_1_2_JOBS, WAITING), frontier=None
        )
        assert _tick(monkeypatch, base, "--init-pause", "--dry-run") == 0
        out = capsys.readouterr().out
        assert "setstatus a001 -t SUSPENDED -ft SIM" in out
        assert "RELEASED_COUNT=4" in out
        assert not (exp / "pkl" / f"updated_list_{EXPID}.txt").exists()
        assert not (exp / "tmp" / "nrt_frontier.date").exists()
