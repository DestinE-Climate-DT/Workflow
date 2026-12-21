#!/bin/bash

# Utils functions for clean.sh

#####################################################
# Compresses and archives SIM job log files.
# Globals: LOG_DIR, CHUNKSIZEUNIT, CHUNK_END_IN_DAYS
#####################################################
function compress_logs() {
    SIM_JOBNAME=${CLEAN_JOBNAME//CLEAN/SIM}
    timestamp=$(date +"%Y%m%d%H%M%S")
    # Matches <chunk>_SIM and split <chunk>_<split>_SIM jobs of this chunk only.
    tar --exclude='*.tar.gz' -I 'pigz -p ${SLURM_CPUS_PER_TASK:-1}' -cf "${LOG_DIR}/${SIM_JOBNAME}_${timestamp}.tar.gz" "${LOG_DIR}/${SIM_JOBNAME%SIM}"*SIM*
    for file in "${LOG_DIR}/${SIM_JOBNAME%SIM}"*SIM*; do
        if [ -f "$file" ] && [[ "$file" != *.tar.gz ]] && [[ "$file" != *COMPLETED* ]]; then
            rm "$file"
        fi
    done
}

#####################################################
# Compresses and archives rundir.
# Globals: CLEAN_JOBNAME, CHUNK_START_DATE, RUNDIR_PATH
#####################################################
function compress_rundir() {
    SIM_JOBNAME=${CLEAN_JOBNAME//CLEAN/SIM}
    # Find this chunk's SIM rundirs (split or not); a directory deleted meanwhile must not fail CLEAN.
    find_results=$(find "${RUNDIR_PATH}" -type d \( -name "h*${SIM_JOBNAME%SIM}*SIM*" -o -name "run_${CHUNK_START_DATE}*${SIM_JOBNAME%SIM}*SIM*" \) -prune -print) || true
    while IFS= read -r rundir; do
        if [ -n "${rundir}" ]; then
            timestamp=$(date +"%Y%m%d%H%M%S")
            tar --exclude='*.tar.gz' -I 'pigz -p ${SLURM_CPUS_PER_TASK:-1}' -cf "${rundir}_${timestamp}.tar.gz" "${rundir}" && rm -rf "${rundir}"
        fi
    done <<<"$find_results"
}
