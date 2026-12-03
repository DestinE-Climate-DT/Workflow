#!/bin/bash

set -xuve

# HEADER

HPCROOTDIR=${1:-%HPCROOTDIR%}
EXPID=${2:-%DEFAULT.EXPID%}
# AQUA_LRA_OUTPUT_PATH added to sync the LRA results to a common place
LOCAL_LRA_OUTPUT_PATH=${3:-%AQUA.LOCAL_LRA_OUTPUT_PATH%}
CENTRAL_LRA_PATH=${4:-%AQUA.CENTRAL_LRA_OUTPUT_PATH%}
SYNC_LRA_HPCHOST=${5:-%HPCHOST%}
CATALOG=${6:-%HPCCATALOG_NAME%}
MODEL=${7:-%REQUEST.MODEL_NAME_UPPER%}
EXPERIMENT_NAME=${8:-%AQUA.EXPERIMENT_NAME%}
RESOLUTION=${9:-%MODEL.RESOLUTION%}
HPCARCH=${10:-%DEFAULT.HPCARCH%}
HPCUSER=${11:-%HPCUSER%}

# END_HEADER

# Rsync the LRA results from the HPC to a central place:
# lumi-login:/appl/local/climatedt/data/AQUA/LRA
MODEL_AND_RES="${MODEL}-${RESOLUTION}"
success=false

# IFS in this case stands for Internal Field Separator
# If multiple hosts are input, we need to try them one-by-one
IFS=',' read -ra HOST_LIST <<<"${SYNC_LRA_HPCHOST// /}"
for current_host in "${HOST_LIST[@]}"; do
    echo "Trying host $current_host..."
    if [ "${HPCARCH,,}" == "marenostrum5" ]; then
        current_host="${HPCUSER}@${current_host}:"
    elif [ "${HPCARCH,,}" == "lumi" ]; then
        current_host=""
    fi

    if rsync -av --mkpath --progress ${current_host}${LOCAL_LRA_OUTPUT_PATH}/${CATALOG}/${MODEL_AND_RES}/${EXPERIMENT_NAME}/ ${CENTRAL_LRA_PATH}/${CATALOG}/${MODEL_AND_RES}/${EXPERIMENT_NAME}/; then
        echo "Success on $current_host"
        success=true
        break
    fi
done

# check for rsync success
if [ "$success" = false ]; then
    echo "ERROR: All rsync attempts failed."
    exit 1
fi
