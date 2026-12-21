#!/usr/bin/env bash
# Arm an NRT experiment: install its saved cron tick and start the run.
#
#   nrt_golive.sh <EXPID>
#
# Split out of nrt_bootstrap.sh so an experiment prepared with
# NRT_PREPARE_ONLY=1 can still be armed: re-running the bootstrap re-enters
# --init-pause, which refuses once the experiment holds state.

set -euo pipefail

EXPID=${1:?'usage: nrt_golive.sh <EXPID>'}
AS_CMD=${NRT_AS_CMD:-autosubmit}
LOG_DIR=${NRT_LOG_DIR:-${HOME}/nrt_logs}

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=runscripts/nrt/nrt_common.sh
. "${SCRIPT_DIR}/nrt_common.sh"

AS_CMD_PATH=$(nrt_as_cmd_path "${AS_CMD}")
BASEPATH=$(nrt_basepath)
CRON_FILE="${BASEPATH}/${EXPID}/tmp/nrt_cron.line"
CRON_RE=$(nrt_cron_entry_re "${EXPID}")

if [ ! -s "${CRON_FILE}" ]; then
    echo "ERROR: no cron line at ${CRON_FILE}: run nrt_bootstrap.sh first" >&2
    exit 1
fi

(
    crontab -l 2>/dev/null | grep -vE "${CRON_RE}" || true
    cat "${CRON_FILE}"
) | crontab -

# The crontab is the only record that an experiment is armed, so report it
# from a read-back rather than from the install having exited 0.
if ! crontab -l 2>/dev/null | grep -E "${CRON_RE}"; then
    echo "ERROR: crontab entry for ${EXPID} is not there after installing it" >&2
    exit 1
fi
echo "ARMED: the tick above releases new days on its own from now on."

mkdir -p "${LOG_DIR}"
nrt_start_run "${AS_CMD_PATH}" "${EXPID}" "${LOG_DIR}"
