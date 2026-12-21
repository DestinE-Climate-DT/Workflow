#!/bin/bash

# Application logic for OBSALL jobs in templates/application.sh
set -xuve

#####################
# run OBSALL
# GLOBALS:
#       APP_AUX_IN_DATA_DIR
#       APP_OUTPATH
#       CHUNK_SECOND_TO_LAST_DATE
#       CHUNK_START_DATE
#       DATA_PORTFOLIO
#       EXPID
#       HPCROOTDIR
#       HPC_CONTAINER_DIR
#       OBSALL_IN_DATA_VERSION
#       OBSALL_VERSION
#       OPA_OUTPATH
#       PROJDEST
#       SCRIPTDIR
#       SPLIT_SECOND_TO_LAST_DATE
#       SPLIT_START_DATE
#####################
function run_OBSALL() {

    cd "${SCRIPTDIR}/obsall/" || exit
    SRC_DIR=${HPCROOTDIR}/${PROJDEST}/obsall/

    # Check if output directory exists and create it otherwise
    mkdir -p "${APP_OUTPATH}"

    # If the submodule does not exist, set PYTHONPATH to SCRIPTDIR (does not need to be SCRIPTDIR though)
    if [ -d "$SRC_DIR" ]; then
        export PYTHONPATH="${SRC_DIR}"
    else
        export PYTHONPATH="${SCRIPTDIR}"
    fi

    # Path to OBSALL singularity image.
    container=$HPC_CONTAINER_DIR/obsall/obsall_${OBSALL_VERSION}.sif

    # Path to climatological input files and other auxiliary files.
    obsallDataPath="${APP_AUX_IN_DATA_DIR}/obsall_v${OBSALL_IN_DATA_VERSION}"

    # A unique identifier used in storing the monitoring plots and simulated values in ODB.
    experiment=$EXPID

    # Start and end dates of the time range for running OBSALL.
    sdate=${SPLIT_START_DATE}
    edate=${SPLIT_SECOND_TO_LAST_DATE}

    # Activate production of monitoring plots when chunk ends on Dec 31.
    if [ $(echo $SPLIT_SECOND_TO_LAST_DATE | cut -c 5-8) == '1231' ]; then
        plots="--graphCompute True"
    else
        plots=""
    fi

    # It is possible to rerun experiment by setting --restart True. Not used here, though.
    restart=""

    # Set datatype(s) based on portfolio
    if [ "$DATA_PORTFOLIO" == "full" ]; then
        datatype=("SYNOP" "TEMP")
    elif [ "$DATA_PORTFOLIO" == "reduced" ]; then
        datatype=("SYNOP")
    else
        echo "Warning: Unknown portfolio '$DATA_PORTFOLIO'. Defaulting to datatype SYNOP and TEMP." >&2
        datatype=("SYNOP" "TEMP")
    fi

    # Declare associative arrays to hold arguments used by OBSALL.
    declare -A obsPathMap
    declare -A timestepMap
    declare -A gridMap
    declare -A metvarMap

    # Define mappings one time only:
    # Station lists for SYNOP and TEMP and configuration files for AMSU-A.
    obsPathMap["SYNOP"]="$obsallDataPath/SYNOP/input/STATDATASYNOP/HadISD/station_lists"
    obsPathMap["TEMP"]="$obsallDataPath/TEMP/input/STATDATATEMP/RHARM/station_lists"
    obsPathMap["AMSUA"]="$obsallDataPath/AMSUA/input/radsim_conf_files"

    # Timesteps to be used in processing. Hourly data for SYNOP and AMSU-A, and 12-hourly for TEMP.
    timestepMap["SYNOP"]="0100"
    timestepMap["TEMP"]="1200"
    timestepMap["AMSUA"]="0100"

    # Grid descriptions. Must correspond to the files provided by OPA.
    gridMap["SYNOP"]="0.05/0.05"
    gridMap["TEMP"]="0.05/0.05"
    gridMap["AMSUA"]="2.0/2.0"

    # Variables to be used by each part of OBSALL.
    metvarMap["SYNOP"]="2t 2d 10u 10v sp"
    metvarMap["TEMP"]="2t t"
    metvarMap["AMSUA"]="2t 2d skt sp 10u 10v t q clwc avg_siconc"

    # Online mode for running OBSALL as a part of the workflow. (Offline for other purposes.)
    mode="online"

    # Use data chunks split into daily files if chunk size is more than one day.
    # Implemented in OBSALL v0.4.0 and later versions.
    if [[ ${CHUNK_START_DATE} != ${CHUNK_SECOND_TO_LAST_DATE} && ${OBSALL_VERSION} != "0.2" ]]; then
        dailyFiles="--dailyFiles True"
    else
        dailyFiles=""
    fi

    # Loop for processing the OBSALL data types defined above.
    for dtype in "${datatype[@]}"; do
        singularity exec --cleanenv --no-home \
            --bind $SCRIPTDIR/obsall \
            --bind $OPA_OUTPATH \
            --bind $APP_OUTPATH \
            --bind $obsallDataPath \
            --env SCRIPTDIR="$SCRIPTDIR" \
            --env obsallDataIn="$obsallDataPath" \
            --env obsallDataOut="$APP_OUTPATH" \
            --env experiment="$experiment" \
            --env sdate="$sdate" \
            --env edate="$edate" \
            --env dailyfiles="$dailyFiles" \
            --env plots="$plots" \
            --env restart="$restart" \
            --env mode="$mode" \
            --env PYTHONPATH="/OBSALL:$PYTHONPATH" \
            $container bash -c "
                python3 run_obsall.py \
                --expName \$experiment \
                --sDate ${sdate}00 \
                --eDate ${edate}23 \
                $dailyFiles \
                --cleanScratch True \
                --grid '${gridMap[$dtype]}' \
                --metVariable ${metvarMap[$dtype]} \
                --obsPath '${obsPathMap[$dtype]}' \
                \$plots \$restart \
                --dataType $dtype \
                --timeStep '${timestepMap[$dtype]}' \
                --mode \$mode \
                --GsvDataDump $OPA_OUTPATH \
                --dataPathOut $APP_OUTPATH \
                --dataPathIn $obsallDataPath
            "
    done
}
