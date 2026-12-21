#!/bin/bash

# Application logic for WILDFIRES_WISE jobs in templates/application.sh
set -xuve

#####################
# run WILDFIRES_WISE
# GLOBALS:
#       APP_AUX_IN_DATA_DIR
#       APP_OUTPATH
#       HPC_CONTAINER_DIR
#       HPC_PROJECT
#       HPC_SCRATCH
#       OPA_OUTPATH
#       SCRIPTDIR
#       SPLIT_INI_DAY
#       SPLIT_INI_MONTH
#       SPLIT_INI_YEAR
#       WILDFIRES_WISE_IN_DATA_VERSION
#       WILDFIRES_WISE_VERSION
#####################
function run_WILDFIRES_WISE() {
    cd "${SCRIPTDIR}/wildfires_wise/" || exit
    IN_PATH="${APP_AUX_IN_DATA_DIR}/wildfires_wise_v${WILDFIRES_WISE_IN_DATA_VERSION}"
    OUT_PATH="${APP_OUTPATH}/"

    if [ ! -d "${OUT_PATH}" ]; then
        mkdir -p "${OUT_PATH}"
    fi

    singularity exec \
        --bind "${HPC_SCRATCH}" \
        --bind "${HPC_PROJECT}" \
        --bind "${SCRIPTDIR}" \
        --bind "${HPC_PROJECT}" \
        --bind "${IN_PATH}":/testjobs \
        --bind "${OUT_PATH}":/wise_output \
        --bind "${OPA_OUTPATH}":/input_data \
        --bind "${APP_AUX_IN_DATA_DIR}" \
        $HPC_CONTAINER_DIR/wildfires_wise/wildfires_wise_${WILDFIRES_WISE_VERSION}.sif \
        bash -c \
        "
        python3 "${SCRIPTDIR}"/wildfires_wise/run_wildfires_wise.py --in_path "/input_data/" --out_path "${OUT_PATH}" \
        --year_start "${SPLIT_INI_YEAR}" --month_start "${SPLIT_INI_MONTH}" --day_start "${SPLIT_INI_DAY}" \
        --year_end "${SPLIT_INI_YEAR}" --month_end "${SPLIT_INI_MONTH}" --day_end "${SPLIT_INI_DAY}"
        "
}
