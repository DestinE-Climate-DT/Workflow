# Tests for common/utils/sim_utils.sh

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
    source "${DIR}/../../../../lib/common/utils/sim_utils.sh"

    export HPCROOTDIR=${DIR}
    export RAPS_HOST_CPU="raps_host_cpu"
    export RAPS_HOST_GPU="raps_host_gpu"
    export SIM_START_DATE=19900101
    export CHUNK_END_IN_DAYS=31
    export CHUNK=1
    export ATM_MODEL="ifs"
    export MEMBER=1
    export RUNDIR_PATH="${HPCROOTDIR}/rundir/${SIM_START_DATE}/${MEMBER}"
}

## load_variables_ifs
@test "load_variables_ifs exported values" {
    assert [ -z "${nodes}" ]
    assert [ -z "${mpi}" ]
    assert [ -z "${omp}" ]
    assert [ -z "${jobid}" ]
    assert [ -z "${jobname}" ]
    SLURM_JOB_NUM_NODES="1"
    SLURM_NPROCS="2"
    SLURM_CPUS_PER_TASK="3"
    SLURM_JOB_ID="4"
    SLURM_JOB_NAME="job.4"
    load_variables_ifs
    assert_equal "${nodes}" "1"
    assert_equal "${mpi}" "2"
    assert_equal "${omp}" "3"
    assert_equal "${jobid}" "4"
    assert_equal "${jobname}" "job.4"
}

@test load_experiment_ifs {
    export IFS_EXPVER="123"
    export label="test"
    export GTYPE="gtype_test"
    export RESOL="resol_test"
    export levels="456"
    export CHUNKSIZEUNIT="month"

    run load_experiment_ifs
    assert_success
}

@test "load_experiment_ifs explicit chunk end date accumulates fclen across splits and chunks" {
    # When the optional second argument (this_chunk_end_date) is given, fclen counts
    # days from the fixed base date IFS_START_DATE to that end date, so it
    # accumulates across all splits and chunks (d1, d2, ... d31, d32, ...). Used by
    # NRT day-splits but not tied to NRT. Call the function directly (not via run)
    # so the exported fclen is visible to the assertions.
    export IFS_START_DATE="19900101"

    load_experiment_ifs "${SIM_START_DATE}" "19900102" # day 1
    assert_equal "${fclen}" "d1"

    load_experiment_ifs "${SIM_START_DATE}" "19900201" # day 31
    assert_equal "${fclen}" "d31"

    load_experiment_ifs "${SIM_START_DATE}" "19900202" # day 32
    assert_equal "${fclen}" "d32"
}

@test "get_host_for_raps cpu" {
    PU="cpu"
    run get_host_for_raps ${PU} ${RAPS_HOST_CPU} ${RAPS_HOST_GPU}

    assert_success
    assert_equal "$output" ${RAPS_HOST_CPU}
}

@test "get_host_for_raps gpu" {
    PU="gpu"
    run get_host_for_raps ${PU} ${RAPS_HOST_CPU} ${RAPS_HOST_GPU}

    assert_success
    assert_equal "$output" ${RAPS_HOST_GPU}
}

@test "get_host_for_raps unknown PU" {
    PU="unknown"
    run get_host_for_raps ${PU} ${RAPS_HOST_CPU} ${RAPS_HOST_GPU}

    assert_failure
    assert_output --partial "ERROR: Unknown PU=unknown in /usr/local/libexec/bats-core/bats-exec-test::get_host_for_raps"
}

@test "check_rundir_name no previous rundir" {
    export runlength=1
    export jobname="test_job"
    export jobid="test"
    output=$(check_rundir_name)
    expected_output="Rundir variable is empty. No previous rundir found. "
    assert_output "$expected_output"
}

@test "check_rundir_name with previous rundir" {
    export runlength=1
    export SLURM_JOB_NAME="test_job"
    export SLURM_JOB_ID="test"
    export MODEL_NAME="ifs-nemo"

    TOTAL_RETRIALS=1
    test_rundir="${RUNDIR_PATH}/h$(($runlength * 24))*${SLURM_JOB_NAME}-${SLURM_JOB_ID}"
    mkdir -pv "$test_rundir" >/dev/null 2>&1

    run check_rundir_name
    assert_output --partial "Previous rundir found. This is a retrial inside a wrapper"
    assert_output --partial "The previous rundir was: ${test_rundir}"
    assert_output --partial "Found the 1 attempt to run this chunk inside the wrapper"
    assert_output --partial "The previous rundir: ${test_rundir} has been renamed"
    assert_output --partial "It can be found in: ${test_rundir}.0"

    rm -rf "${HPCROOTDIR}/rundir"
}

@test "check_rundir_name with 2 previous rundirs" {
    export runlength=1
    export SLURM_JOB_NAME="test_job"
    export SLURM_JOB_ID="test"
    export MODEL_NAME="ifs-nemo"

    TOTAL_RETRIALS=2
    test_rundir="${RUNDIR_PATH}/h$(($runlength * 24))*${SLURM_JOB_NAME}-${SLURM_JOB_ID}"
    mkdir -pv "$test_rundir" >/dev/null 2>&1
    mkdir -pv "$test_rundir.1" >/dev/null 2>&1

    run check_rundir_name
    assert_output --partial "Previous rundir found. This is a retrial inside a wrapper"
    assert_output --partial "The previous rundir was: ${test_rundir}"
    assert_output --partial "Found the 2 attempt to run this chunk inside the wrapper"
    assert_output --partial "The previous rundir: ${test_rundir} has been renamed"
    assert_output --partial "It can be found in: ${test_rundir}.2"

    rm -rf "${HPCROOTDIR}/rundir"
}

@test restarts_moving {
    # Note: This test only validates common IFS atmospheric restart files.
    # The NEMO files are covered by the next test.
    export PRE_RESTART_DIR="${DIR}/test_restarts"
    export IFS_START_DATE="19900101"
    export runlength="31"
    export MODEL_NAME="ifs-nemo"  # Required but not tested model-specifically

    formatted_days=$(printf "%06d" "$runlength")0000
    formatted_days_1=000030
    SDATE_LONG=${IFS_START_DATE}000000
    mkdir -p "${PRE_RESTART_DIR}/${CHUNK}"

    # make some test files to be moved (common IFS restart files only)
    test_files=(
      "LAW${SDATE_LONG}_${formatted_days_1}"
      "srf${formatted_days}"
      "BLS"${SDATE_LONG}_"${formatted_days_1}"
    )
    cd ${PRE_RESTART_DIR}/${CHUNK}
    for file in "${test_files[@]}"; do
      touch $file
    done

    run restarts_moving
    assert_success

    # check that the files were moved into the correct directory
    cd "/${PRE_RESTART_DIR}/$((CHUNK + 1))"
    for file in "${test_files[@]}"; do
      if [[ ! -f "$file" ]]; then
        echo "Missing expected file: $file"
        return 1
      fi
    done

    # clean up
    rm -rf ${PRE_RESTART_DIR}
}

@test "restarts_moving moves IFS-NEMO restarts to the next chunk and restores backups" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_restarts_nemo"
    export RESTART_DIR="${PRE_RESTART_DIR}/current"
    export IFS_START_DATE="19900101"
    export runlength="31"
    export MODEL_NAME="ifs-nemo"
    export EXPVER="t0zz"
    export END_DATE="19900201"
    export CHUNK_START_DATE="19900101"
    export CHUNK=1

    local src="${PRE_RESTART_DIR}/1"
    mkdir -p "${src}"
    ln -sfn 1 "${PRE_RESTART_DIR}/current"
    touch "${src}/LAW19900101000000_000030" "${src}/srf0000310000" "${src}/BLS19900101000000_000030"
    touch "${src}/waminfo" "${src}/rcf" "${src}/rcf-backup" "${src}/waminfo-backup"
    touch "${src}/t0zz_19900201_restart.nc" "${src}/nemorcf.19900201_000000"
    touch "${src}/nemorcf-backup" "${src}/nemorcf.19900101-backup"
    echo "${PRE_RESTART_DIR}/1/t0zz_19900201" >"${src}/nemorcf"

    run restarts_moving
    assert_success

    local dst="${PRE_RESTART_DIR}/2"
    for file in LAW19900101000000_000030 srf0000310000 BLS19900101000000_000030 waminfo rcf \
        t0zz_19900201_restart.nc nemorcf nemorcf.19900201_000000; do
        assert [ -f "${dst}/${file}" ]
    done
    assert_equal "$(cat "${dst}/nemorcf")" "${PRE_RESTART_DIR}/2/t0zz_19900201"
    for file in rcf waminfo nemorcf nemorcf.19900101_000000; do
        assert [ -f "${src}/${file}" ]
    done
    assert [ ! -e "${PRE_RESTART_DIR}/current" ]

    rm -rf "${PRE_RESTART_DIR}"
}

@test "get_restart_from_flag_fesom is empty on a cold start" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_cold"
    export RESTARTED_RUN="false"
    export CHUNK=1
    mkdir -p "${PRE_RESTART_DIR}/work_restart"

    run get_restart_from_flag_fesom
    assert_success
    assert_output ""

    rm -rf "${PRE_RESTART_DIR}"
}

@test "get_restart_from_flag_fesom fails a cold start over existing restart dirs" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_cold_stale"
    export RESTARTED_RUN="false"
    export CHUNK=1
    mkdir -p "${PRE_RESTART_DIR}/19900201_000000Z"

    run get_restart_from_flag_fesom
    assert_failure
    assert_output --partial "ERROR: cold start, but ${PRE_RESTART_DIR} already holds restart dirs"
    assert_output --partial "${PRE_RESTART_DIR}/19900201_000000Z"
    assert [ -d "${PRE_RESTART_DIR}/19900201_000000Z" ]

    rm -rf "${PRE_RESTART_DIR}"
}

@test "get_restart_from_flag_fesom fails an NRT cold start over an older-layout chunk dir" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_cold_old_layout"
    export RESTARTED_RUN="false"
    export NRT="True"
    export CHUNK=1
    export SPLIT=1
    mkdir -p "${PRE_RESTART_DIR}/2"

    run get_restart_from_flag_fesom
    assert_failure
    assert_output --partial "${PRE_RESTART_DIR}/2"

    rm -rf "${PRE_RESTART_DIR}"
}

@test "get_restart_from_flag_fesom restarts a chunk from its start date" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_chunk"
    export RESTARTED_RUN="false"
    export CHUNK=2
    export CHUNK_START_DATE="19900201"

    run get_restart_from_flag_fesom
    assert_success
    assert_output "--restart-from=19900201_000000Z"
}

@test "get_restart_from_flag_fesom restarts chunk 1 of a restarted run" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_restarted"
    export RESTARTED_RUN="true"
    export CHUNK=1
    export CHUNK_START_DATE="19910101"
    mkdir -p "${PRE_RESTART_DIR}/19910101_000000Z"

    run get_restart_from_flag_fesom
    assert_success
    assert_output "--restart-from=19910101_000000Z"

    rm -rf "${PRE_RESTART_DIR}"
}

@test "get_restart_from_flag_fesom restarts an NRT split from the split start date" {
    export PRE_RESTART_DIR="${BATS_TMPDIR}/test_fesom_nrt"
    export RESTARTED_RUN="false"
    export NRT="True"
    export CHUNK=1
    export SPLIT=2
    export CHUNK_START_DATE="19900101"
    export SPLIT_START_DATE="19900102"

    run get_restart_from_flag_fesom
    assert_success
    assert_output "--restart-from=19900102_000000Z"
}

@test iso8601_to_seconds {
    export duration="2D"
    run iso8601_to_seconds ${duration}
    assert_output "172800"

    export duration="2D5H3S"
    run iso8601_to_seconds ${duration}
    assert_output "190803"
}
