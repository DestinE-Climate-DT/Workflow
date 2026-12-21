#!/bin/bash

# Application logic for HYDROMET jobs in templates/application.sh
set -xuve

#####################
# run HYDROMET
# GLOBALS:
#       APP_AUX_IN_DATA_DIR
#       APP_OUTPATH
#       END_DAY
#       END_MONTH
#       END_YEAR
#       HPC_CONTAINER_DIR
#       HPC_PROJECT
#       HYDROLAND_PRE
#       HYDROMET_IN_DATA_VERSION
#       HYDROMET_RUN_FREQUENCY
#       HYDROMET_VERSION
#       INI_DAY
#       INI_MONTH
#       INI_YEAR
#       OPA_OUTPATH
#       REQUEST_MODEL
#       SCRIPTDIR
#       SPLIT_END_DAY
#       SPLIT_END_MONTH
#       SPLIT_END_YEAR
#       SPLIT_INI_DAY
#       SPLIT_INI_MONTH
#       SPLIT_INI_YEAR
#####################
function run_HYDROMET() {
    mkdir -p $APP_OUTPATH/kostra_out/
    mkdir -p $APP_OUTPATH/WetCat_out_AL/processed_output
    mkdir -p $APP_OUTPATH/WetCat_out_BI/processed_output
    mkdir -p $APP_OUTPATH/WetCat_out_EA/processed_output
    mkdir -p $APP_OUTPATH/WetCat_out_FR/processed_output
    mkdir -p $APP_OUTPATH/WetCat_out_IB/processed_output
    mkdir -p $APP_OUTPATH/WetCat_out_ME/processed_output
    mkdir -p $APP_OUTPATH/WetCat_out_MD/processed_output
    mkdir -p $APP_OUTPATH/WetCat_out_SC/processed_output
    mkdir -p $APP_OUTPATH/data
    cp -r ${APP_AUX_IN_DATA_DIR}/hydromet_v${HYDROMET_IN_DATA_VERSION}/${REQUEST_MODEL,,}/* $APP_OUTPATH/data/
    cp ${SCRIPTDIR}/hydromet/*.txt $APP_OUTPATH/
    cd $APP_OUTPATH
    if [ "$HYDROMET_RUN_FREQUENCY" = "day" ] && [ -n "$SPLIT_INI_YEAR" ]; then
        H_INI_YEAR="$SPLIT_INI_YEAR"
        H_INI_MONTH="$SPLIT_INI_MONTH"
        H_INI_DAY="$SPLIT_INI_DAY"
        H_END_YEAR="$SPLIT_END_YEAR"
        H_END_MONTH="$SPLIT_END_MONTH"
        H_END_DAY="$SPLIT_END_DAY"
    else
        H_INI_YEAR="$INI_YEAR"
        H_INI_MONTH="$INI_MONTH"
        H_INI_DAY="$INI_DAY"
        H_END_YEAR="$END_YEAR"
        H_END_MONTH="$END_MONTH"
        H_END_DAY="$END_DAY"
    fi
    singularity exec \
        --cleanenv \
        --no-home \
        --bind "${SCRIPTDIR}/hydromet/" \
        --bind $HPC_PROJECT \
        --bind $APP_OUTPATH \
        --bind "${APP_AUX_IN_DATA_DIR}" \
        --env APP_OUTPATH=${APP_OUTPATH} \
        --env "PYTHONNOUSERSITE=1" \
        --env H_INI_YEAR=${H_INI_YEAR} \
        --env H_INI_MONTH=${H_INI_MONTH} \
        --env H_INI_DAY=${H_INI_DAY} \
        --env H_END_YEAR=${H_END_YEAR} \
        --env H_END_MONTH=${H_END_MONTH} \
        --env H_END_DAY=${H_END_DAY} \
        --env PRECIP=${HYDROLAND_PRE} \
        --env OPA_OUTPATH=${OPA_OUTPATH} \
        $HPC_CONTAINER_DIR/hydromet/hydromet_${HYDROMET_VERSION}.sif \
        bash -c \
        "
    create_config create
    sed "s,__OUTPATH__,$APP_OUTPATH/," -i template_config_hydromet.yml
    sed "s,__OPAPATH__,$OPA_OUTPATH/," -i template_config_hydromet.yml
    cp template_config_hydromet.yml template_config_hydromet_AL.yml
    cp template_config_hydromet.yml template_config_hydromet_BI.yml
    cp template_config_hydromet.yml template_config_hydromet_EA.yml
    cp template_config_hydromet.yml template_config_hydromet_FR.yml
    cp template_config_hydromet.yml template_config_hydromet_IB.yml
    cp template_config_hydromet.yml template_config_hydromet_ME.yml
    cp template_config_hydromet.yml template_config_hydromet_MD.yml
    cp template_config_hydromet.yml template_config_hydromet_SC.yml
    python3 "${SCRIPTDIR}"/hydromet/run_hydromet.py "template_config_hydromet_AL.yml" ${H_INI_YEAR} ${H_INI_MONTH} ${H_INI_DAY} ${H_END_YEAR} ${H_END_MONTH} ${H_END_DAY} &
    python3 "${SCRIPTDIR}"/hydromet/run_hydromet.py "template_config_hydromet_BI.yml" ${H_INI_YEAR} ${H_INI_MONTH} ${H_INI_DAY} ${H_END_YEAR} ${H_END_MONTH} ${H_END_DAY} &
    python3 "${SCRIPTDIR}"/hydromet/run_hydromet.py "template_config_hydromet_EA.yml" ${H_INI_YEAR} ${H_INI_MONTH} ${H_INI_DAY} ${H_END_YEAR} ${H_END_MONTH} ${H_END_DAY} &
    python3 "${SCRIPTDIR}"/hydromet/run_hydromet.py "template_config_hydromet_FR.yml" ${H_INI_YEAR} ${H_INI_MONTH} ${H_INI_DAY} ${H_END_YEAR} ${H_END_MONTH} ${H_END_DAY} &
    python3 "${SCRIPTDIR}"/hydromet/run_hydromet.py "template_config_hydromet_IB.yml" ${H_INI_YEAR} ${H_INI_MONTH} ${H_INI_DAY} ${H_END_YEAR} ${H_END_MONTH} ${H_END_DAY} &
    python3 "${SCRIPTDIR}"/hydromet/run_hydromet.py "template_config_hydromet_ME.yml" ${H_INI_YEAR} ${H_INI_MONTH} ${H_INI_DAY} ${H_END_YEAR} ${H_END_MONTH} ${H_END_DAY} &
    python3 "${SCRIPTDIR}"/hydromet/run_hydromet.py "template_config_hydromet_MD.yml" ${H_INI_YEAR} ${H_INI_MONTH} ${H_INI_DAY} ${H_END_YEAR} ${H_END_MONTH} ${H_END_DAY} &
    python3 "${SCRIPTDIR}"/hydromet/run_hydromet.py "template_config_hydromet_SC.yml" ${H_INI_YEAR} ${H_INI_MONTH} ${H_INI_DAY} ${H_END_YEAR} ${H_END_MONTH} ${H_END_DAY} &
    wait
    if { [[ "$H_INI_YEAR" == "2014" && "$H_INI_MONTH" == "12" ]] \
    || [[ "$H_INI_YEAR" == "2049" && "$H_INI_MONTH" == "12" ]]; }; then
    clean_output --path $APP_OUTPATH/
    fi
    "

}
