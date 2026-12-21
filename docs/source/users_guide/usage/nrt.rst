.. _nrt:

Near-real-time (NRT) runs
-------------------------

Near-real-time (NRT) refers to producing simulation output with minimal delay, advancing the model as soon as the input forcing data becomes available on a daily scale so that results are ready shortly after each simulated day rather than only once a full chunk has finished. This makes the data usable for time-sensitive applications that need to follow the simulation as it progresses.

NRT mode runs the model one simulation day at a time, dividing each chunk into daily Autosubmit splits (one split = one simulation day). It is only supported for IFS-FESOM.

To enable it, set the following in your ``main.yml``:

.. code-block:: yaml

    CONFIGURATION:
        NRT: "True"

This makes the ``SIM`` job split-aware: each split restarts from the restart of the previous day and ``BACKUP`` takes the chunk-boundary restart. No other change is needed for a ``model`` run.

Configuration alone does not advance the experiment, though. The daily splits are suspended and released one day at a time as their forcing lands on the HPC, by a cron tick on the Autosubmit VM. Setting that up is a separate, one-time step, described in :ref:`nrt_operations`.

For ``end-to-end`` runs, each ``DN`` split depends on the matching ``SIM`` split, so applications flow daily instead of waiting for the chunk's last split.

Post-processing jobs (DQC, transfer, constant-variable fix)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

When the ``DQC``, ``TRANSFER``, and ``FIX_CONSTANT_VARIABLES`` jobs are enabled (``CONFIGURATION.ADDITIONAL_JOBS.*: "True"``), NRT also runs them per simulation day so that checked data is delivered shortly after each day completes rather than once the whole chunk has finished:

- ``DQC_BASIC`` runs once per ``SIM`` split, checking only that day's data.
- ``TRANSFER`` ships each day as soon as it passes ``DQC_BASIC``. Daily transfers within a chunk are serialized so they do not race on remote state or exceed datamover connection limits.
- ``FIX_CONSTANT_VARIABLES`` runs as soon as day 2 is simulated — instead of after the full first chunk — and back-fills the time-constant fields that the first day's check and transfer depend on.

Monthly-mean output (FDB stream ``clmn``) only lands in the FDB once a month is complete, so DQC and transfer handle it on the split that crosses the month boundary: ``DQC_BASIC`` re-checks the month's monthly profiles and ``TRANSFER`` ships the monthly means, both with the request widened back to the first day of that month.

The model's online monthly statistics restart with every daily split, so its ``clmn`` records hold only the last day of the month (state fields) or the month's accumulation divided by one day (fluxes). The ``DQC_BASIC`` split of the month's last day replaces them: before its monthly checks it recomputes every ``clmn`` record from the month's hourly and daily (``clte``) data and archives it under the same keys, so that day's checks and ``TRANSFER`` see the corrected records.

This per-day behaviour is applied by per-job toggle files under ``conf/toggles/`` — ``dqc-True-nrt-True.yml``, ``transfer-True-nrt-True.yml``, and ``fix_constant_variables-True-nrt-True.yml``. Each is off by default and loaded only when both its job and NRT are enabled, i.e. ``CONFIGURATION.ADDITIONAL_JOBS.<JOB>`` and ``CONFIGURATION.NRT`` are both ``"True"``. Enable all three together: if any is left disabled, its override references a job that does not exist.

``CLEAN`` stays per chunk: it runs after the chunk's last daily ``SIM`` split and archives the logs and rundirs of every daily split of that chunk.

AQUA and LRA
~~~~~~~~~~~~

When ``AQUA`` is enabled, ``AQUA_ANALYSIS`` and ``AQUA_PUSH`` start at chunk 2, once two months of data exist, and then run every chunk instead of every 12 chunks, with the storylines analysis configuration (``conf/toggles/aqua-True-nrt-True.yml``).

When ``LRA`` is enabled, ``LRA_GENERATOR`` builds the monthly LRA from the hourly (``sfc``, ``pl``) and daily (``o2d``, ``o3d``) FDB streams instead of the monthly ``clmn`` stream (``conf/toggles/lra-True-nrt-True.yml``). This requires ``CONFIGURATION.DATA_PORTFOLIO: full``, and the hourly and daily data of a month must stay in the FDB until its ``LRA_GENERATOR`` has completed.

.. note::
   NRT is only supported for IFS-FESOM.

Applications
~~~~~~~~~~~~

In order to enable the use case applications to run in the NRT, the usual procedure to enable applciations can be followed, via enabling them in the ``main.yml`` file.

Doing so will produce a workflow whose applications jobs run at a daily frequency, as opposed to applications being run at a monthly frequency (where supported).

The jobs for cleaning OPA outputs ``OPA_CLEAN_<APP>`` are adapted for NRT runs: they run after every model month and delete only the OPA outputs dated before the last two days of that month (see :ref:`Clean OPA <clean_opa>`).

.. _nrt_operations:

Setting up the daily release
~~~~~~~~~~~~~~~~~~~~~~~~~~~~

A cron job on the Autosubmit VM, the *tick*, runs every few minutes. Each tick releases the days whose forcing is complete on the HPC, in ``<MODEL.INPUTS>/storyline_forcing/<MODEL.GRID_ATM>``, and starts ``autosubmit run`` when there is something to run. This is called the *automation* below.

On the Autosubmit VM, as the experiment owner, with Autosubmit activated and ``autosubmit create <expid>`` done:

.. code-block:: bash

    NRT=/appl/AS/AUTOSUBMIT_DATA/<expid>/proj/<project>/runscripts/nrt
    OPTS="--every <minutes> --preprocess --hpc-host <host> [--until <YYYYMMDD>]"

    $NRT/nrt_bootstrap.sh <expid> --dry-run $OPTS       # preview, changes nothing
    $NRT/nrt_bootstrap.sh <expid> --prepare-only $OPTS  # suspend the daily jobs, release the days already there, save the cron line
    autosubmit monitor <expid>                          # the daily jobs show SUSPENDED until the run starts
    $NRT/nrt_golive.sh <expid>                          # turn the automation on, start the run: prints ARMED

The options, saved in the cron line by ``--prepare-only``:

- ``--every <minutes>``: tick interval, default 20.
- ``--preprocess --hpc-host <host>``: each tick requests the forcing from the producer on that host (:ref:`nrt_producer`).
- ``--until <YYYYMMDD>``: optional, release no day after this date. Not needed to stop at the experiment's last day: the tick stops there by itself.

If the dry run stops with ``no --data-dir``, the forcing directory cannot be read from the configuration (the default ``MODEL.INPUTS`` is resolved only at job time). Run ``export NRT_DATA_DIR=<forcing dir>`` with an absolute path, then both calls again.

.. note::
   Do not run ``autosubmit create`` on an experiment once its automation is on, even after a configuration change: on an NRT job list it deletes the job list and builds a new one in which every job, completed days included, is ``WAITING``, so the daily gating is lost.

.. _nrt_producer:

Producing the forcing
~~~~~~~~~~~~~~~~~~~~~

Each tick asks the producer, `nrt-storyline-forcing <https://github.com/DestinE-Climate-DT/nrt-storyline-forcing>`_, for the next two days. It runs on ``--hpc-host`` (``levante`` by default, or ``lumi-cluster``), builds the forcing from ERA5 and ships it to the directory the tick checks. It runs detached, so a later tick releases what it ships.

Once per producer host, install it as its README describes, in the clone the tick calls (``$USER`` on that host):

- Levante: ``/work/bk1580/$USER/nrt-storyline-forcing``
- LUMI: ``/scratch/project_465002727/$USER/nrt-storyline-forcing``

To install it elsewhere, ``export NRT_HPC_SCRIPT=<clone>/nrt_forcing.sh`` (an absolute path) before the bootstrap, or once the automation is on add it to ``tmp/nrt_cron.line`` and run ``$NRT/nrt_golive.sh <expid>``.

The VM must reach the producer host with ``ssh -o BatchMode=yes``, and the producer host the experiment's HPC under the platform's ``HOST`` alias (e.g. ``mn5-cluster1``). When both are one machine, pass that alias as ``--hpc-host``, so the forcing is copied locally.

To request more than two days per tick, add ``NRT_PREPROCESS_DAYS=<N>`` to ``tmp/nrt_cron.line`` and run ``$NRT/nrt_golive.sh <expid>``. A ``tco1279`` day is 5 GiB to ship, a ``tco79`` day 21 MB.

Day-to-day operations
~~~~~~~~~~~~~~~~~~~~~

.. list-table::
   :header-rows: 1

   * - To
     - Run
     - What it does
   * - See what the last ticks did
     - ``tail -50 ~/nrt_logs/nrt_advance_<expid>.log``
     - Shows the tick log: one block per tick, newest at the bottom.
   * - Check the automation is on
     - ``crontab -l | grep "nrt_cron_advance.sh <expid>"``
     - Prints the experiment's cron line. If it prints nothing, the automation is off and no new day is released.
   * - Check the simulation is running
     - ``pgrep -af "autosubmit run <expid>"``
     - Prints the ``autosubmit run`` process. Nothing printed while waiting for forcing is normal: the next tick that releases a day starts it again.
   * - Turn the automation off
     - ``crontab -l | grep -vE "nrt_cron_advance\.sh <expid>( |$)" | crontab -``
     - Removes only this experiment's cron line. No new day is released or requested; days already released still run.
   * - Stop everything, e.g. to apply a fix or change the configuration
     - Turn the automation off, then ``autosubmit stop <expid>``
     - Stops ``autosubmit run``. Jobs already on the HPC keep running; no new job is submitted.
   * - Turn the automation back on, after either of the two rows above
     - ``$NRT/nrt_golive.sh <expid>``
     - Puts the cron line back and starts ``autosubmit run`` if it is not running. The experiment continues from the last released day.
   * - Ask the producer for the next days now, without waiting for a tick
     - ``$NRT/nrt_cron_advance.sh <expid> --preprocess-only --hpc-host <host>``
     - Sends the request only: releases nothing, starts nothing. Export first any ``NRT_*`` variable you set before the bootstrap.
   * - Recover after a crash
     - Stop everything, then ``autosubmit recovery <expid> --all -s``, then turn the automation back on
     - Jobs with a ``COMPLETED`` marker on the HPC become ``COMPLETED``, the others ``WAITING``. Days not yet released stay ``SUSPENDED``.
   * - End the automation, once each tick prints ``gated jobs missing from the job list`` (the last day is released)
     - ``$NRT/nrt_teardown.sh <expid>``, then, once the last jobs have completed, ``autosubmit stop <expid>``
     - Removes the cron line and the NRT state files, then stops ``autosubmit run``. Stopping earlier would leave the last day's remaining jobs unsubmitted.

.. warning::
   ``nrt_teardown.sh`` is only for the end of the experiment. After it, the automation cannot be turned back on, and a new bootstrap would suspend every day again, completed days included. For a fix during the run, use Stop everything and Turn the automation back on.

Reading the tick log
~~~~~~~~~~~~~~~~~~~~

The release part of a tick that releases two days of an ``end-to-end`` run:

.. code-block:: text

    === NRT advance <expid>: 2026-10-26T09:20:01+02:00
    expid=<expid>  start=2017-01-01  ceiling=2026-10-26  members=['fc0']  jobs=['SIM', 'DN']  data=<host>:<forcing dir>
    Forcing verified and job list checked through 2017-01-07
    Releasing days 2017-01-06..2017-01-07 (4 jobs) via /appl/AS/AUTOSUBMIT_DATA/<expid>/pkl/updated_list_<expid>.txt
    Update file consumed by Autosubmit
    RELEASED_COUNT=4
    PENDING_UPDATE_FILE=0
    autosubmit run <expid> already active
    === Done: 2026-10-26T09:20:09+02:00

Before the release, each tick prints its producer request: ``forcing request: <first>..<last> ...``, the producer's plan, and ``NRT_SUBMITTED <pid>`` when it started the producer. A day is released once its forcing and the next day's are complete. Most ticks release nothing and print ``Forcing for <day> not yet complete on <host>``.

Troubleshooting
~~~~~~~~~~~~~~~

.. list-table::
   :header-rows: 1

   * - Symptom
     - Fix
   * - ``Forcing for <day> not yet complete`` for too long
     - That day's or the next day's forcing is missing or incomplete (a day is four ``rlxmlsh`` files of one size): ``ssh <host> ls -l <forcing dir>``.
   * - ``the forcing-data probe itself failed``
     - The VM cannot list the forcing directory: check ``ssh <host> true``.
   * - ``update file ... has not been consumed yet``, repeatedly
     - The run does not start: see ``~/nrt_logs/autosubmit_run_<expid>.log``.
   * - ``nrt_forcing.sh not found or not executable on <host>``
     - Install the producer as in :ref:`nrt_producer`.
   * - ``forcing request ... failed (rc=<N>): releasing nothing this tick``
     - Read the producer's logs on its host: ``nrt_preprocess.log`` and ``logs/<grid>/`` in its clone.
   * - ``advance failed (rc=1)``
     - Read the ``ERROR:`` line above it.
   * - No new ``=== NRT advance`` block
     - The automation is off: check it is on (``crontab -l``) and turn it back on with ``$NRT/nrt_golive.sh <expid>``.
   * - ``autosubmit run`` stops with eCode 7014 right after ``Loading updated list``
     - The update file has an invalid status; the tick only writes ``WAITING``. Remove ``pkl/updated_list_<expid>.txt``; the next tick writes its release again.
