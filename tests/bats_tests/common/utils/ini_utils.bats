# Tests for common/utils/ini_utils.sh

## setup

setup() {
    bats_load_library bats-support
    bats_load_library bats-assert

    # get the containing directory of this file
    # use $BATS_TEST_FILENAME instead of ${BASH_SOURCE[0]} or $0,
    # as those will point to the bats executable's location or the preprocessed file respectively
    DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" >/dev/null 2>&1 && pwd)"
    # source file under test
    source "${DIR}/../../../../lib/common/util.sh"
    source "${DIR}/../../../../lib/common/utils/ini_utils.sh"

}

@test "by default rm_rundir_icon returns true" {
    run rm_rundir_icon
    assert_success "true"
}

@test "by default perturb_icon returns true" {
    run perturb_icon
    assert_success "true"
}

@test "by default perturb_nemo returns true" {
    run perturb_nemo
    assert_success "true"
}

@test "copy_restarts_from_expid copies to the default chunk-1 dir" {
    # Standard callers pass the chunk-1 dir (also the default when no arg given).
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_std_ini_restarts"
    export RESTART_FROM="prev_expid"
    export RESTARTS_FROM_PATH="${BATS_TMPDIR}/test_std_ini_src"

    mkdir -p "${RESTARTS_FROM_PATH}"
    touch "${RESTARTS_FROM_PATH}/rcf"
    touch "${RESTARTS_FROM_PATH}/waminfo"

    run copy_restarts_from_expid "${PRE_RESTART_DIR}/1/"
    assert_success

    assert [ -f "${PRE_RESTART_DIR}/1/rcf" ]
    assert [ -f "${PRE_RESTART_DIR}/1/waminfo" ]

    rm -rf "${PRE_RESTART_DIR}" "${RESTARTS_FROM_PATH}"
}

@test "copy_restarts_from_expid fails when source path does not exist" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_nrt_ini_missing"
    export RESTART_FROM="prev_expid"
    export RESTARTS_FROM_PATH="${BATS_TMPDIR}/does_not_exist"

    run copy_restarts_from_expid "${PRE_RESTART_DIR}/1/1/"
    assert_failure
}

@test "copy_restarts_from_expid_fesom copies the parent's dated restart into the dated dir" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_ini_dated"
    export RESTART_FROM="t0zz"
    export RESTARTS_FROM_PATH="${BATS_TMPDIR}/test_fesom_ini_dated_src/19910101_000000Z/"
    export SIM_START_DATE="19910101"

    mkdir -p "${RESTARTS_FROM_PATH}fesom_raw_restart"
    touch "${RESTARTS_FROM_PATH}rcf" "${RESTARTS_FROM_PATH}waminfo" "${RESTARTS_FROM_PATH}fesom.clock" "${RESTARTS_FROM_PATH}fesom_raw_restart/np64.info"

    run copy_restarts_from_expid_fesom
    assert_success

    local dst="${PRE_RESTART_DIR}/19910101_000000Z"
    assert [ -f "${dst}/rcf" ]
    assert [ -f "${dst}/fesom.clock" ]
    assert [ -f "${dst}/fesom_raw_restart/np64.info" ]

    rm -rf "${PRE_RESTART_DIR}" "${BATS_TMPDIR}/test_fesom_ini_dated_src"
}

@test "copy_restarts_from_expid_fesom converts an older 'current' parent" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_ini_current"
    export RESTART_FROM="t0zz"
    local src_root="${BATS_TMPDIR}/test_fesom_ini_current_src"
    export RESTARTS_FROM_PATH="${src_root}/current/"
    export SIM_START_DATE="19910101"

    mkdir -p "${src_root}/13/fesom_raw_restart"
    ln -sfn 13 "${src_root}/current"
    touch "${src_root}/13/rcf" "${src_root}/13/rcf-backup" "${src_root}/13/rcf_d365_123"
    echo "clock" >"${src_root}/13/fesom_raw_restart/fesom.clock"

    run copy_restarts_from_expid_fesom
    assert_success

    local dst="${PRE_RESTART_DIR}/19910101_000000Z"
    assert [ -f "${dst}/rcf" ]
    assert [ ! -e "${dst}/rcf-backup" ]
    assert [ ! -e "${dst}/rcf_d365_123" ]
    assert_equal "$(cat "${dst}/fesom.clock")" "clock"
    assert [ -f "${dst}/fesom_raw_restart/fesom.clock" ]

    rm -rf "${PRE_RESTART_DIR}" "${src_root}"
}

@test "copy_restarts_from_expid_fesom fails when the parent has no restart at SIM_START_DATE" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_ini_missing"
    export RESTART_FROM="t0zz"
    local src_root="${BATS_TMPDIR}/test_fesom_ini_missing_src"
    export RESTARTS_FROM_PATH="${src_root}/19910101_000000Z/"
    export SIM_START_DATE="19910101"

    mkdir -p "${src_root}/19901201_000000Z" "${src_root}/work_restart"
    touch "${src_root}/19901201_000000Z/rcf"

    run copy_restarts_from_expid_fesom
    assert_failure
    assert [ ! -e "${PRE_RESTART_DIR}/19910101_000000Z/19901201_000000Z" ]

    rm -rf "${PRE_RESTART_DIR}" "${src_root}"
}
