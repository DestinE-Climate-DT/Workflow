#!/bin/bash

# Application logic for WILDFIRES_FWI jobs in templates/application.sh
set -xuve

#####################
# run WILDFIRES_FWI
# GLOBALS:
#       APP_AUX_IN_DATA_DIR
#       APP_OUTPATH
#       DATELIST
#       EXPID
#       HPCROOTDIR
#       HPC_CONTAINER_DIR
#       HPC_PROJECT
#       HPC_SCRATCH
#       INI_DAY
#       INI_MONTH
#       INI_YEAR
#       OPA_OUTPATH
#       PROJDEST
#       SCRIPTDIR
#       SPLIT_INI_DAY
#       SPLIT_INI_MONTH
#       SPLIT_INI_YEAR
#       WILDFIRES_FWI_RUN_FREQUENCY
#       WILDFIRES_FWI_VERSION
#####################
function run_WILDFIRES_FWI() {
    # Define experiment tmp scratch folder
    HPCTMPDIR="${HPC_SCRATCH}"/tmp/"${EXPID}"

    if [ ! -d "${APP_OUTPATH}" ]; then
        mkdir -p "${APP_OUTPATH}"
    fi

    cd "${SCRIPTDIR}/wildfires_fwi/" || exit
    SRC_DIR=${HPCROOTDIR}/${PROJDEST}/wildfires_fwi/

    # If the submodule does not exist, set PYTHONPATH to SCRIPTDIR (does not need to be SCRIPTDIR though)
    if [ -d "$SRC_DIR" ]; then
        export PYTHONPATH="${SRC_DIR}"
    else
        export PYTHONPATH="${SCRIPTDIR}"
    fi

    container="${HPC_CONTAINER_DIR}/wildfires_fwi/wildfires_fwi_${WILDFIRES_FWI_VERSION}.sif"

    if [ "$WILDFIRES_FWI_RUN_FREQUENCY" = "day" ] && [ -n "$SPLIT_INI_YEAR" ]; then
        # Local noon of day D needs UTC hours of D+1, so split D computes D-1.
        local fwi_date
        fwi_date=$(date -u -d "${SPLIT_INI_YEAR}${SPLIT_INI_MONTH}${SPLIT_INI_DAY} -1 day" +%Y%m%d)
        if [ "${fwi_date}" -lt "${DATELIST:0:8}" ]; then
            fwi_date="${DATELIST:0:8}"
        fi
        FWI_YEAR="${fwi_date:0:4}"
        FWI_MONTH="${fwi_date:4:2}"
        FWI_DAY="${fwi_date:6:2}"
    else
        FWI_YEAR="$INI_YEAR"
        FWI_MONTH="$INI_MONTH"
        FWI_DAY="${INI_DAY}"
    fi

    runscript_args=(
        --year "${FWI_YEAR}"
        --month "${FWI_MONTH}"
        --day "${FWI_DAY}"
        --input-dir "${OPA_OUTPATH}"
        --output-dir "${APP_OUTPATH}"
        --no-annual-components
    )

    if [ "$WILDFIRES_FWI_RUN_FREQUENCY" = "month" ]; then
        runscript_args+=(--monthly-chunk)
    fi

    singularity exec \
        --bind "${SCRIPTDIR}/wildfires_fwi/" \
        --bind "${HPC_SCRATCH}" \
        --bind "${HPC_PROJECT}" \
        --bind "${PYTHONPATH}" \
        --bind "${OPA_OUTPATH}/" \
        --bind "${APP_AUX_IN_DATA_DIR}" \
        "${container}" \
        python3 "${SCRIPTDIR}/wildfires_fwi/run_wildfires_fwi.py" \
        "${runscript_args[@]}"
}
