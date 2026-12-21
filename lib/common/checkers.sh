#!/bin/bash

#####################################################
# Checks if the MODEL_PATH exists and has input data inside
# Globals:
#
# Arguments:
######################################################
function checker_precompiled_model() {
    if [ "${COMPILE}" == "False" ]; then
        if [ ! -d "${MODEL_PATH}" ]; then
            echo "The MODEL_VERSION introduced doesn't exist. Introduce a valid MODEL_VERSION in main.yml"
            echo "If you want to compile the model using the workflow, use MODEL.COMPILE: 'True' "
            exit 1
        else
            echo "The pre-compiled version ${MODEL_VERSION} of the model will be used."
            checker_inproot
        fi
    fi
}

#####################################################
# Checks if INPROOT directory exists for the current MODEL_VERSION
# Globals:
#
# Arguments:
######################################################
function checker_inproot() {
    if [ ! -d "${MODEL_INPUTS}" ]; then
        echo "Inputs missing in your MODEL_VERSION directory."
        exit 1
    fi
}

#####################################################
# Checks if the inputs and the ICMCL file exists for the current MODEL_VERSION, RESOLUTION and START_YEAR
# Globals:
#
# Arguments:
######################################################
function checker_inproot_ifs-nemo() {

    YEAR=${SIM_START_DATE::4}
    ICMCL=${ICMCL:-ICMCL_${IFS_RESOLUTION}_${YEAR}_extra}

    cd "${MODEL_INPUTS}"
    if [ -d "${ATM_GRID}" ]; then
        cd "${ATM_GRID}"
    else
        echo "Inputs missing for the current atmosphere resolution: ${ATM_GRID}, or ATM_GRID undefined"
        exit 1
    fi

    if [ -d "$IFS_EXPVER" ] && [ -n "$IFS_EXPVER" ]; then
        cd $IFS_EXPVER
    else
        echo "Inputs missing for the current atmosphere expver: ${IFS_EXPVER}, or IFS_EXPER undefined"
        exit 1
    fi
    if [ -d "$IFS_LABEL" ] && [ -n "$IFS_LABEL" ]; then
        cd $IFS_LABEL
    else
        echo "Inputs missing for the current atmosphere label: ${IFS_LABEL}"
        exit 1
    fi

    if [ -d ${SIM_START_DATE}00 ]; then
        cd ${SIM_START_DATE}00
    else
        echo "Inputs missing for the current start date: ${SIM_START_DATE}00"
        exit 1
    fi

    cd ifsINIT
    # TO-DO: check all the icmcl files not just the ones for the 1st year
    # TO-DO: be able to check all the types of ICMCLs (probably worth waiting for them to be uniformed)
    if [ ! -f "${ICMCL}" ]; then
        echo "WARNING: ICMCL missing for this resolution/year"
        #exit 1
    fi
}

#####################################################
# TODO: Implement this function
#####################################################
function checker_inproot_ifs-fesom() {
    true
}

#####################################################
# General check for ICON input file availability
# Globals:
# MODEL_INPUTS
# ATM_GID
# OCE_GID
# ATM_GRID_REF
# OCE_GRID_REF
# SDATE
#
# Arguments:
######################################################
function checker_inproot_icon() {

    cd "${MODEL_INPUTS}"/grids/public/mpim/

    #--------------------------
    # Checks for ATM Component
    #--------------------------
    if [ -d $ATM_GID ]; then
        cd ${ATM_GID}
    else
        echo "Inputs missing for the current atmosphere resolution: ${ATM_GID}"
        exit 1
    fi

    # Check NTCDF Atmosphere Grid file
    GRIDA_NC=icon_grid_"${ATM_GID}"_R02B0"${ATM_GRID_REF: -1}"_G.nc

    if [ ! -f "${GRIDA_NC}" ]; then
        echo "ICON atmosphere grid file missing: ${GRIDA_NC}"
        exit 1
    fi

    # Check for intital conditions
    if [ ! -d initial_conditions ]; then
        echo "ICON initial_conditions folder missing for atmosphere"
        exit 1
    fi

    INIA_NC=ifs2icon_"${SDATE}"_"${ATM_GID}"_R02B0"${ATM_GRID_REF: -1}"_G.nc

    if [ ! -f "initial_conditions/r0100/${INIA_NC}" ]; then
        echo "ICON atmosphere initial conditions file missing: "initial_conditions/r0100/${INIA_NC}" "
        exit 1
    fi

    # Check for aerosols files
    # TODO Check for individual year files
    if [ ! -d aerosol_kinne ]; then
        echo "ICON aerosol files missing for atmosphere"
        exit 1
    fi

    # Check for ozone files
    # TODO Check for individual year files
    if [ ! -d ozone ]; then
        echo "ICON ozone files missing for atmosphere"
        exit 1
    fi

    # Check for sst_and_seaice files
    # TODO Check for individual year files
    if [ ! -d sst_and_seaice ]; then
        echo "ICON sst_and_seaice files missing for atmosphere"
        exit 1
    fi

    #--------------------------
    # Checks for OCE Component
    #--------------------------
    cd "${MODEL_INPUTS}"/grids/public/mpim/

    if [ -d $OCE_GID ]; then
        cd ${OCE_GID}
    else
        echo "Inputs missing for the current ocean resolution: ${OCE_GID}"
        exit 1
    fi

    # Check NTCDF ocean Grid file
    GRIDO_NC=icon_grid_"${OCE_GID}"_R02B0"${OCE_GRID_REF: -1}"_O.nc

    if [ ! -f "${GRIDO_NC}" ]; then
        echo "ICON ocean grid file missing: ${GRIDO_NC}"
        exit 1
    fi

    #--------------------------
    # Checks for LAND Component
    #--------------------------
    cd "${MODEL_INPUTS}"/grids/public/mpim/

    LAND_DIR="${ATM_GID}"-"${OCE_GID}"

    if [ -d $LAND_DIR ]; then
        cd ${LAND_DIR}
    else
        echo "Inputs missing for land (JSBACH) component: ${LAND_DIR}"
        exit 1
    fi

    # Check for land files
    # TODO Check for individual year files
    if [ ! -d land ]; then
        echo "ICON land files missing"
        exit 1
    fi
}

#####################################################
# Function to check the input directories for NEMO standalone
# TODO
#####################################################
function checker_inproot_nemo() {
    true
}

#####################################################
# Checks that RUN.TYPE is defined and is one of the
# allowed run types (see conf/run_types/).
# Globals:
# Arguments: RUN_TYPE
#####################################################
function checker_run_type() {

    # Check if RUN_TYPE is defined
    RUN_TYPE=${1:-}
    if [ -z "${RUN_TYPE}" ]; then
        echo "RUN.TYPE is not defined. Please set it in main.yml under RUN.TYPE."
        exit 1
    fi

    # Check if RUN_TYPE is one of the allowed values
    if [[ "${RUN_TYPE,,}" =~ ^(production|research|test|pre-production|operational|operational-read)$ ]]; then
        echo "RUN.TYPE is ${RUN_TYPE}"
    else
        echo "RUN.TYPE '${RUN_TYPE}' is not valid. Choose one of: operational, operational-read, research, pre-production, test, production."
        exit 1
    fi
}

#####################################################
# Checks that DATA_PORTFOLIO is defined and is `full`,
# `reduced` or `minimal` (skipped when WORKFLOW is apps)
# Globals: WORKFLOW
# Arguments: DATA_PORTFOLIO
#####################################################
function checker_data_portfolio() {

    DATA_PORTFOLIO=${1:-}

    if [ -z "${DATA_PORTFOLIO}" ]; then
        if [ "${WORKFLOW,,}" == "apps" ]; then
            return 0
        fi
        echo "CONFIGURATION.DATA_PORTFOLIO is not defined. Please set it in main.yml under CONFIGURATION.DATA_PORTFOLIO."
        exit 1
    fi

    # Check if DATA_PORTFOLIO is one of the allowed values
    if [[ "${DATA_PORTFOLIO,,}" =~ ^(full|reduced|minimal)$ ]]; then
        echo "CONFIGURATION.DATA_PORTFOLIO is ${DATA_PORTFOLIO}"
    else
        echo "CONFIGURATION.DATA_PORTFOLIO '${DATA_PORTFOLIO}' is not valid. Choose one of: full, reduced, minimal."
        exit 1
    fi
}

#####################################################
# Checks that every member maps to a distinct
# realization. fc8 and fc08 are different members but
# both resolve to realization 9.
# Globals:
# Arguments: MEMBERS
#####################################################
function checker_members() {

    MEMBERS=${1:-}

    if [ -z "${MEMBERS}" ]; then
        echo "EXPERIMENT.MEMBERS is not defined. Please set it in main.yml under EXPERIMENT.MEMBERS."
        exit 1
    fi

    # lib/common/util.sh (get_realization_list) (auto generated comment)
    REALIZATIONS=$(get_realization_list "${MEMBERS}") || exit 1

    UNIQUE_COUNT=$(echo "${REALIZATIONS}" | tr ' ' '\n' | sort -u | wc -l)
    TOTAL_COUNT=$(echo "${REALIZATIONS}" | wc -w)

    if [ "${UNIQUE_COUNT}" -ne "${TOTAL_COUNT}" ]; then
        echo "There are duplicated values in EXPERIMENT.MEMBERS: '${MEMBERS}'. Each member must be unique."
        exit 1
    fi

    echo "EXPERIMENT.MEMBERS is ${MEMBERS} (realizations ${REALIZATIONS})"
}

#####################################################
# Checks that the Climate-DT catalog was cloned
# correctly during local setup.
# Globals:
#   ROOTDIR
#####################################################
function checker_catalog() {
    if [ -z "$(ls -A "${ROOTDIR}/tmp/catalog" 2>/dev/null)" ]; then
        echo "The Climate-DT catalog has failed to clone."
        exit 1
    fi
}

#####################################################
# Checks that the model can be compiled and that the version variables are consistent for ICON.
# Globals:
#   ICON_TAG
#   YACO_TAG
#   COMP_TAG
#   MODEL_VERSION
#   YACO_VERSION
#   ICON_VERSION
# Arguments:
#####################################################
function checker_compile() {
    MODELS_AVAILABLE_FOR_COMPILATION=("ifs-nemo" "icon")
    # Check the COMPILE flag and if the model is in the list of models available for compilation
    if [[ ! " ${MODELS_AVAILABLE_FOR_COMPILATION[*]} " == *" ${MODEL_NAME,,} "* ]]; then
        echo "Compilation is currently not available for ${MODEL_NAME^^}. Please use a pre-compiled version instead."
        exit 1
    fi

    # Checker for version variables in ICON.
    if [ "${MODEL_NAME,,}" == "icon" ]; then
        errors=0

        check_equal() {
            local name="$1"
            local actual="$2"
            local expected="$3"

            if [[ "$actual" != "$expected" ]]; then
                echo "ERROR: $name is inconsistent"
                echo "       actual:   $actual"
                echo "       expected: $expected"
                ((errors++))
            else
                echo "OK: $name"
            fi
        }

        # Validate tag formats
        [[ "${YACO_TAG}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
            echo "ERROR: invalid YACO_TAG: ${YACO_TAG}"
            ((errors++))
        }

        [[ "${ICON_TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
            echo "ERROR: invalid ICON_TAG: ${ICON_TAG}"
            ((errors++))
        }

        [[ "${COMP_TAG}" =~ ^cce_([0-9]+)\.[0-9]+\.[0-9]+$ ]] || {
            echo "ERROR: invalid COMP_TAG: ${COMP_TAG}"
            ((errors++))
        }

        # cce_20.0.0 -> cce20
        if [[ "${COMP_TAG}" =~ ^cce_([0-9]+)\. ]]; then
            COMP_SHORT="cce${BASH_REMATCH[1]}"
        else
            COMP_SHORT=""
        fi

        # Derive what the variables must be
        EXPECTED_MODEL_VERSION="destine_icon_${ICON_TAG}_yaco_${YACO_TAG}_egor_test"
        EXPECTED_YACO_VERSION="destine_phase2_${YACO_TAG}_${COMP_SHORT}"
        EXPECTED_ICON_VERSION="destine_phase2_${ICON_TAG}_${COMP_SHORT}"

        check_equal "MODEL_VERSION" "$MODEL_VERSION" "$EXPECTED_MODEL_VERSION"
        check_equal "YACO_VERSION" "$YACO_VERSION" "$EXPECTED_YACO_VERSION"
        check_equal "ICON_VERSION" "$ICON_VERSION" "$EXPECTED_ICON_VERSION"

        if ((errors > 0)); then
            echo
            echo "ICON version variables consistency check FAILED ($errors error(s))"
            exit 1
        fi
    fi
}

#####################################################
# Checks that each needed submodule has been cloned
# correctly in local setup before launching the apps job.
# Globals:
#   ROOTDIR
#   PROJDEST
#   WORKFLOW
#   MODEL_NAME
#   COMPILE
#   AQUA_ON
#   DVC_INPUTS_BRANCH
# Arguments:
#####################################################
function checker_submodules() {

    declare -a ERROR_LIST
    cd ${ROOTDIR}/proj/${PROJDEST}

    if [ "${WORKFLOW,,}" == "model" ] || [ "${WORKFLOW,,}" == "end-to-end" ]; then

        # if the directory is empty
        if [ -z "$(ls -A 'data-portfolio')" ] && [ "${MODEL_NAME,,}" != "nemo" ]; then
            ERROR_LIST+="The data-portfolio submodule for the workflow has failed to clone. "
        fi

        if [ -z "$(ls -A ${MODEL_NAME})" ] && [ "${COMPILE,,}" == "true" ]; then
            ERROR_LIST+="The ${MODEL_NAME} submodule has failed to clone. "
        fi

        if [[ "${COMPILE,,}" == "true" && "${MODEL_NAME,,}" == "icon" ]]; then
            EMPTY_SUBDIRS=$(
                find "${MODEL_NAME}" \
                    -mindepth 1 \
                    -maxdepth 1 \
                    -type d \
                    -empty
            )

            while IFS= read -r subdir; do
                [[ -z "$subdir" ]] && continue

                failed_subdir=$(basename "$subdir")

                echo "Failed to clone: ${MODEL_NAME}/${failed_subdir}"
                ERROR_LIST+="The ${MODEL_NAME}/${failed_subdir} submodule has failed to clone. "
            done <<<"$EMPTY_SUBDIRS"
        fi

    fi

    if [ "${AQUA_ON,,}" == "true" ]; then

        if [ -z "$(ls -A 'data-portfolio')" ]; then
            ERROR_LIST+="The data-portfolio submodule for AQUA has failed to clone. "
        fi

        # TODO: Remove when multiple dates are enabled in AQUA
        date_count=$(grep -oE '[0-9]{8}' <<<"$DATELIST" | wc -l)
        if ((date_count > 1)); then
            ERROR_LIST+="Multiple dates are not supported in AQUA at this time."
        fi

    fi

    if [ "${DVC_INPUTS_BRANCH}" ] && [ -z "$(ls -A 'dvc-cache-de340')" ]; then
        ERROR_LIST+="The DVC cache submodule has failed to clone."
    fi

    # if there were any submodule cloning errors, let the user know and exit
    if [ ! -z "${ERROR_LIST[@]}" ]; then
        for error in "${ERROR_LIST[@]}"; do
            echo -n "${error}"
        done
        exit 1
    fi

}

#####################################################
# Throws an error if CLEAN_RESTARTS is set to True
# and BACKUP is not set to True.
# Globals:
#   CLEAN_RESTARTS_ON
#   BACKUP_ON
# Arguments:
#####################################################
function checker_backup_on_if_clean_restarts() {
    if [[ "${CLEAN_RESTARTS_ON,,}" == "true" && (-z "${BACKUP_ON}" || "${BACKUP_ON,,}" != "true") ]]; then
        echo "Please set the BACKUP additional job to True if you would like to clean the restarts."
        exit 1
    fi
}

#####################################################
# Checks to make sure the model version is defined.
# Globals:
#   MODEL_VERSION
# Arguments:
#####################################################
function checker_model_version() {
    if [ "${MODEL_VERSION}" == "None" ]; then
        echo "Bad definition of MODEL_VERSION."
        echo "Insert a string if you want to use an existing precompiled binary (MODEL_VERSION: 'string')"
        echo "Or leave empty if you want the model to be automatically compiled (MODEL_VERSION: '')"
        echo "For more information, please see https://earth.bsc.es/gitlab/digital-twins/de_340/workflow/-/wikis/Readme-for-advanced-users#how-to-use-your-own-input-data-and-model-installation"
        exit 1
    fi
}

###############################################################################
# Function to check the environment variables for NEMO
# Currently unused.
# Globals:
#   ARCH_NAME
#   NEMO_NETCDF_FORTRAN_PATH
#   NEMO_NETCDF_C_PATH
#   NEMO_HDF5_PATH
#   NEMO_XIOS_PATH
#   NEMO_CPP
#   NEMO_CC
#   NEMO_FC
#   NEMO_FCFLAGS
#   NEMO_LDFLAGS
#   NEMO_FPPFLAGS
# Arguments:
###############################################################################
function check_nemo_env_vars() {
    [ -z "$ARCH_NAME" ] && {
        echo "Error: ARCH_NAME not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_NETCDF_FORTRAN_PATH" ] && {
        echo "Error: NEMO_NETCDF_FORTRAN_PATH not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_NETCDF_C_PATH" ] && {
        echo "Error: NEMO_NETCDF_C_PATH not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_HDF5_PATH" ] && {
        echo "Error: NEMO_HDF5_PATH not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_XIOS_PATH" ] && {
        echo "Error: NEMO_XIOS_PATH not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_CPP" ] && {
        echo "Error: NEMO_CPP not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_CC" ] && {
        echo "Error: NEMO_CC not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_FC" ] && {
        echo "Error: NEMO_FC not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_FCFLAGS" ] && {
        echo "Error: NEMO_FCFLAGS not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_LDFLAGS" ] && {
        echo "Error: NEMO_LDFLAGS not set in env. Check env file"
        exit 1
    }
    [ -z "$NEMO_FPPFLAGS" ] && {
        echo "Error: NEMO_FPPFLAGS not set in env. Check env file"
        exit 1
    }
}

#####################################################
# Run check to see if CONFIGURATION.ADDITIONAL_JOBS.LRA is True
# if not, a previous AQUA exp must be defined
# Globals:
#   RUN_LRA_GENERATOR
#   PREV_AQUA_EXP
# Arguments:
#####################################################
function checker_run_lra_generator() {
    if [ "${RUN_LRA_GENERATOR,,}" != "true" ] && [ -z "${PREV_AQUA_EXP}" ]; then
        echo "CONFIGURATION.ADDITIONAL_JOBS.LRA is set to False and no previous AQUA experiment was entered to reanalyze."
        echo "Please either set CONFIGURATION.ADDITIONAL_JOBS.LRA to True or designate a previous AQUA experiment to reanalyze using AQUA.PREV_EXP"
        exit 1
    fi
}
