#!/usr/bin/env bash
# Stop automating an NRT experiment: drop its cron entry and its state files.
#
#   nrt_teardown.sh <EXPID>
#
# Leaves the experiment itself alone: no job status is changed and nothing is
# removed from pkl/. Stop the run separately with `autosubmit stop <EXPID>`.

set -euo pipefail

EXPID=${1:?'usage: nrt_teardown.sh <EXPID>'}

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
# shellcheck source=runscripts/nrt/nrt_common.sh
. "${SCRIPT_DIR}/nrt_common.sh"

BASEPATH=$(nrt_basepath)
LOG_DIR=${NRT_LOG_DIR:-${HOME}/nrt_logs}
CRON_RE=$(nrt_cron_entry_re "${EXPID}")

if crontab -l 2>/dev/null | grep -qE "${CRON_RE}"; then
    # grep -v exits 1 when that entry was the only line, and pipefail would
    # then abort the teardown after the empty crontab had been installed.
    (crontab -l 2>/dev/null | grep -vE "${CRON_RE}" || true) | crontab -
    echo "removed the crontab entry for ${EXPID}"
else
    echo "no crontab entry for ${EXPID}"
fi

for f in "${BASEPATH}/${EXPID}/tmp/nrt_frontier.date" \
    "${BASEPATH}/${EXPID}/tmp/nrt_cron.line" \
    "${LOG_DIR}/nrt_${EXPID}.tick.lock"; do
    if [ -e "${f}" ]; then
        rm -f "${f}"
        echo "removed ${f}"
    fi
done

# pkl/ belongs to Autosubmit: an unconsumed release is reported, never removed.
UPDATE_FILE="${BASEPATH}/${EXPID}/pkl/updated_list_${EXPID}.txt"
if [ -e "${UPDATE_FILE}" ]; then
    echo "WARNING: an unapplied release is still in place; the next" \
        "\`autosubmit run ${EXPID}\` would consume it:"
    echo "  ${UPDATE_FILE}"
    echo "  remove it with:  rm ${UPDATE_FILE}"
fi

echo "logs kept in ${LOG_DIR}; stop the run with:  autosubmit stop ${EXPID}"
