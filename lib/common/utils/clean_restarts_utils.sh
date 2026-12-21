#!/bin/bash

# Utils functions for clean_restarts.sh

#####################################################
# Validates inputs required for restart deletion.
# Exits with an error if any argument is not safely set.
# Arguments:
#   1 - restart_dir: path to the restart directory
#   2 - keep_every:  positive integer, keep every N-th restart
#   3 - keep_last:   positive integer, always keep the last N restarts
#####################################################
function validate_clean_restarts_inputs() {
    local restart_dir="$1"
    local keep_every="$2"
    local keep_last="$3"

    if [ -z "${restart_dir}" ]; then
        echo "ERROR: RESTART_DIR is not set." >&2
        exit 1
    fi

    # Neither relative paths nor "/" are acceptable restart_dirs.
    # This check must run on the raw input, before realpath -m, which would
    # otherwise turn a relative path into an absolute one and bypass this guard.
    if [[ -z ${restart_dir} ||
        ! ${restart_dir} =~ ^/ ||
        ${restart_dir} == "/" ]]; then
        echo "ERROR: Unsafe RESTART_DIR: '${restart_dir}'" >&2
        exit 1
    fi

    restart_dir=$(realpath -m -- "${restart_dir}")

    if [ ! -d "${restart_dir}" ]; then
        echo "WARNING: RESTART_DIR '${restart_dir}' does not exist. Nothing to do."
        return 1
    fi

    if [ -z "${keep_every}" ]; then
        echo "ERROR: KEEP_EVERY is not set." >&2
        exit 1
    fi

    if ! [[ "${keep_every}" =~ ^[0-9]+$ ]] || [ "${keep_every}" -eq 0 ]; then
        echo "ERROR: KEEP_EVERY must be a positive integer, got '${keep_every}'. Keeping all restarts." >&2
        exit 1
    fi

    if [ -z "${keep_last}" ]; then
        echo "ERROR: KEEP_LAST is not set." >&2
        exit 1
    fi

    if ! [[ "${keep_last}" =~ ^[0-9]+$ ]] || [ "${keep_last}" -eq 0 ]; then
        echo "ERROR: KEEP_LAST must be a positive integer, got '${keep_last}'. Keeping all restarts." >&2
        exit 1
    fi
}

#####################################################
# Exits with an error unless the chunk size is a positive
# number of days, months or years.
# Arguments:
#   1 - chunksize
#   2 - chunksizeunit
#####################################################
function validate_chunk_size() {
    if ! [[ "$1" =~ ^[1-9][0-9]*$ && "${2,,}" =~ ^(day|month|year)$ ]]; then
        echo "ERROR: unsupported chunk size '$1 $2'. Keeping all restarts." >&2
        exit 1
    fi
}

#####################################################
# If any restarts can be deleted, deletes them.
# Validates inputs before any deletion. Keeps restarts
# by default; only deletes when explicitly safe.
# Arguments:
#   1 - restart_dir: path to the restart directory
#   2 - keep_every:  positive integer, keep every N-th restart
#   3 - keep_last:   positive integer, always keep the last N restarts
#   4 - keep_months: optional, months from resolve_keep_months
#   5 - keep_years:  keep_months only in years divisible by this
#   6 - start_date:  YYYYMMDD
#   7 - chunksize
#   8 - chunksizeunit: day, month or year
#   9 - dir_offset:  dir n holds the restart of chunk n - dir_offset
#                    (IFS-NEMO 1: dir 13 = SDATE + 12 chunks; ICON 0)
#####################################################
function delete_restarts() {
    local restart_dir="$1"
    local keep_every="$2"
    local keep_last="$3"
    local keep_months="${4:-}"
    local keep_years="${5:-1}"
    local start_date="${6:-}"
    local chunksize="${7:-}"
    local chunksizeunit="${8:-}"
    local dir_offset="${9:-1}"

    validate_clean_restarts_inputs "${restart_dir}" "${keep_every}" "${keep_last}" || return 0
    if [ -n "${keep_months}" ]; then
        validate_chunk_size "${chunksize}" "${chunksizeunit}"
    fi

    chunk_dirs=($(find "${restart_dir}" -mindepth 1 -maxdepth 1 -type d -printf "%f\n" | sort -n))

    local total=${#chunk_dirs[@]}
    local dirs_to_remove=()

    for i in "${!chunk_dirs[@]}"; do
        dir="${chunk_dirs[$i]}"

        # Always keep the first restart
        if (($dir == 1)); then
            continue
        # Keep restarts at keep_every interval
        elif (((dir - dir_offset) % keep_every == 0)); then
            continue
        elif [ -n "${keep_months}" ] && is_calendar_restart "$(get_chunk_date $((dir - dir_offset)) "${start_date}" "${chunksize}" "${chunksizeunit}")" "${keep_months}" "${keep_years}"; then
            continue
        # Keep the last N restarts
        elif ((total - i <= keep_last)); then
            continue
        fi

        # Explicitly mark for removal
        dirs_to_remove+=("$dir")
    done

    for dir in "${dirs_to_remove[@]}"; do
        if [ -d "${restart_dir}/${dir}" ]; then
            echo "Deleting restart ${restart_dir}/$dir."
            rm -rf "${restart_dir}/${dir}"
        else
            echo "WARNING: expected restart dir '${restart_dir}/${dir}' not found, skipping."
        fi
    done
}

#####################################################
# Prints the chunk whose end date is restart_date (0 for
# the start date), or nothing if restart_date is not on a
# chunk boundary (e.g. an NRT day split).
# Arguments:
#   1 - restart_date:  YYYYMMDD
#   2 - start_date:    YYYYMMDD
#   3 - chunksize
#   4 - chunksizeunit: day, month or year
#####################################################
function get_restart_chunk() {
    local restart_date="$1"
    local start_date="$2"
    local chunksize="$3"
    local chunksizeunit="${4,,}"
    local steps

    if [[ "${chunksizeunit}" == "day" ]]; then
        steps=$((($(TZ=UTC date -d "${restart_date}" +%s) - $(TZ=UTC date -d "${start_date}" +%s)) / 86400))
    else
        [[ "${restart_date:6:2}" == "${start_date:6:2}" ]] || return 0
        steps=$(((10#${restart_date:0:4} - 10#${start_date:0:4}) * 12 + 10#${restart_date:4:2} - 10#${start_date:4:2}))
        [[ "${chunksizeunit}" == "year" ]] && chunksize=$((chunksize * 12))
    fi

    if ((steps % chunksize == 0)); then
        echo $((steps / chunksize))
    fi
}

#####################################################
# Prints the date (YYYYMMDD) chunk chunks after start_date,
# the inverse of get_restart_chunk.
# Arguments:
#   1 - chunk
#   2 - start_date:    YYYYMMDD
#   3 - chunksize
#   4 - chunksizeunit: day, month or year
#####################################################
function get_chunk_date() {
    local chunk="$1"
    local start_date="$2"
    local chunksize="$3"
    local chunksizeunit="${4,,}"
    local months

    if [[ "${chunksizeunit}" == "day" ]]; then
        TZ=UTC date -d "${start_date:0:8} + $((chunk * chunksize)) days" +%Y%m%d
        return
    fi
    months=$((chunk * chunksize))
    [[ "${chunksizeunit}" == "year" ]] && months=$((months * 12))
    months=$((10#${start_date:4:2} - 1 + months))
    printf "%04d%02d%s\n" $((10#${start_date:0:4} + months / 12)) $((months % 12 + 1)) "${start_date:6:2}"
}

#####################################################
# Prints the months whose first-day restarts are kept: keep_months
# if set, else 1-12 for "month", 1 for "year", none for "none".
# Arguments:
#   1 - keep_boundary: none, month or year
#   2 - keep_months:   space-separated months, overrides keep_boundary
#   3 - keep_years:    positive integer
#####################################################
function resolve_keep_months() {
    local keep_boundary="${1,,}"
    local keep_months="$2"
    local keep_years="$3"
    local month
    local months=()

    if ! [[ "${keep_years}" =~ ^[1-9][0-9]*$ ]]; then
        echo "ERROR: KEEP_YEARS must be a positive integer, got '${keep_years}'." >&2
        exit 1
    fi

    if [[ -n "${keep_months// /}" ]]; then
        for month in ${keep_months}; do
            if ! [[ "${month}" =~ ^[0-9]+$ ]] || ((10#${month} < 1 || 10#${month} > 12)); then
                echo "ERROR: KEEP_MONTHS must list months 1-12, got '${keep_months}'." >&2
                exit 1
            fi
            months+=($((10#${month})))
        done
    else
        case "${keep_boundary}" in
        "" | none) ;;
        month) months=({1..12}) ;;
        year) months=(1) ;;
        *)
            echo "ERROR: KEEP_BOUNDARY must be none, month or year, got '$1'." >&2
            exit 1
            ;;
        esac
    fi

    echo "${months[*]}"
}

#####################################################
# Succeeds if restart_date is the first day of one of
# keep_months, in a year divisible by keep_years.
# Arguments:
#   1 - restart_date: YYYYMMDD
#   2 - keep_months:  months from resolve_keep_months
#   3 - keep_years:   positive integer
#####################################################
function is_calendar_restart() {
    local restart_date="$1"
    local keep_months="$2"
    local keep_years="$3"
    local month

    [[ "${restart_date:6:2}" == "01" ]] || return 1
    ((10#${restart_date:0:4} % keep_years == 0)) || return 1
    for month in ${keep_months}; do
        ((10#${restart_date:4:2} == month)) && return 0
    done
    return 1
}

#####################################################
# delete_restarts for dated restart dirs (IFS-FESOM,
# YYYYMMDD_HHMMSSZ): the first and every keep_every-th
# chunk-boundary restart and the last keep_last dirs are
# kept, plus the keep_months calendar restarts. Other dirs
# (e.g. work_restart) are never touched.
# Arguments:
#   1 - restart_dir:   path to the restart directory
#   2 - keep_every:    positive integer, keep every N-th chunk restart
#   3 - keep_last:     positive integer, always keep the last N restarts
#   4 - start_date:    YYYYMMDD
#   5 - chunksize
#   6 - chunksizeunit: day, month or year
#   7 - keep_months:   optional, months from resolve_keep_months
#   8 - keep_years:    keep_months only in years divisible by this
#####################################################
function delete_dated_restarts() {
    local restart_dir="$1"
    local keep_every="$2"
    local keep_last="$3"
    local start_date="$4"
    local chunksize="$5"
    local chunksizeunit="$6"
    local keep_months="${7:-}"
    local keep_years="${8:-1}"

    validate_clean_restarts_inputs "${restart_dir}" "${keep_every}" "${keep_last}" || return 0
    validate_chunk_size "${chunksize}" "${chunksizeunit}"

    local restart_dirs
    restart_dirs=($(find "${restart_dir}" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*_*Z' -printf "%f\n" | sort))

    local total=${#restart_dirs[@]}
    local dirs_to_remove=()
    local i dir chunk

    for i in "${!restart_dirs[@]}"; do
        dir="${restart_dirs[$i]}"
        chunk=$(get_restart_chunk "${dir:0:8}" "${start_date}" "${chunksize}" "${chunksizeunit}")

        if [ -n "${chunk}" ] && ((chunk % keep_every == 0)); then
            continue
        elif [ -n "${keep_months}" ] && is_calendar_restart "${dir:0:8}" "${keep_months}" "${keep_years}"; then
            continue
        elif ((total - i <= keep_last)); then
            continue
        fi

        dirs_to_remove+=("$dir")
    done

    for dir in "${dirs_to_remove[@]}"; do
        echo "Deleting restart ${restart_dir}/$dir."
        rm -rf "${restart_dir}/${dir}"
    done
}
