#!/bin/bash
#
# This step backs up the restarts and rundir of the current running simulation
set -xuve

# HEADER

HPCROOTDIR=${1:-%HPCROOTDIR%}
EXPID=${2:-%DEFAULT.EXPID%}
HPC_PROJECT=${3:-%CONFIGURATION.HPC_PROJECT_DIR%}
CHUNK=${4:-%CHUNK%}
PROJDEST=${5:-%PROJECT.PROJECT_DESTINATION%}
CURRENT_ARCH=${6:-%CURRENT_ARCH%}
BACKUP_PROCESSORS=${7:-%JOBS.BACKUP.PROCESSORS%}
LIBDIR=${8:-%CONFIGURATION.LIBDIR%}
START_DATE=${9:-%SDATE%}
MEMBER=${10:-%MEMBER%}
KEEP_EVERY=${11:-%CONFIGURATION.RESTARTS.KEEP_EVERY%}
RESTARTS_BACKUP_PATH=${12:-%CONFIGURATION.RESTARTS_BACKUP_PATH%}
RUNDIR_BACKUP_PATH=${13:-%CONFIGURATION.RUNDIR_BACKUP_PATH%}
RUNDIR_PATH=${14:-%CONFIGURATION.RUNDIR_PATH%}
MODEL_NAME=${15:-%MODEL.NAME%}
RESTART_FILES_TO_CHECK=${16:-%CONFIGURATION.RESTARTS.FILES_TO_CHECK%}
RESTART_DIRS_TO_CHECK=${17:-%CONFIGURATION.RESTARTS.DIRS_TO_CHECK%}
CHUNK_END_DATE=${18:-%CHUNK_END_DATE%}
KEEP_BOUNDARY=${19:-%CONFIGURATION.RESTARTS.KEEP_BOUNDARY%}
BACKUP_BOUNDARY=${20:-%CONFIGURATION.RESTARTS.BACKUP_BOUNDARY%}
KEEP_MONTHS=${21:-%CONFIGURATION.RESTARTS.KEEP_MONTHS%}
KEEP_YEARS=${22:-%CONFIGURATION.RESTARTS.KEEP_YEARS%}

# END_HEADER

. "${LIBDIR}/common/util.sh"
. "${LIBDIR}/common/utils/backup_utils.sh"
. "${LIBDIR}/common/utils/clean_restarts_utils.sh"
HPC=$(echo "${CURRENT_ARCH}" | cut -d- -f1)
. "${LIBDIR}"/"${HPC}"/config.sh

# lib/LUMI/config.sh (load_backup_env) (auto generated comment)
# lib/MARENOSTRUM5/config.sh (load_backup_env) (auto generated comment)
load_backup_env
# lib/common/utils/clean_restarts_utils.sh (resolve_keep_months) (auto generated comment)
KEEP_YEARS=${KEEP_YEARS:-1}
# lib/common/utils/clean_restarts_utils.sh (resolve_keep_months) (auto generated comment)
BACKUP_MONTHS=$(resolve_keep_months "${BACKUP_BOUNDARY:-${KEEP_BOUNDARY}}" "${KEEP_MONTHS}" "${KEEP_YEARS}") || exit 1
# lib/common/utils/backup_utils.sh (determine_should_backup) (auto generated comment)
should_backup_restarts=$(determine_should_backup)

if [[ "${should_backup_restarts}" == "true" ]]; then

    PRE_RESTART_DIR=${HPCROOTDIR}/restarts/${START_DATE}/${MEMBER}
    # Back up the restart that seeds the *next* chunk, i.e. the chunk-boundary
    # restart produced once per chunk: IFS-FESOM writes it to the dated dir of the
    # chunk end (also for NRT day splits), ICON to ${CHUNK}, the other models to ${CHUNK+1}.
    # BACKUP runs only at chunk boundaries (gated by determine_should_backup).
    if [[ "${MODEL_NAME,,}" == "ifs-fesom" ]]; then
        # lib/common/util.sh (get_raps_restart_name) (auto generated comment)
        restart_subdir=$(get_raps_restart_name "${CHUNK_END_DATE}")
    elif [[ "${MODEL_NAME,,}" == "icon" ]]; then
        restart_subdir=${CHUNK}
    else
        restart_subdir=$((CHUNK + 1))
    fi
    RESTART_DIR=${PRE_RESTART_DIR}/${restart_subdir}
    BACKUP_RESTARTS_PATH=${RESTARTS_BACKUP_PATH}/${EXPID}/${START_DATE}/${MEMBER}/${restart_subdir}
    mkdir -p "${BACKUP_RESTARTS_PATH}"

    # Copy the restart files to the backup directory.
    # --delete makes the destination an exact mirror of the source (after the
    # exclude filter), so retries after a partial/previous backup are idempotent
    # and stale entries cannot inflate the verification count below.
    parallel -j ${BACKUP_PROCESSORS} --eta rsync -a --delete --exclude '*-backup' {} "${BACKUP_RESTARTS_PATH}" ::: "${RESTART_DIR}"/

    # Check that the backup of the restarts was successful
    number_of_files_original_restarts=$(ls -1 "${RESTART_DIR}" | grep -v "backup" | wc -l)
    number_of_files_backup_restarts=$(ls -1 "${BACKUP_RESTARTS_PATH}" | wc -l)

    if [ "${number_of_files_original_restarts}" -eq "${number_of_files_backup_restarts}" ]; then
        echo "The number of files in both directories match"
    else
        echo "Backup of the restarts failed"
        exit 1
    fi

    # Check for critical restart files based on model type
    for file in $RESTART_FILES_TO_CHECK; do
        if [ -f ${BACKUP_RESTARTS_PATH}/$file ]; then
            echo "Found $file"
        else
            echo "Missing $file"
            exit 1
        fi
    done

    for dir in $RESTART_DIRS_TO_CHECK; do
        if [ -d ${BACKUP_RESTARTS_PATH}/$dir ]; then
            echo "Found $dir"
        else
            echo "Missing $dir"
            exit 1
        fi
    done
fi

# always back up the RUNDIR of the chunk's SIM (NRT: its last split)
# lib/common/utils/backup_utils.sh (find_sim_rundir) (auto generated comment)
rundir=$(find_sim_rundir "${RUNDIR_PATH}" "${EXPID}_${START_DATE}_${MEMBER}_${CHUNK}")

if [ -z "${rundir}" ]; then
    echo "ERROR: no SIM rundir of chunk ${CHUNK} under ${RUNDIR_PATH}"
    exit 1
fi
echo "INFO: rundir = ${rundir}"

mkdir -p "${RUNDIR_BACKUP_PATH}"

# Copy the chunk-specific rundir into the backup directory.
rsync -a --delete "${rundir}" "${RUNDIR_BACKUP_PATH}"

# Verify the backup landed where expected.
rundir_basename=$(basename "${rundir}")
if [ ! -d "${RUNDIR_BACKUP_PATH}/${rundir_basename}" ]; then
    echo "Backup of the rundir failed: missing ${RUNDIR_BACKUP_PATH}/${rundir_basename}"
    exit 1
fi
echo "Backup of the rundir successful"
