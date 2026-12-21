#!/bin/bash

# Application logic for ENERGY_INDICATORS jobs in templates/application.sh
set -xuve

#####################
# run ENERGY_INDICATORS
# GLOBALS:
#       APP_AUX_IN_DATA_DIR
#       APP_OUTPATH
#       CHUNK_SECOND_TO_LAST_DATE
#       END_DAY
#       ENERGY_INDICATORS_IN_DATA_VERSION
#       ENERGY_INDICATORS_MASK_FILE
#       ENERGY_INDICATORS_RUN_FREQUENCY
#       ENERGY_INDICATORS_VERSION
#       HPCROOTDIR
#       HPC_CONTAINER_DIR
#       HPC_PROJECT
#       HPC_SCRATCH
#       INI_MONTH
#       INI_YEAR
#       OPA_MP_PROC
#       OPA_OUTPATH
#       OPA_OUTPATHTDIG1
#       OPA_OUTPATHTDIG2
#       PROJDEST
#       SCRIPTDIR
#       SPLIT_INI_DAY
#       SPLIT_INI_MONTH
#       SPLIT_INI_YEAR
#       SPLIT_SECOND_TO_LAST_DATE
#####################
function run_ENERGY_INDICATORS() {
    cd "${SCRIPTDIR}/energy_indicators/" || exit
    SRC_DIR=${HPCROOTDIR}/${PROJDEST}/energy_indicators/

    # Check if output directory exists and create it otherwise
    mkdir -p "${APP_OUTPATH}"

    # If the submodule does not exist, set PYTHONPATH to SCRIPTDIR (does not need to be SCRIPTDIR though)
    if [ -d "$SRC_DIR" ]; then
        export PYTHONPATH="${SRC_DIR}"
    else
        export PYTHONPATH="${SCRIPTDIR}"
    fi

    export MASK_FILE="${APP_AUX_IN_DATA_DIR}/energy_indicators_v${ENERGY_INDICATORS_IN_DATA_VERSION}/${ENERGY_INDICATORS_MASK_FILE}"

    # Bind arguments
    bind_args=(
        --bind "${SCRIPTDIR}/energy_indicators/"
        --bind "${HPC_SCRATCH}"
        --bind "${HPC_PROJECT}"
        --bind "${APP_OUTPATH}"
        --bind "${OPA_OUTPATH}"
        --bind "${PYTHONPATH}"
        --bind "${APP_AUX_IN_DATA_DIR}"
    )

    # Environment variables
    env_args=(
        --env "PYTHONPATH=${PYTHONPATH}"
        --env "APP_OUTPATH=${APP_OUTPATH}"
        --env "OPA_OUTPATH=${OPA_OUTPATH}"
        --env "MPLCONFIGDIR=/tmp/matplotlib"
        --env "PYTHONNOUSERSITE=1"
        --env "MASK_FILE=${MASK_FILE}"
        --env "OPA_MP_PROC=${OPA_MP_PROC}"
    )

    # Container
    container="${HPC_CONTAINER_DIR}/energy_indicators/energy_indicators_${ENERGY_INDICATORS_VERSION}.sif"

    if [ "$ENERGY_INDICATORS_RUN_FREQUENCY" = "day" ] && [ -n "$SPLIT_INI_YEAR" ]; then
        # Script arguments
        runscript_args=(
            --iniyear "${SPLIT_INI_YEAR}"
            --inimonth "${SPLIT_INI_MONTH}"
            --iniday "${SPLIT_INI_DAY}"
            --finyear "${SPLIT_INI_YEAR}"
            --finmonth "${SPLIT_INI_MONTH}"
            --finday "${SPLIT_INI_DAY}"
            --in_path "${OPA_OUTPATH}/"
            --out_path "${APP_OUTPATH}"
            --mask_file "${MASK_FILE}"
            --mp_proc "${OPA_MP_PROC}"
        )

        # Command
        base_cmd=(
            singularity
            exec
            --cleanenv
            --no-home
            "${bind_args[@]}"
            "${env_args[@]}"
            "${container}"
            python3
            "${SCRIPTDIR}/energy_indicators/run_energy_indicators.py"
            "${runscript_args[@]}"
        )

        # Execute first stage of script
        "${base_cmd[@]}" --run_type 11 &
        "${base_cmd[@]}" --run_type 12 &
        "${base_cmd[@]}" --run_type 13 &
        "${base_cmd[@]}" --run_type 14 &
        wait

        # Execute second stage of script
        "${base_cmd[@]}" --run_type 2

        # Execute third stage of script
        "${base_cmd[@]}" --run_type 31 &
        "${base_cmd[@]}" --run_type 32 &
        "${base_cmd[@]}" --run_type 33 &
        "${base_cmd[@]}" --run_type 34 &
        wait

    else
        for iday in $(seq -w 1 $END_DAY); do
            # Script arguments
            runscript_args=(
                --iniyear "${INI_YEAR}"
                --inimonth "${INI_MONTH}"
                --iniday "${iday}"
                --finyear "${INI_YEAR}"
                --finmonth "${INI_MONTH}"
                --finday "${iday}"
                --in_path "${OPA_OUTPATH}/"
                --out_path "${APP_OUTPATH}"
                --mask_file "${MASK_FILE}"
                --mp_proc "${OPA_MP_PROC}"
            )

            # Command
            base_cmd=(
                singularity
                exec
                --cleanenv
                --no-home
                "${bind_args[@]}"
                "${env_args[@]}"
                "${container}"
                python3
                "${SCRIPTDIR}/energy_indicators/run_energy_indicators.py"
                "${runscript_args[@]}"
            )

            # Execute first stage of script
            "${base_cmd[@]}" --run_type 11 &
            "${base_cmd[@]}" --run_type 12 &
            "${base_cmd[@]}" --run_type 13 &
            "${base_cmd[@]}" --run_type 14 &
            wait

            # Execute second stage of script
            "${base_cmd[@]}" --run_type 2

            # Execute third stage of script
            "${base_cmd[@]}" --run_type 31 &
            "${base_cmd[@]}" --run_type 32 &
            "${base_cmd[@]}" --run_type 33 &
            "${base_cmd[@]}" --run_type 34 &
            wait
        done
    fi

    if [ "${CHUNK_SECOND_TO_LAST_DATE}" = "${SPLIT_SECOND_TO_LAST_DATE}" ] || [ -z "${SPLIT_SECOND_TO_LAST_DATE}" ]; then
        echo "Execution at the end of the month."

        # copy histograms, percentiles and other opa stats as if they were APP output, at the end of the month.
        WS_HISTO_FILE=${OPA_OUTPATHTDIG}/${INI_YEAR}_${INI_MONTH}*ws_timestep_60_monthly_histogram_bin*.nc
        WS_PERCENTILE_FILE=${OPA_OUTPATHTDIG}/${INI_YEAR}_${INI_MONTH}*ws_timestep_60_monthly_percentile.nc

        # other OPA files
        OPA_FILE=${OPA_OUTPATH}/${INI_YEAR}_${INI_MONTH}*ws_timestep_60_daily_max.nc

        if ls $WS_HISTO_FILE 1>/dev/null 2>&1; then
            mv $WS_HISTO_FILE ${APP_OUTPATH}
            echo "WS histogram file(s) copied successfully."
        else
            echo "No WS histogram file found."
        fi
        if ls $WS_PERCENTILE_FILE 1>/dev/null 2>&1; then
            mv $WS_PERCENTILE_FILE ${APP_OUTPATH}
            echo "WS 99th percentile file(s) copied successfully."
        else
            echo "No 99th percentile file found."
        fi
        if ls $OPA_FILE 1>/dev/null 2>&1; then
            mv $OPA_FILE ${APP_OUTPATH}
            echo "Monthly aggreg of WS daily max file copied successfully."
        else
            echo "No monthly aggreg of WS daily max file found."
        fi

        shopt -s nullglob

        dir="${APP_OUTPATH}"

        CF_I_FILES=("$dir"/*cf_I*)
        CF_S_FILES=("$dir"/*cf_S*)
        HISTO_I_FILES=("$dir"/*cf_i*_histogram_bin_*.nc)
        HISTO_S_FILES=("$dir"/*cf_s*_histogram_bin_*.nc)

        FILES=("${CF_I_FILES[@]}" "${CF_S_FILES[@]}" "${HISTO_I_FILES[@]}" "${HISTO_S_FILES[@]}")

        if [ ${#FILES[@]} -gt 0 ]; then
            rm -v "${FILES[@]}"
        fi

        # delete trailing *final # TODO: do that at runscript level
        cd "$dir" || exit 1

        for f in *_final; do
            mv "$f" "${f%_final}"
        done
    fi
}
