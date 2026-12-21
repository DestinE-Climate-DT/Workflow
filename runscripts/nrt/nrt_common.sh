#!/usr/bin/env bash
# Shared helpers for the NRT scripts. Sourced, never executed.

# Absolute path of the autosubmit executable: cron runs with a minimal PATH,
# and the activation that puts `autosubmit` on PATH is interactive-only.
nrt_as_cmd_path() {
    local as_cmd=${1:-autosubmit} resolved
    if ! resolved=$(command -v "${as_cmd}"); then
        echo "ERROR: '${as_cmd}' not found in PATH" >&2
        return 1
    fi
    echo "${resolved}"
}

# Autosubmit's own python, taken from its shebang. It is the only interpreter
# that can read pkl/job_list_<EXPID>.pkl, and deriving it (rather than pinning
# a version) keeps Autosubmit and its interpreter upgraded together.
nrt_python_path() {
    local as_path=$1 shebang python
    shebang=$(sed -n '1s|^#!||p' "${as_path}")
    python=${shebang%% *}
    if [ "$(basename "${python:-none}")" = "env" ]; then
        python=$(command -v "$(echo "${shebang}" | awk '{print $2}')" || true)
    fi
    if [ -z "${python}" ] || [ ! -x "${python}" ]; then
        echo "ERROR: no usable interpreter in the shebang of ${as_path}" \
            "(set NRT_PYTHON)" >&2
        return 1
    fi
    if ! "${python}" -c 'import sys; sys.exit(sys.version_info < (3, 9))'; then
        echo "ERROR: ${python} is $("${python}" -V 2>&1), NRT needs >= 3.9" >&2
        return 1
    fi
    echo "${python}"
}

# Experiments basepath: NRT_EXP_BASEPATH, else [local] path from the first
# autosubmitrc that defines it (same chain as Autosubmit's BasicConfig.read).
nrt_basepath() {
    local rc basepath=${NRT_EXP_BASEPATH:-}
    if [ -n "${basepath}" ]; then
        echo "${basepath}"
        return 0
    fi
    for rc in "${AUTOSUBMIT_CONFIGURATION:-}" .autosubmitrc \
        "${HOME}/.autosubmitrc" /etc/autosubmitrc; do
        [ -n "${rc}" ] && [ -f "${rc}" ] || continue
        basepath=$(awk -F'=' '
            /^\[local\]/ { in_local = 1; next }
            /^\[/        { in_local = 0 }
            in_local && $1 ~ /^[ \t]*path[ \t]*$/ { gsub(/[ \t]/, "", $2); print $2; exit }
        ' "${rc}" 2>/dev/null || true)
        if [ -n "${basepath}" ]; then
            echo "${basepath}"
            return 0
        fi
    done
    echo "ERROR: experiments basepath not found in any autosubmitrc:" \
        "set NRT_EXP_BASEPATH" >&2
    return 1
}

# ERE matching the crontab entry of one experiment's tick.
nrt_cron_entry_re() {
    echo "/nrt_cron_advance\.sh ${1}( |\$)"
}

# Start `autosubmit run` unless one is alive. 9>&- keeps a tick's lock fd out
# of the run, which would otherwise hold the lock for as long as it lives.
nrt_start_run() {
    local as_cmd=$1 expid=$2 log_dir=$3
    if pgrep -f "${as_cmd} run ${expid}" >/dev/null; then
        echo "autosubmit run ${expid} already active"
        return 0
    fi
    echo "starting: nohup ${as_cmd} run ${expid}"
    nohup "${as_cmd}" run "${expid}" \
        >>"${log_dir}/autosubmit_run_${expid}.log" 2>&1 9>&- &
}
