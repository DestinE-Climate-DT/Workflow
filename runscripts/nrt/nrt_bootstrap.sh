#!/usr/bin/env bash
# One-shot NRT experiment bootstrap: create the experiment, suspend SIM/DN,
# install the cron tick and start the run.
#
# Usage:
#   nrt_bootstrap.sh <EXPID>
#     --until D    release no further than that day (a cold start or backfill;
#                  without it the forcing data on the HPC is the only cap)
#     --every N    cron tick interval in minutes
#     --preprocess each tick asks the producer for the days it is waiting on
#     --hpc-host H the machine that runs the producer (default levante)
#     --prepare-only  suspend and release, but install no cron and start no run
#     --dry-run    decide and print only; change no status, install no cron
#
# The expid is the only required argument; everything else is read from the
# experiment's own config. Environment variables are documented in README.md.

set -euo pipefail
trap 'echo "ERROR: nrt_bootstrap.sh aborted at line ${LINENO}" >&2' ERR

EXPID=""
UNTIL=${NRT_UNTIL:-}
INTERVAL=${NRT_CRON_MINUTES:-20}
AS_CMD=${NRT_AS_CMD:-autosubmit}
LOG_DIR=${NRT_LOG_DIR:-${HOME}/nrt_logs}
PREPROCESS=${NRT_PREPROCESS:-0}
HPC_HOST=${NRT_HPC_HOST:-}
PREPARE_ONLY=${NRT_PREPARE_ONLY:-0}
DRY_RUN=${NRT_DRY_RUN:-0}

usage() {
    awk 'NR > 1 { if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print }' "$0"
}

while [ $# -gt 0 ]; do
    case $1 in
    --until) UNTIL=${2:?'--until needs YYYYMMDD'} && shift ;;
    --every) INTERVAL=${2:?'--every needs a number of minutes'} && shift ;;
    --preprocess) PREPROCESS=1 ;;
    --hpc-host) HPC_HOST=${2:?'--hpc-host needs an ssh host or alias'} && shift ;;
    --prepare-only) PREPARE_ONLY=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h | --help)
        usage
        exit 0
        ;;
    *)
        if [ -n "${EXPID}" ] || [[ $1 == -* ]]; then
            echo "ERROR: unexpected argument '$1'" >&2
            usage >&2
            exit 1
        fi
        EXPID=$1
        ;;
    esac
    shift
done

: "${EXPID:?'pass the expid as the first argument'}"

if [ -n "${UNTIL}" ] && ! [[ ${UNTIL} =~ ^[0-9]{8}$ ]]; then
    echo "ERROR: UNTIL must be YYYYMMDD (got '${UNTIL}')" >&2
    exit 1
fi
if ! [[ ${INTERVAL} =~ ^[0-9]+$ ]] || [ "${INTERVAL}" -lt 1 ] || [ "${INTERVAL}" -gt 59 ]; then
    echo "ERROR: INTERVAL_MINUTES must be 1-59 (got '${INTERVAL}')" >&2
    exit 1
fi

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=runscripts/nrt/nrt_common.sh
. "${SCRIPT_DIR}/nrt_common.sh"

# Full paths: the crontab runs with a minimal PATH, and the shell activation
# that puts `autosubmit` on PATH only happens for interactive sessions.
AS_CMD_PATH=$(nrt_as_cmd_path "${AS_CMD}")
PYTHON_PATH=${NRT_PYTHON:-$(nrt_python_path "${AS_CMD_PATH}")}
echo "autosubmit=${AS_CMD_PATH}"
echo "python=${PYTHON_PATH} ($("${PYTHON_PATH}" -V 2>&1))"

BASEPATH=$(nrt_basepath)

CONF_DIR="${BASEPATH}/${EXPID}/conf"
for f in "${CONF_DIR}/minimal.yml" "${CONF_DIR}/main.yml"; do
    if [ ! -f "${f}" ]; then
        echo "ERROR: ${f} not found: put minimal.yml and main.yml in place first" >&2
        exit 1
    fi
done

echo "expid=${EXPID}  cron tick=every ${INTERVAL} min${UNTIL:+  ceiling=${UNTIL}}"

# `create` is destructive here: Autosubmit 4.1.16 force-resets the graph when
# any JOBS.*.SPLITS is `auto`, which NRT sets on SIM and DQC_BASIC, discarding
# every COMPLETED day. Only create when there is no job list.
JOB_LIST_PKL="${BASEPATH}/${EXPID}/pkl/job_list_${EXPID}.pkl"
if [ "${DRY_RUN}" = "1" ]; then
    echo "[dry-run] ${AS_CMD_PATH} create ${EXPID} -np"
elif [ -f "${JOB_LIST_PKL}" ] && [ "${NRT_FORCE_CREATE:-0}" != "1" ]; then
    echo "job list already exists, skipping create: ${JOB_LIST_PKL}"
    echo "  (re-creating would reset every job to WAITING; NRT_FORCE_CREATE=1 to insist)"
else
    "${AS_CMD_PATH}" create "${EXPID}" -np
fi

# Point the crontab at the project copy, not this checkout.
NRT_DIR=${SCRIPT_DIR}
for d in "${BASEPATH}/${EXPID}/proj/"*/runscripts/nrt; do
    if [ -d "${d}" ]; then
        NRT_DIR=${d}
        break
    fi
done

# DATELIST, MEMBERS, the forcing directory and the HPC's ssh alias are read
# from the experiment's own config by the release itself, so they are never
# passed on and never baked into the cron line.
# shellcheck disable=SC2206  # NRT_JOB_TYPES is a word list
ADVANCE_ARGS=(
    --expid "${EXPID}" --exp-basepath "${BASEPATH}"
    --autosubmit "${AS_CMD_PATH}" --init-pause --consume-timeout 0
    ${NRT_DATA_HOST:+--data-host "${NRT_DATA_HOST}"}
    ${NRT_DATA_DIR:+--data-dir "${NRT_DATA_DIR}"}
    ${NRT_JOB_TYPES:+--job-types ${NRT_JOB_TYPES}}
    ${UNTIL:+--date "${UNTIL}"}
)
if [ "${DRY_RUN}" = "1" ]; then
    ADVANCE_ARGS+=(--dry-run)
fi
"${PYTHON_PATH}" "${NRT_DIR}/nrt_advance.py" "${ADVANCE_ARGS[@]}"

if [ "${DRY_RUN}" = "1" ]; then
    echo "dry-run complete: no job statuses changed, no cron installed," \
        "nothing started."
    exit 0
fi

CRON_ENV="NRT_AS_CMD=${AS_CMD_PATH} NRT_PYTHON=${PYTHON_PATH}"
CRON_ENV="${CRON_ENV} NRT_EXP_BASEPATH=${BASEPATH}"
if [ -n "${NRT_DATA_HOST:-}" ]; then
    CRON_ENV="${CRON_ENV} NRT_DATA_HOST=${NRT_DATA_HOST}"
fi
if [ -n "${NRT_DATA_DIR:-}" ]; then
    CRON_ENV="${CRON_ENV} NRT_DATA_DIR=${NRT_DATA_DIR}"
fi
if [ -n "${NRT_JOB_TYPES:-}" ]; then
    CRON_ENV="${CRON_ENV} NRT_JOB_TYPES=\"${NRT_JOB_TYPES}\""
fi
# Bake the live agent socket into the crontab: cron has no agent of its own.
NRT_SSH_AUTH_SOCK_VAL=${NRT_SSH_AUTH_SOCK:-${SSH_AUTH_SOCK:-}}
if [ -S "${NRT_SSH_AUTH_SOCK_VAL}" ]; then
    CRON_ENV="${CRON_ENV} NRT_SSH_AUTH_SOCK=${NRT_SSH_AUTH_SOCK_VAL}"
fi
if [ -n "${NRT_SSH_KEY:-}" ]; then
    CRON_ENV="${CRON_ENV} NRT_SSH_KEY=${NRT_SSH_KEY}"
fi
if [ -n "${UNTIL}" ]; then
    CRON_ENV="${CRON_ENV} NRT_UNTIL=${UNTIL}"
fi
if [ "${PREPROCESS}" = "1" ]; then
    CRON_ENV="${CRON_ENV} NRT_PREPROCESS=1"
fi
# Without these the tick falls back to the levante default, which is a working
# host, so a LUMI feed would silently produce on the wrong machine.
if [ -n "${HPC_HOST}" ]; then
    CRON_ENV="${CRON_ENV} NRT_HPC_HOST=${HPC_HOST}"
fi
if [ -n "${NRT_HPC_SCRIPT:-}" ]; then
    CRON_ENV="${CRON_ENV} NRT_HPC_SCRIPT=${NRT_HPC_SCRIPT}"
fi
CRON_LINE="*/${INTERVAL} * * * * ${CRON_ENV} ${NRT_DIR}/nrt_cron_advance.sh ${EXPID}"
echo "${CRON_LINE}" >"${BASEPATH}/${EXPID}/tmp/nrt_cron.line"
echo "saved cron line to ${BASEPATH}/${EXPID}/tmp/nrt_cron.line"

# Prepare-only: no cron, no run; nothing simulates until both are started.
if [ "${PREPARE_ONLY}" = "1" ]; then
    echo "prepare-only: SIM/DN suspended and covered days released to WAITING."
    echo "NOT ARMED: cron NOT installed, 'autosubmit run' NOT started."
    echo "inspect with:  ${AS_CMD_PATH} monitor ${EXPID}"
    echo "go live with:  ${NRT_DIR}/nrt_golive.sh ${EXPID}"
    exit 0
fi

export NRT_AS_CMD="${AS_CMD_PATH}" NRT_LOG_DIR="${LOG_DIR}"
exec "${NRT_DIR}/nrt_golive.sh" "${EXPID}"
