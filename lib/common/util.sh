#!/bin/bash

# General utils that are used in more than one template

#####################################################
# Computes the member number from the member name:
# fcN -> realization N+1 (fc10 -> 11).
# Globals:
# Arguments:
#    MEMBERS_LIST
#    MEMBER
#
#####################################################
function get_member_number() {
    MEMBERS_LIST=$1
    MEMBER=$2

    # Split MEMBERS_LIST into an array
    read -r -a MEMBERS_ARRAY <<<"$MEMBERS_LIST"

    # Check the MEMBER belongs to the experiment's member list
    MEMBER_FOUND=false
    for CANDIDATE in "${MEMBERS_ARRAY[@]}"; do
        if [ "${CANDIDATE}" == "${MEMBER}" ]; then
            MEMBER_FOUND=true
            break
        fi
    done

    # Errors go to stderr so $(get_member_number ...) does not capture them
    if [ "${MEMBER_FOUND}" == false ]; then
        echo "Member not found in the list." >&2
        exit 1
    fi

    if [[ "$MEMBER" =~ ^fc([0-9]+)$ ]]; then
        # 10# keeps fc08/fc09 out of octal
        echo $((10#${BASH_REMATCH[1]} + 1))
    else
        echo "Member '${MEMBER}' is not in the expected fcN format." >&2
        exit 1
    fi
}

#####################################################
# Maps every member of a list to its realization.
# Globals:
# Arguments:
#    MEMBERS_LIST
#
#####################################################
function get_realization_list() {
    MEMBERS_LIST=$1
    REALIZATION_LIST=""

    for ENS_MEMBER in ${MEMBERS_LIST}; do
        REALIZATION_LIST+="$(get_member_number "${MEMBERS_LIST}" "${ENS_MEMBER}") " || exit 1
    done

    echo "${REALIZATION_LIST}" | xargs
}

#####################################################
# Detect if the first day of a month is contained in the split
# Arguments:
#   START_DATE
#   SECOND_TO_LAST_DATE
#   END_MONTH
#   END_YEAR
######################################################
# Function to determine if the first day of the month is within the date range
function enable_process_monthly() {
    # TO DO: this function doesn't support month changes in the middle of the chunk/split
    local start_date="$1"
    local end_date="$2"

    # Get first date of the month corresponding to the start date
    local start_date_month=$(date -d "${start_date}" +'%m')
    local start_date_year=$(date -d "${start_date}" +'%Y')
    local first_day_of_month=$(date -d "${start_date_year}${start_date_month}01" +'%Y%m%d')

    # to avoid issues with the while loop, check that the start date is before the split end date
    # convert both dates to seconds since epoch
    local start_date_epoch=$(date -d "${start_date}" +%s)
    local end_date_epoch=$(date -d "${end_date}" +%s)
    if [[ $start_date_epoch -gt $end_date_epoch ]]; then
        echo "Start date is after split end date. Exiting."
        exit 1
    fi

    # Enable PROCESS_MONTHLY only if the first day of the month is in the date list
    local process_monthly="false"
    local date="$start_date"
    while [[ "$date" != "$end_date" ]]; do
        if [[ "$date" == "$first_day_of_month" ]]; then
            process_monthly="true"
            break
        fi
        date=$(date --date="$date + 1 day" +%Y%m%d)
    done

    echo "$process_monthly"
}

#####################################################
# Detect if a split crosses a month boundary (NRT daily splits).
# NRT transfers run per daily split, while the month is still being
# simulated. Monthly means only reach the FDB once the month is
# complete, so monthly streams must be processed by the split covering
# the last day of the month instead of the one containing day 1
# (which is what enable_process_monthly selects).
# Arguments:
#   START_DATE
#   END_DATE (exclusive split end date)
######################################################
function requires_process_monthly_nrt() {
    local start_date="$1"
    local end_date="$2"

    local start_month end_month
    start_month=$(date -d "${start_date}" +'%Y%m')
    end_month=$(date -d "${end_date}" +'%Y%m')

    if [[ "$start_month" != "$end_month" ]]; then
        echo "true"
    else
        echo "false"
    fi
}

#####################################################
# NRT: on the last daily split of a month, recompute the month's monthly
# means (stream clmn) from the hourly and daily data and overwrite them in
# the FDB. The model's online monthly statistics restart with every split.
# Globals:
#   HPCROOTDIR FDB_HOME HPC_CONTAINER_DIR GSV_VERSION SCRIPTDIR CLASS DATASET
#   ACTIVITY EXPERIMENT GENERATION MODEL REALIZATION EXPVER
#   SCRATCH_DIR HPC_PROJECT_ROOT LOCAL_DIR (via load_singularity)
# Arguments:
#   $1 - split start date (YYYYMMDD)
#   $2 - split end date (YYYYMMDD, exclusive)
#####################################################
function run_monthly_means() {
    local split_start="$1"
    local split_end="$2"
    # lib/common/util.sh (requires_process_monthly_nrt) (auto generated comment)
    if [ "$(requires_process_monthly_nrt "${split_start}" "${split_end}")" != "true" ]; then
        return 0
    fi
    local workdir="${HPCROOTDIR}/monthly_means"
    mkdir -p "${workdir}"
    local -a ADDITIONAL_BINDINGS=("$(realpath "${FDB_HOME}")" "${workdir}")
    local bindings
    # lib/common/util.sh (setup_additional_binds) (auto generated comment)
    bindings=$(setup_additional_binds)
    # lib/LUMI/config.sh (load_singularity) (auto generated comment)
    # lib/MARENOSTRUM5/config.sh (load_singularity) (auto generated comment)
    load_singularity
    singularity exec --cleanenv --no-home \
        --env "FDB_HOME=$(realpath "${FDB_HOME}")" \
        ${bindings} \
        "${HPC_CONTAINER_DIR}/gsv/gsv_${GSV_VERSION}.sif" \
        python3 "${SCRIPTDIR}/monthly_means/monthly_means.py" \
        --class "${CLASS}" --dataset "${DATASET}" --activity "${ACTIVITY}" \
        --experiment "${EXPERIMENT}" --generation "${GENERATION}" --model "${MODEL}" \
        --realization "${REALIZATION}" --expver "${EXPVER}" \
        --year "$(date -d "${split_start}" +%Y)" --month "$((10#$(date -d "${split_start}" +%m)))" \
        --workdir "${workdir}" --workers 16
}

#####################################################
# Get the first day of the month of a given date (YYYYMM01).
# Monthly streams are keyed by month/year in the FDB, and the request
# generators only emit those keys when day 1 of the month is inside the
# requested date range. NRT boundary splits start on the last day of
# the month, so their monthly requests must be widened to start on
# day 1 (see requires_process_monthly_nrt).
# Arguments:
#   DATE (YYYYMMDD)
######################################################
function get_month_start_date() {
    date -d "$1" +'%Y%m01'
}

#####################################################
# Name of the dated restart dir RAPS writes for a date, also the
# value of its --restart-from flag (IFS-FESOM).
# Arguments:
#   DATE (YYYYMMDD or YYYYMMDDHH)
######################################################
function get_raps_restart_name() {
    local hour=${1:8:2}
    echo "${1:0:8}_${hour:-00}0000Z"
}

#####################################################
# Resolve the request start date for a transfer/DQC profile.
# Monthly-mean profiles (matched by *monthly* on LUMI, *clmn* on MN5)
# must be widened to day 1 of the month, because NRT boundary splits
# start on the last day; every other profile keeps the split start date.
# Arguments:
#   PROFILE_FILE
#   START_DATE (YYYYMMDD)
######################################################
function get_request_start_date() {
    local profile_file="$1"
    local start_date="$2"

    if [[ "$profile_file" == *monthly* || "$profile_file" == *clmn* ]]; then
        # lib/common/util.sh (get_month_start_date) (auto generated comment)
        get_month_start_date "$start_date"
    else
        echo "$start_date"
    fi
}

#####################################################
# Purges duplicated data.
# Globals:
#   CLEAN_DIR
#   SCRIPTDIR
#   EXPVER
#   START_DATE
#   EXPERIMENT
#   GENERATION
#   REALIZATION
#   SECOND_TO_LAST_DATE
#   CHUNK
#   MODEL_NAME
#   ACTIVITY
#   TRANSFER_REQUESTS_PATH
# Arguments:
#   profile_file
######################################################
function purge_duplicated_data() {

    profile_file=$1
    BASE_NAME=$2

    # Run FDB purge
    FLAT_REQ_NAME="${BASE_NAME}_request.flat"
    CLEAN_DIR=${CURRENT_ROOTDIR}/clean_requests/
    mkdir -p ${CLEAN_DIR}

    ADDITIONAL_BINDINGS=("$(realpath $PWD)" "$(realpath ${FDB_HOME})" "${FDB_HOME}" "$(realpath ${CLEAN_DIR})")
    bindings=$(setup_additional_binds "${ADDITIONAL_BINDINGS[@]}")

    ${CONTAINER_COMMAND} exec --cleanenv --no-home \
        --env "FDB_HOME=$(realpath ${FDB_HOME})" \
        --env "EXPVER=${EXPVER}" \
        --env "START_DATE=${REQUEST_START_DATE:-${START_DATE}}" \
        --env "CHUNK=${CHUNK}" \
        --env "SECOND_TO_LAST_DATE=${SPLIT_SECOND_TO_LAST_DATE}" \
        --env "EXPERIMENT=${EXPERIMENT}" \
        --env "MODEL_NAME=${MODEL_NAME}" \
        --env "ACTIVITY=${ACTIVITY}" \
        --env "REALIZATION=${REALIZATION}" \
        --env "GENERATION=${GENERATION}" \
        --env "profile_file=${profile_file}" \
        --env "LIBDIR=${LIBDIR}" \
        --env "SCRIPTDIR=$(realpath ${SCRIPTDIR})" \
        --env "BASE_NAME=${BASE_NAME}" \
        --env "FLAT_REQ_NAME=${FLAT_REQ_NAME}" \
        --env "CHUNK_SECOND_TO_LAST_DATE=${CHUNK_SECOND_TO_LAST_DATE}" \
        --env "CLEAN_DIR=${CLEAN_DIR}" \
        --env "TRANSFER_REQUESTS_PATH=${TRANSFER_REQUESTS_PATH}" \
        --env "TRANSFER_MONTHLY=${TRANSFER_MONTHLY}" \
        --env "HPCROOTDIR=${HPCROOTDIR}" \
        ${bindings} \
        "$HPC_CONTAINER_DIR"/gsv/gsv_${GSV_VERSION}.sif \
        bash -c \
        '
        set -xuve

        MINIMUM_KEYS="class,dataset,experiment,activity,expver,model,generation,realization,stream"
        OMIT_KEYS="time,levelist,param,levtype,type,resolution"
        if [[ "$profile_file" == *monthly* ]]; then
            MINIMUM_KEYS+=",year"
            OMIT_KEYS+=",month"
        else
            MINIMUM_KEYS+=",date"
        fi

        cd ${CLEAN_DIR}
        # Convert YAML profile to flat request file
        python3 "${SCRIPTDIR}/FDB/yaml_to_flat_request.py" \
            --file="${profile_file}" --expver="${EXPVER}" --startdate="${START_DATE}" \
            --experiment="${EXPERIMENT}" --generation="${GENERATION}" \
            --realization="${REALIZATION}" --enddate="${SECOND_TO_LAST_DATE}" \
            --model="${MODEL_NAME^^}" --activity="${ACTIVITY}" \
            --request_name="${FLAT_REQ_NAME}" --omit-keys="${OMIT_KEYS}"
        # Purge data using FDB purge command
        fdb purge --ignore-no-data --doit --minimum-keys ${MINIMUM_KEYS} "$(<${FLAT_REQ_NAME})" >/dev/null

        '
}

#####################################################
# Checks if the profiles exist already. If not, calls generate_profiles.
# Globals:
#   CURRENT_ROOTDIR
######################################################
function check_profiles_exist() {
    if [ ! -d "${CURRENT_ROOTDIR}/profiles" ]; then
        generate_profiles
    fi
}

#####################################################
# Generates the profiles.
# Globals:
#   CURRENT_ROOTDIR
#   PROJDEST
#   DQC_PROFILE_ROOT
#   CONTAINER_COMMAND
#   DATA_PORTFOLIO
#   DQC_PROFILE
#   HPC_CONTAINER_DIR
#   GSV_VERSION
######################################################
function generate_profiles() {
    echo "Generating profiles"
    DATA_PORTFOLIO_PATH="${CURRENT_ROOTDIR}/${PROJDEST}/data-portfolio"
    cd ${DATA_PORTFOLIO_PATH}
    DATA_PORTFOLIO_VERSION=$(git describe --exact-match --tags)
    mkdir -p ${DQC_PROFILE_ROOT}

    ADDITIONAL_BINDINGS=("$PWD")
    bindings=$(setup_additional_binds "${ADDITIONAL_BINDINGS[@]}")
    ${CONTAINER_COMMAND} exec --cleanenv --no-home \
        --env DATA_PORTFOLIO_PATH="${DATA_PORTFOLIO_PATH}" \
        --env DATA_PORTFOLIO="${DATA_PORTFOLIO}" \
        --env DQC_PROFILE="${DQC_PROFILE}" \
        --env DATA_PORTFOLIO_VERSION="${DATA_PORTFOLIO_VERSION}" \
        --env DQC_PROFILE_ROOT="${DQC_PROFILE_ROOT}" \
        ${bindings} \
        "$HPC_CONTAINER_DIR"/gsv/gsv_${GSV_VERSION}.sif \
        bash -c \
        ' set -xuve
        python3 -m gsv.dqc.profiles.scripts.generate_profiles -r "${DATA_PORTFOLIO_PATH}" \
        -p "${DATA_PORTFOLIO}" -c "${DQC_PROFILE}" -t "${DATA_PORTFOLIO_VERSION}" \
        -o "${DQC_PROFILE_ROOT}" '
}

######################################################
# Builds binding args for containers.
# Arguments:
#   BINDINGS
######################################################
function build_bindings() {
    for bind in "$@"; do
        printf '  --bind %s' "$bind"
    done
}

######################################################
# Sets up an additional array of necessary bindings.
# Arguments:
#   ADDITIONAL_BINDINGS
######################################################
function setup_additional_binds() {
    bindings=$(build_bindings "${ADDITIONAL_BINDINGS[@]}")
    echo "${bindings}"
}

#####################################################
# Check if the FDB info file exists already.
# We should generate them in the first transfer that
# runs.
# Globals:
#   AQUA_START_DATE
#   START_DATE
#   CURRENT_ROOTDIR
#   SCRIPTDIR
#   FDB_INFO_FILE_NAME
#   MODEL
#   HPC_CONTAINER_DIR
#   GSV_VERSION
#   CONTAINER_COMMAND
# Arguments:
#   EXPVER
######################################################
function generate_fdb_info_file() {
    local EXPVER="$1"
    if [ ! -f "${FDB_INFO_FILE_NAME}" ]; then
        # lib/LUMI/config.sh (load_singularity) (auto generated comment)
        # lib/MARENOSTRUM5/config.sh (load_singularity) (auto generated comment)
        load_singularity
        # If AQUA_START_DATE is not set, use the default value (SIM_START_DATE)
        if [ -z "${AQUA_START_DATE}" ]; then
            AQUA_START_DATE="${SIM_START_DATE}"
        fi

        ADDITIONAL_BINDINGS=()
        # lib/common/util.sh (setup_additional_binds) (auto generated comment)
        bindings=$(setup_additional_binds "${ADDITIONAL_BINDINGS[@]}")

        ${CONTAINER_COMMAND} exec --no-home \
            --env "SCRIPTDIR=${SCRIPTDIR}" \
            --env "FDB_INFO_FILE_NAME=${FDB_INFO_FILE_NAME}" \
            --env "HPCROOTDIR=${CURRENT_ROOTDIR}" \
            --env "EXPVER=${EXPVER}" \
            --env "MODEL=${MODEL}" \
            --env "AQUA_START_DATE=${AQUA_START_DATE}" \
            ${bindings} \
            "${HPC_CONTAINER_DIR}"/gsv/gsv_${GSV_VERSION}.sif \
            bash -c \
            'set -xuve && python3 ${SCRIPTDIR}/FDB/update_fdb_info.py --create --file \
            ${FDB_INFO_FILE_NAME} --expver ${EXPVER} --data_start_date ${AQUA_START_DATE} '
    fi
}

######################################################
# Checks remote ssh connection before other functions
# on the remote.
# Arguments:
#   USER
#   HOST
######################################################
function check_remote_connection() {
    USER=$1
    HOST=$2
    success=false

    # IFS in this case stands for Internal Field Separator
    # If multiple hosts are input, we need to try them one-by-one
    IFS=',' read -ra HOST_LIST <<<"${HOST// /}"
    for current_host in "${HOST_LIST[@]}"; do
        if ssh -o BatchMode=yes -o ConnectTimeout=10 "${USER}"@"${current_host}" true; then
            echo "${current_host}"
            success=true
            break
        fi
    done

    # check for success
    if [ "$success" = false ]; then
        echo "ERROR: All attempts to connect to a remote host failed."
        return 1
    fi
}
