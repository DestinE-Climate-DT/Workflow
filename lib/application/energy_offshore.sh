#!/bin/bash

# Application logic for ENERGY_OFFSHORE jobs in templates/application.sh
set -xuve

#####################
# run ENERGY_OFFSHORE
# GLOBALS:
#       APP
#       APP_AUX_IN_DATA_DIR
#       APP_OUTPATH
#       CHUNK
#       DATA_PORTFOLIO
#       DATELIST
#       ENERGY_OFFSHORE_COMPUTE_ICING
#       ENERGY_OFFSHORE_VERSION
#       EXPID
#       HPCROOTDIR
#       HPC_CONTAINER_DIR
#       HPC_PROJECT
#       HPC_SCRATCH
#       MEMBER
#       OPA_OUTPATH
#       PROJDEST
#       SCRIPTDIR
#       SPLIT
#       SPLIT_INI_DAY
#       SPLIT_INI_MONTH
#       SPLIT_INI_YEAR
#####################
function run_ENERGY_OFFSHORE() {
    cd "${SCRIPTDIR}/energy_offshore/" || exit
    REQUESTFILE=${HPCROOTDIR}/LOG_${EXPID}/request_${DATELIST}_${MEMBER}_${CHUNK}_DN
    OUT_PATH="${APP_OUTPATH}/"

    if [ ! -d "${OUT_PATH}" ]; then
        mkdir -p "${OUT_PATH}"
    fi

    # --app_outpath set as OPA path, although it would be meant as input path (worfklow issue #816)
    SRC_DIR=${HPCROOTDIR}/${PROJDEST}/energy_offshore/ #This step allows using dev versions of the application from the submodule

    # TODO: Safely remove variable ENERGY_OFFSHORE.COMPUTE_ICING and rely solely on DATA_PORTFOLIO
    # TODO: Move this logic to runscript level
    icing_flag="${ENERGY_OFFSHORE_COMPUTE_ICING:-false}"
    icing_flag="${icing_flag,,}"

    if [ "$icing_flag" = "true" ] || [ "$DATA_PORTFOLIO" = "full" ]; then
        ENERGY_OFFSHORE_COMPUTE_ICING=true
    else
        ENERGY_OFFSHORE_COMPUTE_ICING=false
    fi

    # If the submodule does not exist, set PYTHONPATH to SCRIPTDIR (does not need to be SCRIPTDIR though)
    if [ -d "$SRC_DIR" ]; then
        export PYTHONPATH="${SRC_DIR}"
    else
        export PYTHONPATH="${SCRIPTDIR}"
    fi

    # app devs to have a look at --app_outpath "${OPA_OUTPATH}/". They share opa and app path.
    singularity exec \
        --cleanenv \
        --no-home \
        --bind "${SCRIPTDIR}/energy_offshore/" \
        --bind "${HPC_SCRATCH}" \
        --bind "${HPC_PROJECT}" \
        --bind "${PYTHONPATH}" \
        --bind "${OUT_PATH}" \
        --bind "${OPA_OUTPATH}/" \
        --bind "${APP_OUTPATH}/" \
        --bind "${APP_AUX_IN_DATA_DIR}" \
        --env PYTHONPATH=$PYTHONPATH \
        --env APP_OUTPATH="${APP_OUTPATH}/" \
        --env "PYTHONNOUSERSITE=1" \
        $HPC_CONTAINER_DIR/energy_offshore/energy_offshore_${ENERGY_OFFSHORE_VERSION}.sif \
        bash -c \
        "
    python3 "${SCRIPTDIR}"/energy_offshore/run_energy_offshore.py \
        --hpcrootdir ${HPCROOTDIR} \
        --opa_outpath "${OPA_OUTPATH}" \
        --app_outpath "${APP_OUTPATH}/" \
        --app $APP \
        --expid $EXPID \
        --datelist $DATELIST \
        --requestfile $REQUESTFILE \
        --start_year ${SPLIT_INI_YEAR} \
        --start_month ${SPLIT_INI_MONTH} \
        --start_day ${SPLIT_INI_DAY} \
        --end_year ${SPLIT_INI_YEAR} \
        --end_month ${SPLIT_INI_MONTH} \
        --end_day ${SPLIT_INI_DAY} \
        --chunk ${SPLIT} \
        --compute_icing ${ENERGY_OFFSHORE_COMPUTE_ICING}
"
}
