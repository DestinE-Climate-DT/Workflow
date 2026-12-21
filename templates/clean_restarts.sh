#!/bin/bash

# This script is used to delete restart files for a specific job chunk in a workflow.

# HEADER

HPC_PROJECT=${1:-%CONFIGURATION.HPC_PROJECT_DIR%}
HPCROOTDIR=${2:-%HPCROOTDIR%}
EXPID=${3:-%DEFAULT.EXPID%}
CURRENT_ARCH=${4:-%CURRENT_ARCH%}
CHUNK=${5:-%CHUNK%}
KEEP_EVERY=${6:-%CONFIGURATION.RESTARTS.KEEP_EVERY%}
KEEP_LAST=${7:-%CONFIGURATION.RESTARTS.KEEP_LAST%}
START_DATE=${8:-%SDATE%}
MEMBER=${9:-%MEMBER%}
LIBDIR=${10:-%CONFIGURATION.LIBDIR%}
EXPVER=${11:-%REQUEST.EXPVER%}
MODEL_NAME=${12:-%MODEL.NAME%}
CHUNKSIZE=${13:-%EXPERIMENT.CHUNKSIZE%}
CHUNKSIZEUNIT=${14:-%EXPERIMENT.CHUNKSIZEUNIT%}
KEEP_BOUNDARY=${15:-%CONFIGURATION.RESTARTS.KEEP_BOUNDARY%}
KEEP_MONTHS=${16:-%CONFIGURATION.RESTARTS.KEEP_MONTHS%}
KEEP_YEARS=${17:-%CONFIGURATION.RESTARTS.KEEP_YEARS%}

# END_HEADER

set -xuve

. "${LIBDIR}"/common/utils/clean_restarts_utils.sh

HPC=$(echo ${CURRENT_ARCH} | cut -d- -f1)
RESTART_DIR=${HPCROOTDIR}/restarts/${START_DATE}/${MEMBER}
CHUNK_DIR=${RESTART_DIR}/$((CHUNK + 1))

# lib/common/utils/clean_restarts_utils.sh (resolve_keep_months) (auto generated comment)
KEEP_MONTHS=$(resolve_keep_months "${KEEP_BOUNDARY}" "${KEEP_MONTHS}" "${KEEP_YEARS}") || exit 1
echo "Keeping the first-day restarts of months '${KEEP_MONTHS}' in years divisible by ${KEEP_YEARS}."

if [[ "${MODEL_NAME,,}" == "ifs-fesom" ]]; then
    # lib/common/utils/clean_restarts_utils.sh (delete_dated_restarts) (auto generated comment)
    delete_dated_restarts "${RESTART_DIR}" "${KEEP_EVERY}" "${KEEP_LAST}" "${START_DATE}" "${CHUNKSIZE}" "${CHUNKSIZEUNIT}" "${KEEP_MONTHS}" "${KEEP_YEARS}"
else
    # Dir n holds the restart that starts chunk n (IFS-NEMO, offset 1); ICON's holds the one chunk n writes (offset 0)
    DIR_OFFSET=1
    [[ "${MODEL_NAME,,}" == "icon" ]] && DIR_OFFSET=0
    # lib/common/utils/clean_restarts_utils.sh (delete_restarts) (auto generated comment)
    delete_restarts "${RESTART_DIR}" "${KEEP_EVERY}" "${KEEP_LAST}" "${KEEP_MONTHS}" "${KEEP_YEARS}" "${START_DATE}" "${CHUNKSIZE}" "${CHUNKSIZEUNIT}" "${DIR_OFFSET}"
fi
