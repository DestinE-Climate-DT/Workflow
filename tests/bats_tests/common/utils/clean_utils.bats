# Tests for common/utils/clean_utils.sh

## setup

setup() {
    bats_load_library bats-support
    bats_load_library bats-assert

    DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" >/dev/null 2>&1 && pwd)"
    source "${DIR}/../../../../lib/common/utils/clean_utils.sh"

    # pigz is not in the test image; gzip writes the same format.
    mkdir -p "${BATS_TEST_TMPDIR}/bin"
    printf '#!/bin/bash\n[[ "$1" == "-p" ]] && shift 2\nexec gzip "$@"\n' >"${BATS_TEST_TMPDIR}/bin/pigz"
    chmod +x "${BATS_TEST_TMPDIR}/bin/pigz"
    PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"

    HPCROOTDIR="${BATS_TEST_TMPDIR}/hpcroot"
    LOG_DIR="${HPCROOTDIR}/LOG_t0zz"
    RUNDIR_PATH="${HPCROOTDIR}/rundir/20170101/fc0"
    mkdir -p "${LOG_DIR}" "${RUNDIR_PATH}"
    CLEAN_JOBNAME="t0zz_20170101_fc0_1_CLEAN"
    CHUNK_START_DATE="20170101"
}

make_logs() {
    for job in "$@"; do
        touch "${LOG_DIR}/t0zz_20170101_fc0_${job}.20170101000000.out" \
            "${LOG_DIR}/t0zz_20170101_fc0_${job}.20170101000000.err" \
            "${LOG_DIR}/t0zz_20170101_fc0_${job}_COMPLETED"
    done
}

archived() {
    tar -tzf "$1" | xargs -n1 basename | sort
}

@test "compress_logs archives non-split SIM logs of its chunk only" {
    make_logs 1_SIM 10_SIM
    touch "${LOG_DIR}/t0zz_20170101_fc0_1_SIM_20161231000000.tar.gz"
    run compress_logs
    assert_success

    archive=$(ls "${LOG_DIR}"/t0zz_20170101_fc0_1_SIM_*.tar.gz | grep -v 20161231000000)
    run archived "${archive}"
    assert_output --partial "t0zz_20170101_fc0_1_SIM.20170101000000.out"
    refute_output --partial "fc0_10_SIM"
    refute_output --partial ".tar.gz"

    [ ! -e "${LOG_DIR}/t0zz_20170101_fc0_1_SIM.20170101000000.out" ]
    [ -f "${LOG_DIR}/t0zz_20170101_fc0_1_SIM_COMPLETED" ]
    [ -f "${LOG_DIR}/t0zz_20170101_fc0_10_SIM.20170101000000.out" ]
}

@test "compress_logs archives split SIM logs of its chunk only" {
    make_logs 1_1_SIM 1_2_SIM 1_31_SIM 10_1_SIM
    run compress_logs
    assert_success

    archive=$(ls "${LOG_DIR}"/t0zz_20170101_fc0_1_SIM_*.tar.gz)
    run archived "${archive}"
    assert_output --partial "t0zz_20170101_fc0_1_1_SIM.20170101000000.err"
    assert_output --partial "t0zz_20170101_fc0_1_31_SIM.20170101000000.out"
    refute_output --partial "fc0_10_1_SIM"

    [ ! -e "${LOG_DIR}/t0zz_20170101_fc0_1_2_SIM.20170101000000.out" ]
    [ -f "${LOG_DIR}/t0zz_20170101_fc0_1_2_SIM_COMPLETED" ]
    [ -f "${LOG_DIR}/t0zz_20170101_fc0_10_1_SIM.20170101000000.out" ]
}

@test "compress_rundir archives non-split SIM rundirs of its chunk only" {
    mkdir -p "${RUNDIR_PATH}/h744.x.t0zz_20170101_fc0_1_SIM-100" \
        "${RUNDIR_PATH}/h7440.x.t0zz_20170101_fc0_10_SIM-200"
    run compress_rundir
    assert_success

    [ ! -d "${RUNDIR_PATH}/h744.x.t0zz_20170101_fc0_1_SIM-100" ]
    ls "${RUNDIR_PATH}"/h744.x.t0zz_20170101_fc0_1_SIM-100_*.tar.gz
    [ -d "${RUNDIR_PATH}/h7440.x.t0zz_20170101_fc0_10_SIM-200" ]
}

@test "compress_rundir archives split SIM rundirs of its chunk only" {
    mkdir -p "${RUNDIR_PATH}/h24.x.t0zz_20170101_fc0_1_1_SIM-101" \
        "${RUNDIR_PATH}/h536904.x.t0zz_20170101_fc0_1_31_SIM-131" \
        "${RUNDIR_PATH}/h48.x.t0zz_20170101_fc0_1_2_SIM-102.0" \
        "${RUNDIR_PATH}/h7224.x.t0zz_20170101_fc0_10_1_SIM-201"
    run compress_rundir
    assert_success

    for dir in h24.x.t0zz_20170101_fc0_1_1_SIM-101 h536904.x.t0zz_20170101_fc0_1_31_SIM-131 \
        h48.x.t0zz_20170101_fc0_1_2_SIM-102.0; do
        [ ! -d "${RUNDIR_PATH}/${dir}" ]
        ls "${RUNDIR_PATH}/${dir}"_*.tar.gz
    done
    [ -d "${RUNDIR_PATH}/h7224.x.t0zz_20170101_fc0_10_1_SIM-201" ]
}

@test "compress_rundir searches only the member's rundir tree" {
    mkdir -p "${RUNDIR_PATH}/h744.x.t0zz_20170101_fc0_1_SIM-100" \
        "${HPCROOTDIR}/restarts/h744.x.t0zz_20170101_fc0_1_SIM-100"
    run compress_rundir
    assert_success

    [ ! -d "${RUNDIR_PATH}/h744.x.t0zz_20170101_fc0_1_SIM-100" ]
    [ -d "${HPCROOTDIR}/restarts/h744.x.t0zz_20170101_fc0_1_SIM-100" ]
}

@test "compress_rundir does not fail when a directory vanishes during the search" {
    mkdir -p "${RUNDIR_PATH}/h744.x.t0zz_20170101_fc0_1_SIM-100"
    find() {
        command find "$@"
        echo "find: 'gone': No such file or directory" >&2
        return 1
    }
    export -f compress_rundir find
    export RUNDIR_PATH CLEAN_JOBNAME CHUNK_START_DATE
    run bash -ec compress_rundir
    assert_success

    [ ! -d "${RUNDIR_PATH}/h744.x.t0zz_20170101_fc0_1_SIM-100" ]
    ls "${RUNDIR_PATH}"/h744.x.t0zz_20170101_fc0_1_SIM-100_*.tar.gz
}
