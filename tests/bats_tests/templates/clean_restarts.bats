# Tests for templates/clean_restarts.sh

git() {
    echo 'Running git'
    true
}

setup() {
    bats_load_library bats-support
    bats_load_library bats-assert

    # get the containing directory of this file
    # use $BATS_TEST_FILENAME instead of ${BASH_SOURCE[0]} or $0,
    # as those will point to the bats executable's location or the preprocessed file respectively
    DIR="$( cd "$( dirname "$BATS_TEST_FILENAME" )" >/dev/null 2>&1 && pwd )"
    PROJECT_DIR="${DIR}/../../../"

    export ROOTDIR="${BATS_TMPDIR}/"
    export PROJDEST="test/bat"

    # Copy the workflow project into ${BATS_TMPDIR}/proj/workflow,
    # imitating what `autosubmit create|refresh` do -- as this is
    # expected by the `local_setup.sh` template script.
    mkdir -pv "${ROOTDIR}/proj/${PROJDEST}"

    # cp is slow! https://basila.medium.com/fastest-way-to-copy-a-directory-in-linux-40611d2c5aa4
    # cp -r "${PROJECT_DIR}/." "${ROOTDIR}/proj/${PROJDEST}"
    git config --global --add safe.directory /code
    pushd "${PROJECT_DIR}/"
    # TODO: Why this is not working?
    #       local tar_exclude_submodules="$(git config --file .gitmodules --get-regexp path | awk '{ print $2 }' | xargs -I{} echo "--exclude={}" | paste -s -d' ')"
    local tar_exclude_submodules="--exclude=gsv_interface --exclude=one_pass --exclude=urban --exclude=energy_indicators --exclude=obsall --exclude=icon-mpim --exclude=ifs-fesom --exclude=dvc-cache-de340 --exclude=ifs-nemo --exclude=mhm --exclude=wildfires_wise --exclude=wildfires_fwi --exclude=hydromet --exclude=wildfires_spitfire --exclude=mrm --exclude=aqua"
    # TODO: Use exclude-vcs when we upgrade the tar version used in Docker
    #       local tar_exclude="--exclude-vcs --exclude-vcs-ignores ${tar_exclude_submodules}"
    local tar_exclude="--exclude=.git --exclude=docs/build ${tar_exclude_submodules}"
    eval "tar ${tar_exclude} -cf - ." | (cd "${ROOTDIR}/proj/${PROJDEST}"; tar xvf -)
    popd

    export CURRENT_ARCH="arch"
    export EXPID="expid"
    export HPC_PROJECT="project_dir"
    export HPCROOTDIR="${ROOTDIR}"
    export KEEP_EVERY=12
    export KEEP_LAST=3
    export START_DATE="19900101"
    export MEMBER="fc0"
    export LIBDIR="${ROOTDIR}/proj/${PROJDEST}/lib"

    RESTART_DIR="${ROOTDIR}/restarts/${START_DATE}/${MEMBER}"
    mkdir -p "$RESTART_DIR"

    export EXPVER="t0zz"
    export MODEL_NAME="ifs-nemo"
    export CHUNKSIZE=1
    export CHUNKSIZEUNIT="month"
    export KEEP_BOUNDARY="none"
    # " " for "not set": "" would fall back to the placeholder default
    export KEEP_MONTHS=" "
    export KEEP_YEARS=1

    RESTART_BACKUP_PATH="${ROOTDIR}/restart_backups/${START_DATE}/${MEMBER}"
    mkdir -p "$RESTART_BACKUP_PATH"

}

run_clean_restarts() {
    run source "${ROOTDIR}/proj/${PROJDEST}/templates/clean_restarts.sh" "${HPC_PROJECT}" "${HPCROOTDIR}" "${EXPID}" "${CURRENT_ARCH}" "${CHUNK}" "${KEEP_EVERY}" "${KEEP_LAST}" "${START_DATE}" "${MEMBER}" "${LIBDIR}" "${EXPVER}" "${MODEL_NAME}" "${CHUNKSIZE}" "${CHUNKSIZEUNIT}" "${KEEP_BOUNDARY}" "${KEEP_MONTHS}" "${KEEP_YEARS}"
}

@test "clean_restarts 1 chunk" {
    export CHUNK=1
    mkdir -p "$RESTART_DIR/1"
    run_clean_restarts
    assert_success "Not enough restarts to delete anything."
}

@test "clean_restarts 5 chunks" {
    export CHUNK=1
    RESTARTS="1 2 3 4 5"

    for dir in $RESTARTS; do
        mkdir -p "$RESTART_DIR/$dir"
    done

    run_clean_restarts
    assert_output --partial "Deleting restart ${RESTART_DIR}/2."

    rm -rf "${RESTART_DIR}"
    rm -rf "${RESTART_BACKUP_PATH}"
}

@test "clean_restarts IFS-FESOM dated restarts" {
    export CHUNK=1
    for date in 19900101 19900201 19900301 19900401 19900501; do
        mkdir -p "$RESTART_DIR/${date}_000000Z"
    done

    MODEL_NAME="ifs-fesom"
    run_clean_restarts
    assert_success
    assert_output --partial "Deleting restart ${RESTART_DIR}/19900201_000000Z."
    assert [ -d "$RESTART_DIR/19900101_000000Z" ]
    assert [ -d "$RESTART_DIR/19900301_000000Z" ]

    rm -rf "${RESTART_DIR}"
    rm -rf "${RESTART_BACKUP_PATH}"
}

@test "clean_restarts IFS-FESOM NRT keeps month ends" {
    export CHUNK=1
    for date in 19900101 19900102 19900131 19900201 19900202 19900301 19900302 19900303 19900304; do
        mkdir -p "$RESTART_DIR/${date}_000000Z"
    done

    MODEL_NAME="ifs-fesom"
    KEEP_BOUNDARY="month"
    run_clean_restarts
    assert_success
    for date in 19900102 19900131 19900202; do
        assert [ ! -d "$RESTART_DIR/${date}_000000Z" ]
    done
    for date in 19900101 19900201 19900301 19900302 19900303 19900304; do
        assert [ -d "$RESTART_DIR/${date}_000000Z" ]
    done

    rm -rf "${RESTART_DIR}"
    rm -rf "${RESTART_BACKUP_PATH}"
}

@test "clean_restarts ICON keeps year ends" {
    export CHUNK=1
    # ICON dir n holds the restart written by chunk n: dir 12 = 19910101, dir 13 = 19910201
    for dir in $(seq 1 16); do
        mkdir -p "$RESTART_DIR/$dir"
    done

    MODEL_NAME="icon"
    KEEP_BOUNDARY="year"
    run_clean_restarts
    assert_success
    for dir in 1 12 14 15 16; do
        assert [ -d "$RESTART_DIR/$dir" ]
    done
    for dir in 2 11 13; do
        assert [ ! -d "$RESTART_DIR/$dir" ]
    done

    rm -rf "${RESTART_DIR}"
    rm -rf "${RESTART_BACKUP_PATH}"
}

@test "clean_restarts ICON KEEP_EVERY counts the chunks each dir holds" {
    export CHUNK=1
    # dirs 12 and 24 hold the restarts after 12 and 24 chunks, as BACKUP copies them
    for dir in $(seq 1 30); do
        mkdir -p "$RESTART_DIR/$dir"
    done

    MODEL_NAME="icon"
    run_clean_restarts
    assert_success
    for dir in 1 12 24 28 29 30; do
        assert [ -d "$RESTART_DIR/$dir" ]
    done
    for dir in 2 13 25 27; do
        assert [ ! -d "$RESTART_DIR/$dir" ]
    done

    rm -rf "${RESTART_DIR}"
    rm -rf "${RESTART_BACKUP_PATH}"
}

@test "clean_restarts fails on an invalid KEEP_BOUNDARY" {
    export CHUNK=1
    mkdir -p "$RESTART_DIR/1" "$RESTART_DIR/2"

    KEEP_BOUNDARY="weekly"
    run_clean_restarts
    assert_failure
    assert_output --partial "ERROR: KEEP_BOUNDARY must be none, month or year"
    assert [ -d "$RESTART_DIR/2" ]

    rm -rf "${RESTART_DIR}"
    rm -rf "${RESTART_BACKUP_PATH}"
}
