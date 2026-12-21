#!/usr/bin/env bash
# Cron wrapper for one NRT tick: ask the producer for the next days (optional),
# release the days whose forcing has landed on the HPC, and relaunch
# `autosubmit run` when there is something for it to pick up.
#
#   */20 * * * * /path/to/nrt_cron_advance.sh <EXPID>
#
# The expid is the only required argument: the start date, the members, the
# forcing directory and the HPC's ssh alias all come from the experiment's own
# config. Pass a flag to override one. Environment variables are documented in
# README.md; every flag below has one, and the flag wins.
#
#   nrt_cron_advance.sh <EXPID>
#     --start-date D   --members "fc0 fc1"  --until D     --lag N
#     --data-dir DIR   --data-host HOST     --preprocess
#     --preprocess-days N                   --preprocess-only
#     --hpc-host HOST  (the machine that runs the producer, default levante)
#     --dry-run        (release nothing, start nothing)

set -uo pipefail

EXPID=""
START_DATE=${NRT_START_DATE:-}
MEMBERS=${NRT_MEMBERS:-}
DATA_HOST=${NRT_DATA_HOST:-}
DATA_DIR=${NRT_DATA_DIR:-}
LAG=${NRT_LAG_DAYS:-0}
UNTIL=${NRT_UNTIL:-}
RELAUNCH_RUN=${NRT_RELAUNCH_RUN:-1}
AS_CMD=${NRT_AS_CMD:-autosubmit}
LOG_DIR=${NRT_LOG_DIR:-${HOME}/nrt_logs}
JOB_TYPES=${NRT_JOB_TYPES:-}
CONSUME_TIMEOUT=${NRT_CONSUME_TIMEOUT:-}
PREPROCESS=${NRT_PREPROCESS:-0}
PREPROCESS_DAYS=${NRT_PREPROCESS_DAYS:-2}
PREPROCESS_ONLY=${NRT_PREPROCESS_ONLY:-0}
HPC_HOST=${NRT_HPC_HOST:-}
DRY_RUN=${NRT_DRY_RUN:-0}

usage() {
    awk 'NR > 1 { if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print }' "$0"
}

while [ $# -gt 0 ]; do
    case $1 in
    --start-date) START_DATE=${2:?'--start-date needs YYYYMMDD'} && shift ;;
    --members) MEMBERS=${2:?'--members needs a member list'} && shift ;;
    --until) UNTIL=${2:?'--until needs YYYYMMDD'} && shift ;;
    --lag) LAG=${2:?'--lag needs a number of days'} && shift ;;
    --data-dir) DATA_DIR=${2:?'--data-dir needs a directory'} && shift ;;
    --data-host) DATA_HOST=${2:?'--data-host needs an ssh host or alias'} && shift ;;
    --preprocess) PREPROCESS=1 ;;
    --preprocess-days) PREPROCESS_DAYS=${2:?'--preprocess-days needs a number'} && shift ;;
    --preprocess-only) PREPROCESS=1 && PREPROCESS_ONLY=1 ;;
    --hpc-host) HPC_HOST=${2:?'--hpc-host needs an ssh host or alias'} && shift ;;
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
# Day D is released once day D+1 is complete, so one day would never advance.
if ! [[ ${PREPROCESS_DAYS} =~ ^[0-9]+$ ]] || [ "${PREPROCESS_DAYS}" -lt 2 ]; then
    echo "ERROR: --preprocess-days must be at least 2 (got '${PREPROCESS_DAYS}')" >&2
    exit 1
fi

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=runscripts/nrt/nrt_common.sh
. "${SCRIPT_DIR}/nrt_common.sh"

PYTHON_CMD=${NRT_PYTHON:-}
if [ -z "${PYTHON_CMD}" ]; then
    PYTHON_CMD=$(nrt_python_path "$(nrt_as_cmd_path "${AS_CMD}")") || exit 1
fi
EXP_BASEPATH=$(nrt_basepath) || exit 1

_resolve_ssh_auth_sock() {
    local s
    for s in "${NRT_SSH_AUTH_SOCK:-}" "${SSH_AUTH_SOCK:-}" \
        "/run/user/$(id -un)/ssh-agent.socket" \
        "/run/user/$(id -u)/ssh-agent.socket"; do
        if [ -n "${s}" ] && [ -S "${s}" ]; then
            echo "${s}"
            return 0
        fi
    done
    echo "${NRT_SSH_AUTH_SOCK:-${SSH_AUTH_SOCK:-}}"
}
SSH_AUTH_SOCK_VAL=$(_resolve_ssh_auth_sock)
SSH_KEY=${NRT_SSH_KEY:-}
SSH_AGENT_SOCK_FALLBACK=${HOME}/.nrt_ssh_agent.sock

mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/nrt_advance_${EXPID}.log"

# Two ticks that overlap would both move an update file into pkl/ and one
# release would vanish, so the tick refuses to run twice rather than serialise.
if ! command -v flock >/dev/null 2>&1; then
    echo "ERROR: flock not found, and a tick must not run unserialised" >&2
    exit 1
fi
LOCK_FILE=${LOG_DIR}/nrt_${EXPID}.tick.lock
exec 9>"${LOCK_FILE}"
if ! flock -n 9; then
    echo "=== NRT advance ${EXPID}: $(date -Iseconds) skipped, ${LOCK_FILE} held by a running tick" |
        tee -a "${LOG_FILE}"
    exit 0
fi

# cron has no ssh-agent, so AQUA_PUSH's git push would fail without this.
ensure_ssh_agent_key() {
    export SSH_AUTH_SOCK="${SSH_AUTH_SOCK_VAL}"

    if [ -z "${SSH_KEY}" ]; then
        return 0
    fi
    if [ ! -f "${SSH_KEY}" ]; then
        echo "WARNING: NRT_SSH_KEY ${SSH_KEY} not found: AQUA_PUSH figure push may fail"
        return 0
    fi

    # `ssh-add -l`: 0 = has keys, 1 = up but empty, 2 = unreachable.
    ssh-add -l >/dev/null 2>&1
    if [ $? -eq 2 ]; then
        echo "ssh-agent ${SSH_AUTH_SOCK} unreachable, using NRT-managed agent ${SSH_AGENT_SOCK_FALLBACK}"
        SSH_AUTH_SOCK="${SSH_AGENT_SOCK_FALLBACK}" ssh-add -l >/dev/null 2>&1
        if [ $? -eq 2 ]; then
            rm -f "${SSH_AGENT_SOCK_FALLBACK}"
            ssh-agent -a "${SSH_AGENT_SOCK_FALLBACK}" >/dev/null 2>&1 9>&- ||
                echo "WARNING: could not start NRT-managed ssh-agent: AQUA_PUSH may fail"
        fi
        export SSH_AUTH_SOCK="${SSH_AGENT_SOCK_FALLBACK}"
    fi

    local key_fp
    key_fp=$(ssh-keygen -lf "${SSH_KEY}" 2>/dev/null | awk '{print $2}')
    if [ -z "${key_fp}" ] || ! ssh-add -l 2>/dev/null | grep -qF "${key_fp}"; then
        # shellcheck disable=SC1007  # DISPLAY= stops ssh-add prompting
        if DISPLAY= SSH_ASKPASS_REQUIRE=never ssh-add "${SSH_KEY}" </dev/null >/dev/null 2>&1; then
            echo "loaded ${SSH_KEY} into ssh-agent ${SSH_AUTH_SOCK}"
        else
            echo "WARNING: could not load ${SSH_KEY} (passphrase-protected?): AQUA_PUSH may fail"
        fi
    fi
}

# Ask the producer for the days the release is waiting on. Asynchronous: what
# it generates lands on the HPC for a later tick's probe, never this one's.
run_preprocess() {
    local frontier_file settings dest_dir dest_host start numchunks first last limit rc
    frontier_file="${EXP_BASEPATH}/${EXPID}/tmp/nrt_frontier.date"
    if [ ! -f "${frontier_file}" ]; then
        echo "WARNING: no frontier state at ${frontier_file}: skipping the forcing request"
        return 0
    fi
    settings=$("${PYTHON_CMD}" "${SCRIPT_DIR}/nrt_advance.py" --expid "${EXPID}" \
        --exp-basepath "${EXP_BASEPATH}" --print-settings 2>/dev/null)
    # The producer ships to the directory and machine the release probes, so
    # both are the release's own, never the producer's defaults. The alias is
    # resolved on the producer's machine, hence its own override.
    dest_dir=${DATA_DIR:-$(sed -n 's/^DATA_DIR=//p' <<<"${settings}")}
    dest_host=${NRT_FORCING_DEST_HOST-${DATA_HOST:-$(sed -n 's/^DATA_HOST=//p' <<<"${settings}")}}
    if [ -z "${dest_dir}" ]; then
        echo "ERROR: no forcing directory for ${EXPID}: set NRT_DATA_DIR or pass --data-dir"
        return 1
    fi
    first=$(date -u -d "$(cat "${frontier_file}") + 1 day" +%Y%m%d) || return 0
    last=$(date -u -d "${first} + $((PREPROCESS_DAYS - 1)) days" +%Y%m%d) || return 0

    # Day D needs day D+1's records, so the last day worth asking for is the
    # one after the experiment's last chunk.
    start=${START_DATE:-$(sed -n 's/^DATELIST=//p' <<<"${settings}" | grep -o '[0-9]\{8\}' | head -1)}
    numchunks=$(sed -n 's/^NUMCHUNKS=//p' <<<"${settings}")
    if [ -n "${start}" ] && [ -n "${numchunks}" ]; then
        limit=$(date -u -d "${start} + ${numchunks} months" +%Y%m%d) || return 0
        if [ "${first}" -ge "${limit}" ]; then
            echo "the frontier is at the experiment's end: no forcing to request"
            return 0
        fi
        if [ "${last}" -gt "${limit}" ]; then
            last=${limit}
        fi
    fi

    NRT_FORCING_DEST_DIR=${dest_dir} NRT_FORCING_DEST_HOST=${dest_host} \
        NRT_HPC_HOST=${HPC_HOST} NRT_EXPID=${EXPID} NRT_DRY_RUN=${DRY_RUN} \
        "${SCRIPT_DIR}/nrt_preprocess.sh" "${first}" "${last}"
    rc=$?
    if [ ${rc} -ne 0 ] && [ ${rc} -ne 10 ]; then
        echo "ERROR: forcing request for ${first}..${last} failed (rc=${rc}):" \
            "releasing nothing this tick"
        return 1
    fi
}

run_tick() {
    local tick_out advance_rc released pending
    local -a advance_args
    echo "=== NRT advance ${EXPID}: $(date -Iseconds)"

    ensure_ssh_agent_key

    if [ "${PREPROCESS}" = "1" ] && ! run_preprocess; then
        return 0
    fi
    if [ "${PREPROCESS_ONLY}" = "1" ]; then
        echo "preprocess-only: nothing released, no run started"
        return 0
    fi

    # shellcheck disable=SC2206  # MEMBERS and JOB_TYPES are word lists
    advance_args=(
        --expid "${EXPID}" --exp-basepath "${EXP_BASEPATH}"
        --autosubmit "${AS_CMD}" --lag "${LAG}"
        ${START_DATE:+--start-date "${START_DATE}"}
        ${MEMBERS:+--members ${MEMBERS}}
        ${JOB_TYPES:+--job-types ${JOB_TYPES}}
        ${DATA_HOST:+--data-host "${DATA_HOST}"}
        ${DATA_DIR:+--data-dir "${DATA_DIR}"}
        ${UNTIL:+--date "${UNTIL}"}
        ${CONSUME_TIMEOUT:+--consume-timeout "${CONSUME_TIMEOUT}"}
    )
    if [ "${DRY_RUN}" = "1" ]; then
        advance_args+=(--dry-run)
    fi

    tick_out=$(mktemp "${TMPDIR:-/tmp}/nrt_${EXPID}.XXXXXX")
    # -u: unbuffered, so an error lands after the banner it belongs to.
    "${PYTHON_CMD}" -u "${SCRIPT_DIR}/nrt_advance.py" "${advance_args[@]}" >"${tick_out}" 2>&1
    advance_rc=$?
    cat "${tick_out}"
    released=$(sed -n 's/^RELEASED_COUNT=//p' "${tick_out}" | tail -1)
    pending=$(sed -n 's/^PENDING_UPDATE_FILE=//p' "${tick_out}" | tail -1)
    rm -f "${tick_out}"

    if [ ${advance_rc} -eq 2 ]; then
        echo "the forcing-data probe itself failed, which is NOT an empty feed:" \
            "check the ssh route to the HPC and the forcing directory"
        return 0
    fi
    if [ ${advance_rc} -ne 0 ]; then
        echo "advance failed (rc=${advance_rc}): nothing released, retrying next tick"
        return 0
    fi
    if [ "${RELAUNCH_RUN}" != "1" ] || [ "${DRY_RUN}" = "1" ]; then
        return 0
    fi
    # A run is only needed to consume a release: without one, starting it would
    # just exit again, and at a 20-minute tick that is hundreds of empty cycles.
    if [ "${released:-0}" -eq 0 ] && [ "${pending:-0}" -eq 0 ]; then
        echo "nothing released and no update file waiting: run left as it is"
        return 0
    fi
    nrt_start_run "${AS_CMD}" "${EXPID}" "${LOG_DIR}"
}

{
    run_tick
    echo "=== Done: $(date -Iseconds)"
} 2>&1 | tee -a "${LOG_FILE}"
