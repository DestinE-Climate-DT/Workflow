# Tests for common/utils/clean_restarts_utils.sh

## setup

setup() {
    bats_load_library bats-support
    bats_load_library bats-assert

    # get the containing directory of this file
    # use $BATS_TEST_FILENAME instead of ${BASH_SOURCE[0]} or $0,
    # as those will point to the bats executable's location or the preprocessed file respectively
    DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" >/dev/null 2>&1 && pwd)"
    # source file under test
    source "${DIR}/../../../../lib/common/utils/clean_restarts_utils.sh"

}

@test "test_delete_restarts nothing to delete" {
    RESTART_DIR="${ROOTDIR}/restarts"
    RESTARTS="1 2 3 4"

    for dir in $RESTARTS; do
        mkdir -p "$RESTART_DIR/$dir"
    done

    run delete_restarts "${RESTART_DIR}" 12 3
    assert_success "Not enough restarts to delete anything."

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "test_delete_restarts more numbers" {
    RESTART_DIR="${ROOTDIR}/restarts"
    # should keep: 1 (first), 13 and 25 (KEEP_EVERY interval), 35 (KEEP_LAST), 37 (interval)
    # should delete: 2 and 3 (not interval, not in last 3)
    RESTARTS="1 2 3 13 25 35 37"
    mkdir -p "$RESTART_DIR"

    for dir in $RESTARTS; do
        mkdir -p "$RESTART_DIR/$dir"
    done

    run delete_restarts "${RESTART_DIR}" 12 3
    assert_output --partial "Deleting restart ${RESTART_DIR}/2."
    assert_output --partial "Deleting restart ${RESTART_DIR}/3."

    # assert 2, 3 were deleted
    [ ! -d "$RESTART_DIR/2" ]
    [ ! -d "$RESTART_DIR/3" ]
    # assert the rest were kept (35 kept by KEEP_LAST)
    [ -d "$RESTART_DIR/1" ]
    [ -d "$RESTART_DIR/13" ]
    [ -d "$RESTART_DIR/25" ]
    [ -d "$RESTART_DIR/35" ]
    [ -d "$RESTART_DIR/37" ]

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "test_delete_restarts fails when KEEP_EVERY is unset" {
    RESTART_DIR="${ROOTDIR}/restarts"
    mkdir -p "$RESTART_DIR/1"

    run delete_restarts "${RESTART_DIR}" "" 3
    assert_failure
    assert_output --partial "ERROR: KEEP_EVERY is not set"

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "test_delete_restarts fails when KEEP_EVERY is zero" {
    RESTART_DIR="${ROOTDIR}/restarts"
    mkdir -p "$RESTART_DIR/1"

    run delete_restarts "${RESTART_DIR}" 0 3
    assert_failure
    assert_output --partial "ERROR: KEEP_EVERY must be a positive integer"

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "test_delete_restarts fails when KEEP_EVERY is non-numeric" {
    RESTART_DIR="${ROOTDIR}/restarts"
    mkdir -p "$RESTART_DIR/1"

    run delete_restarts "${RESTART_DIR}" "abc" 3
    assert_failure
    assert_output --partial "ERROR: KEEP_EVERY must be a positive integer"

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "test_delete_restarts fails when RESTART_DIR is empty" {
    run delete_restarts "" 12 3
    assert_failure
    assert_output --partial "ERROR: RESTART_DIR is not set"
}

@test "test_delete_restarts fails when RESTART_DIR is a relative path" {
    run delete_restarts "relative/path/to/restarts" 12 3
    assert_failure
    assert_output --partial "ERROR: Unsafe RESTART_DIR"
}

@test "test_delete_restarts fails when RESTART_DIR is root /" {
    run delete_restarts "/" 12 3
    assert_failure
    assert_output --partial "ERROR: Unsafe RESTART_DIR"
}

@test "test_delete_restarts succeeds when RESTART_DIR does not exist" {
    run delete_restarts "${ROOTDIR}/nonexistent_dir" 12 3
    assert_success
    assert_output --partial "does not exist. Nothing to do."
}

@test "test_delete_restarts fails when KEEP_LAST is unset" {
    RESTART_DIR="${ROOTDIR}/restarts"
    mkdir -p "$RESTART_DIR/1"

    run delete_restarts "${RESTART_DIR}" 12 ""
    assert_failure
    assert_output --partial "ERROR: KEEP_LAST is not set"

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "test_delete_restarts fails when KEEP_LAST is zero" {
    RESTART_DIR="${ROOTDIR}/restarts"
    mkdir -p "$RESTART_DIR/1"

    run delete_restarts "${RESTART_DIR}" 12 0
    assert_failure
    assert_output --partial "ERROR: KEEP_LAST must be a positive integer"

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "test_delete_restarts keeps last N restarts" {
    RESTART_DIR="${ROOTDIR}/restarts"
    # Dirs: 1 2 3 4 5 6 7
    # KEEP_EVERY=12 keeps: 1, 13, 25... (only 1 applies here)
    # KEEP_LAST=3 keeps: 5, 6, 7 (last 3)
    # Should delete: 2, 3, 4
    RESTARTS="1 2 3 4 5 6 7"

    for dir in $RESTARTS; do
        mkdir -p "$RESTART_DIR/$dir"
    done

    run delete_restarts "${RESTART_DIR}" 12 3
    assert_output --partial "Deleting restart ${RESTART_DIR}/2."
    assert_output --partial "Deleting restart ${RESTART_DIR}/3."
    assert_output --partial "Deleting restart ${RESTART_DIR}/4."

    # assert 2, 3, 4 were deleted
    [ ! -d "$RESTART_DIR/2" ]
    [ ! -d "$RESTART_DIR/3" ]
    [ ! -d "$RESTART_DIR/4" ]
    # assert 1, 5, 6, 7 were kept
    [ -d "$RESTART_DIR/1" ]
    [ -d "$RESTART_DIR/5" ]
    [ -d "$RESTART_DIR/6" ]
    [ -d "$RESTART_DIR/7" ]

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "test_delete_restarts keep_last preserves recent over keep_every deletion" {
    RESTART_DIR="${ROOTDIR}/restarts"
    # Dirs: 1 2 3 4 5 6 7 8 9
    # KEEP_EVERY=4 keeps: 1, 5, 9 (where (dir-1) % 4 == 0)
    # KEEP_LAST=2 keeps: 8, 9 (last 2)
    # Should delete: 2, 3, 4, 6, 7 — but 8 is protected by KEEP_LAST
    RESTARTS="1 2 3 4 5 6 7 8 9"

    for dir in $RESTARTS; do
        mkdir -p "$RESTART_DIR/$dir"
    done

    run delete_restarts "${RESTART_DIR}" 4 2
    assert_output --partial "Deleting restart ${RESTART_DIR}/2."
    assert_output --partial "Deleting restart ${RESTART_DIR}/3."
    assert_output --partial "Deleting restart ${RESTART_DIR}/4."
    assert_output --partial "Deleting restart ${RESTART_DIR}/6."
    assert_output --partial "Deleting restart ${RESTART_DIR}/7."

    # assert deleted
    [ ! -d "$RESTART_DIR/2" ]
    [ ! -d "$RESTART_DIR/3" ]
    [ ! -d "$RESTART_DIR/4" ]
    [ ! -d "$RESTART_DIR/6" ]
    [ ! -d "$RESTART_DIR/7" ]
    # assert kept (first + interval + last 2)
    [ -d "$RESTART_DIR/1" ]
    [ -d "$RESTART_DIR/5" ]
    [ -d "$RESTART_DIR/8" ]
    [ -d "$RESTART_DIR/9" ]

    # clean up
    rm -rf "${RESTART_DIR}"
}

@test "get_restart_chunk maps chunk-boundary dates to chunk numbers" {
    assert_equal "$(get_restart_chunk 19900101 19900101 1 month)" "0"
    assert_equal "$(get_restart_chunk 19900401 19900101 1 month)" "3"
    assert_equal "$(get_restart_chunk 19910101 19900101 3 month)" "4"
    assert_equal "$(get_restart_chunk 19920101 19900101 1 year)" "2"
    assert_equal "$(get_restart_chunk 19900111 19900101 5 day)" "2"
}

@test "get_restart_chunk is empty between chunk boundaries" {
    assert_equal "$(get_restart_chunk 19900215 19900101 1 month)" ""
    assert_equal "$(get_restart_chunk 19900301 19900101 3 month)" ""
    assert_equal "$(get_restart_chunk 19900104 19900101 2 day)" ""
}

@test "delete_dated_restarts keeps the first, every KEEP_EVERY-th and the last restarts" {
    RESTART_DIR="${BATS_TMPDIR}/restarts_dated"
    mkdir -p "${RESTART_DIR}/work_restart" "${RESTART_DIR}/1"
    for date in 19900101 19900201 19900301 19900401 19901201 19910101 19910201 19910401 19910501 19910601; do
        mkdir -p "${RESTART_DIR}/${date}_000000Z"
    done

    run delete_dated_restarts "${RESTART_DIR}" 12 3 19900101 1 month
    assert_success
    for date in 19900201 19900301 19900401 19901201 19910201; do
        assert [ ! -d "${RESTART_DIR}/${date}_000000Z" ]
    done
    for date in 19900101 19910101 19910401 19910501 19910601; do
        assert [ -d "${RESTART_DIR}/${date}_000000Z" ]
    done
    assert [ -d "${RESTART_DIR}/work_restart" ]
    assert [ -d "${RESTART_DIR}/1" ]

    # A second pass keeps the same restarts
    run delete_dated_restarts "${RESTART_DIR}" 12 3 19900101 1 month
    assert_success
    refute_output --partial "Deleting restart"

    rm -rf "${RESTART_DIR}"
}

@test "delete_dated_restarts deletes NRT day restarts outside KEEP_LAST" {
    RESTART_DIR="${BATS_TMPDIR}/restarts_dated_nrt"
    for date in 19900101 19900102 19900131 19900201 19900202 19900203; do
        mkdir -p "${RESTART_DIR}/${date}_000000Z"
    done

    run delete_dated_restarts "${RESTART_DIR}" 1 2 19900101 1 month
    assert_success
    for date in 19900102 19900131; do
        assert [ ! -d "${RESTART_DIR}/${date}_000000Z" ]
    done
    for date in 19900101 19900201 19900202 19900203; do
        assert [ -d "${RESTART_DIR}/${date}_000000Z" ]
    done

    rm -rf "${RESTART_DIR}"
}

@test "delete_dated_restarts keeps everything for an unsupported chunk unit" {
    RESTART_DIR="${BATS_TMPDIR}/restarts_dated_hour"
    mkdir -p "${RESTART_DIR}/19900101_000000Z" "${RESTART_DIR}/19900102_000000Z"

    run delete_dated_restarts "${RESTART_DIR}" 12 1 19900101 6 hour
    assert_failure
    assert_output --partial "ERROR: unsupported chunk size '6 hour'"
    assert [ -d "${RESTART_DIR}/19900101_000000Z" ]
    assert [ -d "${RESTART_DIR}/19900102_000000Z" ]

    rm -rf "${RESTART_DIR}"
}

@test "get_chunk_date is the inverse of get_restart_chunk" {
    assert_equal "$(get_chunk_date 0 19900101 1 month)" "19900101"
    assert_equal "$(get_chunk_date 3 19900101 1 month)" "19900401"
    assert_equal "$(get_chunk_date 12 19901001 1 month)" "19911001"
    assert_equal "$(get_chunk_date 4 19900101 3 month)" "19910101"
    assert_equal "$(get_chunk_date 2 19900101 1 year)" "19920101"
    assert_equal "$(get_chunk_date 2 19900101 5 day)" "19900111"
    assert_equal "$(get_chunk_date 1 19901231 1 day)" "19910101"
    assert_equal "$(get_restart_chunk "$(get_chunk_date 7 19900301 2 month)" 19900301 2 month)" "7"
}

@test "resolve_keep_months maps KEEP_BOUNDARY and lets KEEP_MONTHS override it" {
    assert_equal "$(resolve_keep_months none "" 1)" ""
    assert_equal "$(resolve_keep_months "" "" 1)" ""
    assert_equal "$(resolve_keep_months year "" 1)" "1"
    assert_equal "$(resolve_keep_months Month " " 1)" "1 2 3 4 5 6 7 8 9 10 11 12"
    assert_equal "$(resolve_keep_months year "01 7" 1)" "1 7"
}

@test "resolve_keep_months rejects invalid input" {
    run resolve_keep_months weekly "" 1
    assert_failure
    assert_output --partial "ERROR: KEEP_BOUNDARY must be none, month or year"

    run resolve_keep_months none "1 13" 1
    assert_failure
    assert_output --partial "ERROR: KEEP_MONTHS must list months 1-12"

    run resolve_keep_months year "" 0
    assert_failure
    assert_output --partial "ERROR: KEEP_YEARS must be a positive integer"
}

@test "is_calendar_restart matches first days of the kept months and years" {
    run is_calendar_restart 19910101 "1" 1
    assert_success
    run is_calendar_restart 19910701 "1 7" 1
    assert_success
    run is_calendar_restart 20000101 "1" 5
    assert_success
    run is_calendar_restart 20010101 "1" 5
    assert_failure
    run is_calendar_restart 19910102 "1" 1
    assert_failure
    run is_calendar_restart 19910201 "1" 1
    assert_failure
    run is_calendar_restart 19910101 "" 1
    assert_failure
}

@test "delete_dated_restarts keeps month ends of NRT day restarts" {
    RESTART_DIR="${BATS_TMPDIR}/restarts_dated_months"
    for date in 19900101 19900102 19900131 19900201 19900202 19900228 19900301 19900302 19900303; do
        mkdir -p "${RESTART_DIR}/${date}_000000Z"
    done

    run delete_dated_restarts "${RESTART_DIR}" 12 2 19900101 1 month "$(resolve_keep_months month "" 1)" 1
    assert_success
    for date in 19900102 19900131 19900202 19900228; do
        assert [ ! -d "${RESTART_DIR}/${date}_000000Z" ]
    done
    for date in 19900101 19900201 19900301 19900302 19900303; do
        assert [ -d "${RESTART_DIR}/${date}_000000Z" ]
    done

    # A second pass keeps the same restarts
    run delete_dated_restarts "${RESTART_DIR}" 12 2 19900101 1 month "1 2 3 4 5 6 7 8 9 10 11 12" 1
    assert_success
    refute_output --partial "Deleting restart"

    rm -rf "${RESTART_DIR}"
}

@test "delete_dated_restarts keeps calendar year ends for a non-January start" {
    RESTART_DIR="${BATS_TMPDIR}/restarts_dated_years"
    for date in 19901001 19901101 19901201 19910101 19910201 19911001 19911101 19920101 19920201 19920301; do
        mkdir -p "${RESTART_DIR}/${date}_000000Z"
    done

    run delete_dated_restarts "${RESTART_DIR}" 12 1 19901001 1 month "1" 2
    assert_success
    # 19920101 (year divisible by 2), 19901001 and 19911001 (KEEP_EVERY), 19920301 (KEEP_LAST)
    for date in 19901001 19911001 19920101 19920301; do
        assert [ -d "${RESTART_DIR}/${date}_000000Z" ]
    done
    for date in 19901101 19901201 19910101 19910201 19911101 19920201; do
        assert [ ! -d "${RESTART_DIR}/${date}_000000Z" ]
    done

    rm -rf "${RESTART_DIR}"
}

@test "delete_restarts keeps calendar half-years for IFS-NEMO numbered dirs" {
    RESTART_DIR="${BATS_TMPDIR}/restarts_numbered_nemo"
    # IFS-NEMO dir n starts chunk n: dir 4 = 19900401, dir 7 = 19900701, dir 13 = 19910101
    for dir in $(seq 1 14); do
        mkdir -p "${RESTART_DIR}/${dir}"
    done

    run delete_restarts "${RESTART_DIR}" 12 1 "1 7" 1 19900101 1 month 1
    assert_success
    for dir in 1 7 13 14; do
        assert [ -d "${RESTART_DIR}/${dir}" ]
    done
    for dir in 2 4 6 8 12; do
        assert [ ! -d "${RESTART_DIR}/${dir}" ]
    done

    rm -rf "${RESTART_DIR}"
}

@test "delete_restarts with calendar months fails for an unsupported chunk unit" {
    RESTART_DIR="${BATS_TMPDIR}/restarts_numbered_hour"
    mkdir -p "${RESTART_DIR}/1" "${RESTART_DIR}/2"

    run delete_restarts "${RESTART_DIR}" 12 1 "1" 1 19900101 6 hour 1
    assert_failure
    assert_output --partial "ERROR: unsupported chunk size '6 hour'"
    assert [ -d "${RESTART_DIR}/2" ]

    rm -rf "${RESTART_DIR}"
}
