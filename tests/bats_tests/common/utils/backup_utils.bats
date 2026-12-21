# Tests for common/utils/backup_utils.sh

## setup

setup() {
    bats_load_library bats-support
    bats_load_library bats-assert

    # get the containing directory of this file
    # use $BATS_TEST_FILENAME instead of ${BASH_SOURCE[0]} or $0,
    # as those will point to the bats executable's location or the preprocessed file respectively
    DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" >/dev/null 2>&1 && pwd)"
    # source file under test
    source "${DIR}/../../../../lib/common/utils/backup_utils.sh"
    source "${DIR}/../../../../lib/common/utils/clean_restarts_utils.sh"

}

@test "determine_should_backup CHUNK is 1" {
    export CHUNK=1
    run determine_should_backup
    assert_success "true"
}

@test "determine_should_backup CHUNK is 13" {
    export CHUNK=13
    export KEEP_EVERY=12
    run determine_should_backup
    assert_success "true"
}

@test "determine_should_backup CHUNK is 5" {
    export CHUNK=5
    export KEEP_EVERY=12
    run determine_should_backup
    assert_success "false"
}

@test "determine_should_backup KEEP_EVERY unset" {
    export CHUNK=5
    unset KEEP_EVERY
    run determine_should_backup
    assert_success "false"
}

@test "determine_should_backup calendar year end" {
    export CHUNK=3
    export KEEP_EVERY=12
    export CHUNK_END_DATE=19910101
    export BACKUP_MONTHS="1"
    export KEEP_YEARS=1
    run determine_should_backup
    assert_success "true"
}

@test "determine_should_backup calendar month not kept" {
    export CHUNK=4
    export KEEP_EVERY=12
    export CHUNK_END_DATE=19910201
    export BACKUP_MONTHS="1"
    export KEEP_YEARS=1
    run determine_should_backup
    assert_success "false"
}

@test "determine_should_backup calendar year end outside KEEP_YEARS" {
    export CHUNK=3
    export KEEP_EVERY=12
    export CHUNK_END_DATE=1991010100
    export BACKUP_MONTHS="1"
    export KEEP_YEARS=5
    run determine_should_backup
    assert_success "false"
}

@test "find_sim_rundir latest retry of a chunk SIM" {
    local d="${BATS_TEST_TMPDIR}/rundir/a-b"
    mkdir -p "${d}/h744.x.t0zz_19900101_fc0_1_SIM-900" "${d}/h744.x.t0zz_19900101_fc0_1_SIM-1000" \
        "${d}/h1416.x.t0zz_19900101_fc0_2_SIM-1100" "${d}/h744.x.t0zz_19900101_fc0_11_SIM-1200"
    run find_sim_rundir "${BATS_TEST_TMPDIR}/rundir" t0zz_19900101_fc0_1
    assert_success
    assert_output "${d}/h744.x.t0zz_19900101_fc0_1_SIM-1000"
}

@test "find_sim_rundir last split of an NRT chunk" {
    local d="${BATS_TEST_TMPDIR}/rundir/mn5-gpp"
    mkdir -p "${d}/h648.x.t0zz_20170101_fc0_1_27_SIM-500" "${d}/h744.x.t0zz_20170101_fc0_1_31_SIM-400" \
        "${d}/h96.x.t0zz_20170101_fc0_1_4_SIM-300" "${d}/h24.x.t0zz_20170101_fc0_2_1_SIM-600" \
        "${d}/h744.x.t0zz_20170101_fc0_1_31_SIM-450"
    run find_sim_rundir "${BATS_TEST_TMPDIR}/rundir" t0zz_20170101_fc0_1
    assert_success
    assert_output "${d}/h744.x.t0zz_20170101_fc0_1_31_SIM-450"
}

@test "find_sim_rundir none" {
    mkdir -p "${BATS_TEST_TMPDIR}/rundir/h24.x.t0zz_20170101_fc0_2_1_SIM-600"
    run find_sim_rundir "${BATS_TEST_TMPDIR}/rundir" t0zz_20170101_fc0_1
    assert_success
    assert_output ""
}

@test "find_sim_rundir last split of a wrapped NRT chunk" {
    local d="${BATS_TEST_TMPDIR}/rundir"
    mkdir -p "${d}/h696.x.t0zz_20170101_fc0_1_29_SIM-700" "${d}/h744.x.t0zz_20170101_fc0_1_31_SIM-700" \
        "${d}/h720.x.t0zz_20170101_fc0_1_30_SIM-700"
    run find_sim_rundir "${d}" t0zz_20170101_fc0_1
    assert_success
    assert_output "${d}/h744.x.t0zz_20170101_fc0_1_31_SIM-700"
}

@test "find_sim_rundir ICON run dir" {
    local d="${BATS_TEST_TMPDIR}/rundir"
    mkdir -p "${d}/run_19900101-19900201_t0zz_19900101_fc0_1_SIM-100" "${d}/run_19900101-19900201_t0zz_19900101_fc0_1_SIM-200" \
        "${d}/run_19901101-19901201_t0zz_19900101_fc0_11_SIM-300"
    run find_sim_rundir "${d}" t0zz_19900101_fc0_1
    assert_success
    assert_output "${d}/run_19900101-19900201_t0zz_19900101_fc0_1_SIM-200"
}
