#!/bin/bash

# Utils functions for backup.sh

#####################################################
# Determines whether to back up a restart directory.
# Globals:
#   CHUNK
#   KEEP_EVERY
#   CHUNK_END_DATE, BACKUP_MONTHS, KEEP_YEARS (is_calendar_restart)
#####################################################
function determine_should_backup() {
    if ((CHUNK == 1)); then
        echo "true"
    elif [ -n "${BACKUP_MONTHS:-}" ] && is_calendar_restart "${CHUNK_END_DATE:0:8}" "${BACKUP_MONTHS}" "${KEEP_YEARS}"; then
        echo "true"
    elif [ -z "${KEEP_EVERY}" ]; then
        echo "false"
    elif ((CHUNK % KEEP_EVERY == 0)); then
        echo "true"
    else
        echo "false"
    fi
}

#####################################################
# Prints the rundir of a chunk's SIM (RAPS h*, ICON run_*): the last split (NRT), latest job id.
# Arguments:
#   1 - rundir_path: directory holding the SIM rundirs
#   2 - prefix:      SIM job name without "_SIM" (<expid>_<sdate>_<member>_<chunk>)
#####################################################
function find_sim_rundir() {
    local rundir_path=$1
    local prefix=$2
    find "${rundir_path}" -type d \( -name "h*${prefix}_SIM-*" -o -name "h*${prefix}_*_SIM-*" -o -name "run_*_${prefix}_SIM-*" \) 2>/dev/null |
        awk -v p="${prefix}_" '{
            name = $0; sub(/.*\//, "", name)
            rest = substr(name, index(name, p) + length(p))
            split_n = (rest ~ /^[0-9]+_SIM-/) ? rest + 0 : 0
            print split_n, substr(rest, index(rest, "SIM-") + 4) + 0, $0
        }' | sort -k1,1n -k2,2n | tail -1 | cut -d' ' -f3-
}
