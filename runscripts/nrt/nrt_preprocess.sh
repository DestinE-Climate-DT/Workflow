#!/usr/bin/env bash
# Ask the storyline-forcing producer on an HPC for a range of days.
#
#   nrt_preprocess.sh <FIRST_DAY> <LAST_DAY>
#
# Plans synchronously, then starts the producer detached and returns. Exit 0:
# started; 10: nothing to do, or a run is in progress; anything else: failure.
# The driver's interface and the environment variables are in README.md.

set -uo pipefail

FIRST_DAY=${1:?'usage: nrt_preprocess.sh <FIRST_DAY> <LAST_DAY>'}
LAST_DAY=${2:?'usage: nrt_preprocess.sh <FIRST_DAY> <LAST_DAY>'}
RESOLUTION=${NRT_RESOLUTION:-}
HOST=${NRT_HPC_HOST:-levante}

# Where the producer is cloned, per host. $USER is left unexpanded on purpose:
# it is the HPC user, not the VM user, so the remote shell resolves it.
case ${HOST} in
lumi*) DEFAULT_SCRIPT='/scratch/project_465002727/$USER/nrt-storyline-forcing/nrt_forcing.sh' ;;
*) DEFAULT_SCRIPT='/work/bk1580/$USER/nrt-storyline-forcing/nrt_forcing.sh' ;;
esac

SCRIPT=${NRT_HPC_SCRIPT:-${DEFAULT_SCRIPT}}
CONF=${NRT_FORCING_CONF:-}
DEST_DIR=${NRT_FORCING_DEST_DIR:-}
DEST_HOST=${NRT_FORCING_DEST_HOST-}
EXPID=${NRT_EXPID:-}
DRY_RUN=${NRT_DRY_RUN:-0}

for day in "${FIRST_DAY}" "${LAST_DAY}"; do
    if ! [[ ${day} =~ ^[0-9]{8}$ ]]; then
        echo "ERROR: days must be YYYYMMDD (got '${day}')" >&2
        exit 1
    fi
done
if [ "${LAST_DAY}" -lt "${FIRST_DAY}" ]; then
    echo "ERROR: LAST_DAY ${LAST_DAY} precedes FIRST_DAY ${FIRST_DAY}" >&2
    exit 1
fi

# A destination on the producer's own machine is a local copy: the alias is the
# VM's, and a machine cannot always ssh to itself.
if [ "${DEST_HOST}" = local ] || [ "${DEST_HOST}" = "${HOST}" ]; then
    DEST_HOST=""
fi

# The resolution belongs in the config; accept it here only to override.
ARGS=""
[ -n "${CONF}" ] && ARGS="--config ${CONF}"
[ -n "${DEST_DIR}" ] && ARGS="${ARGS} --dest-dir ${DEST_DIR}"
[ -n "${DEST_HOST}" ] && ARGS="${ARGS} --dest-host ${DEST_HOST}"
[ -n "${EXPID}" ] && ARGS="${ARGS} --expid ${EXPID}"
ENVS=""
[ -n "${RESOLUTION}" ] && ENVS="NRT_RESOLUTION=${RESOLUTION}"

echo "forcing request: ${FIRST_DAY}..${LAST_DAY}${RESOLUTION:+ (${RESOLUTION})}" \
    "${EXPID:+for ${EXPID} }on ${HOST}:${SCRIPT}"

# One ssh session: plan to classify the request, then start the real run
# detached. ${SCRIPT} may carry a literal $USER, which the remote shell expands.
remote=$(
    cat <<REMOTE
# --- start of remote script, run on ${HOST} ---
set -u
if [ ! -x "${SCRIPT}" ]; then
    echo "NRT_NO_SCRIPT ${SCRIPT}"
    exit 3
fi
${ENVS} "${SCRIPT}" ${ARGS} --plan ${FIRST_DAY} ${LAST_DAY}
plan_rc=\$?
[ \${plan_rc} -eq 0 ] || exit \${plan_rc}
if [ "${DRY_RUN}" = "1" ]; then
    echo "NRT_DRY_RUN"
    exit 0
fi
nohup env ${ENVS} "${SCRIPT}" ${ARGS} ${FIRST_DAY} ${LAST_DAY} \
    >>"\$(dirname "${SCRIPT}")/nrt_preprocess.log" 2>&1 &
echo "NRT_SUBMITTED \$!"
# --- end of remote script ---
REMOTE
)

out=$(ssh -o BatchMode=yes "${HOST}" "${remote}" 2>&1)
rc=$?
printf '%s\n' "${out}"

case "${out}" in
*NRT_NO_SCRIPT*)
    missing=$(printf '%s\n' "${out}" | sed -n 's/^NRT_NO_SCRIPT //p' | tail -1)
    echo "ERROR: ${missing} not found or not executable on ${HOST}" >&2
    echo "  -> install the producer driver there, or set NRT_HPC_SCRIPT" >&2
    exit 3
    ;;
esac
if [ ${rc} -ne 0 ] && [ ${rc} -ne 10 ]; then
    echo "ERROR: forcing request failed on ${HOST} (rc=${rc})" >&2
fi
exit ${rc}
