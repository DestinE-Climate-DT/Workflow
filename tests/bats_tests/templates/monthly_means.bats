# Tests for templates/monthly_means.sh

## setup

load_singularity() {
    true
}

singularity() {
    echo "singularity $*"
}

setup() {
    bats_load_library bats-support
    bats_load_library bats-assert

    DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" >/dev/null 2>&1 && pwd)"
    PROJECT_DIR="${DIR}/../../.."

    export HPCROOTDIR="${BATS_TEST_TMPDIR}"
    export CURRENT_ARCH="LUMI"
    export LIBDIR="${PROJECT_DIR}/lib"
    export SCRIPTDIR="/runscripts"
    export FDB_HOME="${BATS_TEST_TMPDIR}/fdb"
    mkdir -p "${FDB_HOME}"
    export HPC_CONTAINER_DIR="/containers"
    export GSV_VERSION="2.13.2"
    export CLASS="d1"
    export DATASET="climate-dt"
    export ACTIVITY="story-nudging"
    export EXPERIMENT="hist"
    export GENERATION="2"
    export MODEL="ifs-fesom"
    export EXPVER="t0zz"
    export MEMBER="fc1"
    export MEMBER_LIST="fc0 fc1"
    export SCRATCH_DIR="${BATS_TEST_TMPDIR}/scratch"
    export HPC_PROJECT_ROOT="${BATS_TEST_TMPDIR}/projects"
    export LOCAL_DIR="${BATS_TEST_TMPDIR}/local"
}

_run_monthly_means() {
    # $1 split start, $2 split end
    run source "${PROJECT_DIR}/templates/monthly_means.sh" "${HPCROOTDIR}" "${CURRENT_ARCH}" "${LIBDIR}" \
        "${SCRIPTDIR}" "${FDB_HOME}" "${HPC_CONTAINER_DIR}" "${GSV_VERSION}" "${CLASS}" "${DATASET}" \
        "${ACTIVITY}" "${EXPERIMENT}" "${GENERATION}" "${MODEL}" "${EXPVER}" "${MEMBER}" "${MEMBER_LIST}" \
        "$1" "$2" "${SCRATCH_DIR}" "${HPC_PROJECT_ROOT}" "${LOCAL_DIR}"
}

@test "monthly_means recomputes the month on its last day" {
    _run_monthly_means 20210131 20210201
    assert_success
    assert_line --regexp "^singularity exec .*monthly_means.py .*--realization 2 --expver t0zz --year 2021 --month 1 "
}

@test "monthly_means does nothing inside the month" {
    _run_monthly_means 20210115 20210116
    assert_success
    refute_line --regexp "^singularity exec"
}
