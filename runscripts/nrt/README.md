# NRT day-by-day split release

Near-real-time experiments run one simulation day per Autosubmit split. The
forcing data arrives in batches, so the splits cannot all be released at create
time: they are suspended up front and released day by day as their forcing lands
on the HPC.

A cron tick on the Autosubmit VM does the whole chain: ask the producer on its
HPC for the next days (optional), probe the HPC for forcing that has landed,
release those days, and start `autosubmit run` if there is something for it to
pick up. Configuring, setting up and operating an NRT experiment is documented
in `docs/source/users_guide/usage/nrt.rst`.

## Files

| File | Role |
| --- | --- |
| `nrt_bootstrap.sh` | Setup: create, suspend, release what is already there, then hand over to `nrt_golive.sh`. |
| `nrt_golive.sh` | Arm an experiment: install its saved cron tick and start the run. |
| `nrt_cron_advance.sh` | One tick. This is what cron runs. |
| `nrt_advance.py` | The release itself: probe, decide, write the update file. |
| `nrt_preprocess.sh` | Asks the producer for a day range. Runs only when `NRT_PREPROCESS=1`. |
| `nrt_teardown.sh` | Stop automating an experiment: drop the cron entry and the state files. |
| `nrt_common.sh` | Helpers shared by the scripts (sourced, not run). |

Run everything as the experiment owner: `pkl/` is not group-writable.

## The cron line

`nrt_bootstrap.sh` writes it to `<basepath>/<EXPID>/tmp/nrt_cron.line` and
`nrt_golive.sh` installs that copy. It looks like this:

```
*/20 * * * * NRT_AS_CMD=/appl/AS/<ver>/bin/autosubmit NRT_PYTHON=/appl/AS/<ver>/bin/python3.9 NRT_EXP_BASEPATH=/appl/AS/AUTOSUBMIT_DATA /path/to/proj/<project>/runscripts/nrt/nrt_cron_advance.sh <EXPID>
```

The expid is the only argument. The start date, the members, the gated job
types, the forcing directory and the HPC's ssh alias are not baked in: each tick
reads them from `<basepath>/<EXPID>/conf/metadata/experiment_data.yml`, the
fully resolved copy of the configuration that `autosubmit create` writes, so the
tick and the run can never be acting on different values. Only what cron cannot
find out is pinned.

Both the Autosubmit CLI and its interpreter are absolute paths, because cron
runs a non-interactive shell and the activation that puts `autosubmit` on `PATH`
is interactive-only. Whichever Autosubmit version is active when you bootstrap
is the one pinned into that experiment's cron line: a `module swap` before
re-bootstrapping moves the experiment to another version.

## How the release decision works

- Forcing files are `rlxmlsh<YYYYMMDDHHMM>`, four per day (00/06/12/18 UTC),
  identical size per resolution. Odd-sized files count as mid-transfer.
- The probe is one `ssh <host> ls -l <dir>`. Days are released from the first
  unreleased day and **stop at the first missing day**, so a gap in a batch is
  never jumped. Day D also needs day D+1's records. A tick after a five-day
  batch releases five days; most ticks release nothing, which is normal.
- A day is released only if its forcing is present **and** its jobs are actually
  in `SUSPENDED`. A day that already ran, failed or was released is never
  replayed, whatever the state file says. Re-running it is an operator decision.
- The job list is the experiment's end: the release stops at the first day whose
  gated jobs are not all in it, and holds the frontier there. A finished
  experiment therefore goes quiet, without probing the HPC.
- The release is installed as `pkl/updated_list_<EXPID>.txt`, which Autosubmit
  applies mid-loop on a live run and at startup on a stopped one. No lock is
  involved, so a tick never has to wait for a run to end. Jobs are released to
  `WAITING`, not `READY`: `READY` would bypass the previous-split dependency.
- That file is unvalidated by Autosubmit (a wrong job name is silently skipped,
  a wrong status token takes the run down), so the tick only ever writes names
  it has just read from the job list, with the one token `WAITING`. It refuses
  to overwrite a file that has not been consumed, writes to a temp file in
  `pkl/` and moves it in, and holds a `flock` for the whole tick.
- `autosubmit setstatus` and `autosubmit inspect` consume a pending update file
  **without** archiving it (`store_change=False`), so running either while a
  release is waiting leaves the file in place and the next tick refuses to write
  over it. Nothing is lost: the relaunch starts a run, and that run applies and
  archives the file at startup. `setstatus` can only do this when no run is
  alive, since it needs the same lock.
- `<basepath>/<EXPID>/tmp/nrt_frontier.date` is the last released day. It
  advances only once the update file has actually been consumed, never on a
  write alone. It is a cache of the job statuses, not the authority.
- `autosubmit run` is relaunched only when the tick released something or an
  unconsumed update file is waiting for a run to apply it. A quiet tick starts
  nothing.
- `--init-pause` suspends jobs in any status, so it runs only on a freshly
  created experiment; it refuses once the state file exists.

## Reading a tick

Every tick appends to `~/nrt_logs/nrt_advance_<EXPID>.log` and ends with two
machine-readable lines:

```
RELEASED_COUNT=4          # jobs written into the update file
PENDING_UPDATE_FILE=1     # a release is waiting for a run to apply it
```

`nrt_advance.py` exits `0` when it released something or had nothing to do, `1`
on a configuration error, and `2` when the forcing-data probe itself failed. The
last one matters: a broken ssh route must not read as "no new data".

## Forcing preprocessing

`nrt_preprocess.sh` invokes a **producer driver on an HPC**, which builds the
nudging forcing and transfers it to the HPC the experiment runs on. It is
asynchronous: it starts the driver and returns, so the days it asks for land for
a later tick to pick up. It is off unless the experiment was bootstrapped with
`--preprocess`.

Each tick asks for `NRT_PREPROCESS_DAYS` days from the frontier, and never past
the day after the experiment's last chunk (`EXPERIMENT.DATELIST` plus
`EXPERIMENT.NUMCHUNKS` months). Day D is released only once day D+1 is complete,
so the window must be at least 2 days.

The producer host is `NRT_HPC_HOST` and is independent of where the experiment
runs. Levante and LUMI are both supported. The driver is `nrt_forcing.sh` in a
clone of [nrt-storyline-forcing](https://github.com/DestinE-Climate-DT/nrt-storyline-forcing)
on that host, **not versioned with this repo**, and found at `NRT_HPC_SCRIPT`:

| `NRT_HPC_HOST` | default `NRT_HPC_SCRIPT` |
| --- | --- |
| `lumi*` | `/scratch/project_465002727/$USER/nrt-storyline-forcing/nrt_forcing.sh` |
| anything else | `/work/bk1580/$USER/nrt-storyline-forcing/nrt_forcing.sh` |

`$USER` is resolved **on the producer**, not on the VM.

The two repos are coupled only by this interface, which the driver must accept:

```
<driver> --dest-dir DIR [--dest-host HOST] [--config FILE] [--expid ID] [--plan] <FIRST_DAY> <LAST_DAY>
```

- `--plan` decides only and produces nothing. `nrt_preprocess.sh` runs it first,
  synchronously, then starts the real run detached.
- `--dest-dir` is the directory the release probes (`NRT_FORCING_DEST_DIR`, set
  by the tick), so the producer ships exactly where the release looks. The
  driver takes the grid from its last component. A tick refuses to run the
  producer when that directory cannot be resolved.
- `--dest-host` is the ssh alias the driver ships to (`NRT_FORCING_DEST_HOST`),
  resolved in the *producer's* ssh config. It is omitted, making the ship a
  local copy, when it equals `NRT_HPC_HOST` or is the word `local`; use `local`
  when one machine has two aliases.
- `--expid` is for the producer's logs only.
- `--config` selects per-user settings (`NRT_FORCING_CONF`), so one driver can
  serve several feeds.
- Exit `0` = work to do or started, `10` = nothing to do or already running,
  `3` = its checkout or config is missing. Anything but `0` and `10` makes the
  tick skip its release.

## Environment variables

Shared by `nrt_bootstrap.sh` and `nrt_cron_advance.sh` unless noted.

| Variable | Meaning | Default |
| --- | --- | --- |
| `NRT_DATA_HOST` | ssh alias for the probe (`--data-host`; baked in) | `PLATFORMS.<HPCARCH>.HOST` from the experiment's resolved config |
| `NRT_DATA_DIR` | remote forcing dir (`--data-dir`; baked in) | `<MODEL.INPUTS>/storyline_forcing/<MODEL.GRID_ATM>`, from the experiment's resolved config |
| `NRT_START_DATE` | experiment DATELIST (cron; `--start-date`) | `EXPERIMENT.DATELIST` from the same config |
| `NRT_MEMBERS` | members to advance (cron; `--members`) | `EXPERIMENT.MEMBERS`, else `fc0` |
| `NRT_EXP_BASEPATH` | experiments basepath | `[local]` path from `autosubmitrc` |
| `NRT_AS_CMD` | autosubmit executable | `autosubmit` |
| `NRT_PYTHON` | python for `nrt_advance.py`; must be >= 3.9 and able to import `autosubmit` | the interpreter in the `autosubmit` shebang |
| `NRT_LOG_DIR` | log directory | `~/nrt_logs` |
| `NRT_JOB_TYPES` | gated job types (baked in) | `RUN.WORKFLOW` from the same config: `SIM DN` for `end-to-end`, `SIM` otherwise |
| `NRT_UNTIL` | release ceiling (`--until`; baked in) | unset, data is the cap |
| `NRT_SSH_AUTH_SOCK` | ssh-agent socket for the AQUA_PUSH git push (baked in) | auto-detected |
| `NRT_SSH_KEY` | key authorized to push to the aqua-web repo (baked in) | unset |
| `NRT_CRON_MINUTES` | cron tick interval, 1-59 (bootstrap; `--every`) | `20` |
| `NRT_PREPARE_ONLY` | `1` = create, suspend and release only; no cron, no run (bootstrap; `--prepare-only`) | `0` |
| `NRT_FORCE_CREATE` | `1` = run `autosubmit create` even when a job list exists (bootstrap) | `0` |
| `NRT_DRY_RUN` | `1` = preview only; nothing submitted (`--dry-run`) | `0` |
| `NRT_LAG_DAYS` | extra calendar safety margin, held back from today (cron) | `0` |
| `NRT_RELAUNCH_RUN` | relaunch `autosubmit run` when a release needs one (cron) | `1` |
| `NRT_CONSUME_TIMEOUT` | seconds to wait for Autosubmit to apply the update file (cron) | `60` |
| `NRT_PREPROCESS` | `1` = ask the producer first in the tick (`--preprocess`; baked in) | `0` |
| `NRT_PREPROCESS_DAYS` | days requested per tick, from the frontier; at least 2 (cron; `--preprocess-days`) | `2` |
| `NRT_PREPROCESS_ONLY` | `1` = ask the producer and release nothing (cron; `--preprocess-only`) | `0` |
| `NRT_HPC_HOST` | ssh alias of the machine that runs the producer (`--hpc-host`; baked in) | `levante` |
| `NRT_HPC_SCRIPT` | producer driver on that machine (baked in) | per host, see above |
| `NRT_FORCING_DEST_HOST` | ssh alias the producer ships to, or `local` | `NRT_DATA_HOST` |
| `NRT_RESOLUTION` | producer target resolution | driver's config |
| `NRT_FORCING_CONF` | driver config file, for a second feed from one driver | driver's default |

Every variable above whose row names a flag can be given as that flag instead,
and the flag wins. `nrt_cron_advance.sh` and `nrt_bootstrap.sh` both print their
own flag list with `--help`.

To see what a tick will resolve for an experiment, without touching anything:

```bash
<AS python> nrt_advance.py --expid <EXPID> --exp-basepath <basepath> --print-settings
```

## Assumptions

- `CHUNKSIZEUNIT: month`, `CHUNKSIZE: 1`, `SPLITSIZEUNIT: day`,
  `SPLITSIZE: 1`, and DATELIST on the 1st of a month.
- Job names are `{EXPID}_{DATELIST}_{member}_{chunk}_{split}_{SIM|DN}`, with
  DN splits mapping 1:1 to SIM splits.
- Of the workflows that simulate, only `RUN.WORKFLOW: end-to-end` defines DN
  jobs, and there DN is gated alongside SIM because Autosubmit ranks `SUSPENDED`
  above `RUNNING`, so a suspended SIM would satisfy DN's `STATUS: RUNNING`
  dependency and release the DN chain early.
