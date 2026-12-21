#!/bin/bash

# This script removes old OPA NetCDF outputs (by year, or by date in NRT runs).

# HEADER

HPCROOTDIR=${1:-%HPCROOTDIR%}
DATELIST=${2:-%EXPERIMENT.DATELIST%}
MEMBER_LIST=${3:-%EXPERIMENT.MEMBERS%}
JOBNAME=${4:-%JOBNAME%}
WORKFLOW=${5:-%RUN.WORKFLOW%}
MEMBER=${6:-%MEMBER%}
REQUEST_REALIZATION=${7:-%REQUEST.REALIZATION%}
LIBDIR=${8:-%CONFIGURATION.LIBDIR%}
CHUNK_START_YEAR=${9:-%CHUNK_START_YEAR%}
NRT=${10:-%CONFIGURATION.NRT%}
CHUNK_SECOND_TO_LAST_DATE=${11:-%CHUNK_SECOND_TO_LAST_DATE%}

# END_HEADER

set -xuve

source "${LIBDIR}"/common/util.sh
source "${LIBDIR}"/common/utils/opa_utils.sh

# lib/common/utils/opa_utils.sh (get_opa_realization) (auto generated comment)
get_opa_realization "${MEMBER_LIST}" "${MEMBER}" "${WORKFLOW}" "${REQUEST_REALIZATION}"

# Declare APP NAME:
# Get the trailing characters from the string JOBNAME, to get the app name
APP_NAME_UPPER="${JOBNAME#*OPA_CLEAN_}"
APP_NAME="${APP_NAME_UPPER,,}"

# lib/common/utils/opa_utils.sh (get_outpath) (auto generated comment)
OPA_OUTPATH=$(get_outpath opa "${HPCROOTDIR}" "${DATELIST}" "${APP_NAME}" "${MEMBER_NAME}")

echo "OPA_OUTPATH: ${OPA_OUTPATH}"

#####################
# Removes OPA NetCDF outputs named with a year < CHUNK_START_YEAR - 1, or in NRT
# runs dated before the chunk's last two days (a window can end after midnight, and
# Wildfires FWI reads the day before each day it computes).
#
# INPUTS
# ======
#   $1 - opa_outpath: OPA output directory
#   $2 - chunk_start_year: year at the start of the current chunk
#   $3 - chunk_last_date: last day of the current chunk, YYYYMMDD
#####################
function clean_opa_outputs() {
    local opa_outpath="$1"
    local chunk_start_year="$2"
    local chunk_last_date="${3:0:8}"
    local cutoff_year
    local entry
    local basename_entry
    local year
    local last_date
    local keep_from=""
    local date_re='[0-9]{4}(_[0-9]{2}){0,2}'
    local time_re='(_T[0-9]{2}(_[0-9]{2})?)?'
    local -a entries=()

    if [ -z "${opa_outpath}" ]; then
        echo "ERROR: OPA_OUTPATH is not set." >&2
        exit 1
    fi

    if [[ -z ${opa_outpath} ||
        ! ${opa_outpath} =~ ^/ ||
        ${opa_outpath} == "/" ]]; then
        echo "ERROR: Unsafe OPA_OUTPATH: '${opa_outpath}'" >&2
        exit 1
    fi

    if [ -z "${chunk_start_year}" ]; then
        echo "ERROR: CHUNK_START_YEAR is not set." >&2
        exit 1
    fi

    if ! [[ "${chunk_start_year}" =~ ^[0-9]+$ ]]; then
        echo "ERROR: CHUNK_START_YEAR must be a positive integer, got '${chunk_start_year}'." >&2
        exit 1
    fi

    if [[ ${NRT,,} == "true" && ! ${chunk_last_date} =~ ^[0-9]{8}$ ]]; then
        echo "ERROR: CHUNK_SECOND_TO_LAST_DATE must be YYYYMMDD, got '${chunk_last_date}'." >&2
        exit 1
    fi

    cutoff_year=$((chunk_start_year - 1))
    if [ "${NRT,,}" == "true" ]; then
        keep_from=$(date -u -d "${chunk_last_date} -1 day" +%Y%m%d)
    fi

    if [ ! -d "${opa_outpath}" ]; then
        echo "OPA output directory '${opa_outpath}' does not exist. Nothing to clean."
        return 0
    fi

    shopt -s nullglob
    entries=("${opa_outpath}"/*.nc)
    shopt -u nullglob

    if [ ${#entries[@]} -eq 0 ]; then
        echo "No outputs found in ${opa_outpath}. Nothing to clean."
        return 0
    fi

    for entry in "${entries[@]}"; do
        basename_entry=$(basename "${entry}")
        if [ "${NRT,,}" == "true" ]; then
            last_date=""
            if [[ ${basename_entry} =~ ^(${date_re})${time_re}_to_(${date_re})${time_re}_ ]]; then
                last_date="${BASH_REMATCH[5]//_/}"
            elif [[ ${basename_entry} =~ ^(${date_re})${time_re}_ ]]; then
                last_date="${BASH_REMATCH[1]//_/}"
            fi
            if [ -n "${last_date}" ] && ((10#${last_date} < 10#${keep_from:0:${#last_date}})); then
                echo "Removing processed OPA output: ${entry}"
                rm -f "${entry}"
                continue
            fi
        elif [[ "${basename_entry}" =~ ^([0-9]{4}) ]]; then
            year="${BASH_REMATCH[1]}"
            if ((10#${year} < cutoff_year)); then
                echo "Removing old OPA output: ${entry}"
                rm -rf "${entry}"
                continue
            fi
        fi
        echo "Keeping OPA output: ${entry}"
    done
}

clean_opa_outputs "${OPA_OUTPATH}" "${CHUNK_START_YEAR}" "${CHUNK_SECOND_TO_LAST_DATE}"
