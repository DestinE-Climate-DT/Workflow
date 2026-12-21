# Tests for common/utils/remote_setup_utils.sh

## setup

setup() {
	bats_load_library bats-support
	bats_load_library bats-assert

	# get the containing directory of this file
	# use $BATS_TEST_FILENAME instead of ${BASH_SOURCE[0]} or $0,
	# as those will point to the bats executable's location or the preprocessed file respectively
	DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" >/dev/null 2>&1 && pwd)"
	# source file under test
	source "${DIR}/../../../../lib/common/utils/remote_setup_utils.sh"

}

@test "by default post_compilation_ifs-nemo returns true" {
    run post_compilation_ifs-nemo
    assert_success "true"
}

@test "by default post_compilation_icon returns true" {
    run post_compilation_icon
    assert_success "true"
}

@test "by default post_compilation_nemo returns true" {
    run post_compilation_nemo
    assert_success "true"
}

@test generate_nemo_env_file {
	ARCH_NAME="test_arch"
	mkdir -p "arch"
	NEMO_NETCDF_FORTRAN_PATH="fortran_path"
	NEMO_XIOS_PATH="xios_path"
	NEMO_CPP="nemo_cpp"
	NEMO_CC="nemo_cc"
	NEMO_FC="nemo_fc"
	NEMO_FCFLAGS="nemo_fcflags"
	FCFLAGS="fc_flags"
	FC="fc"
	NEMO_LDFLAGS="nemo_ldflags"
	NEMO_FPPFLAGS="nemo_fppflags"

	run generate_nemo_env_file
	cat > expected_output.txt <<EOF
%NCDF_INC            -Ifortran_path/include
%NCDF_LIB            -Lfortran_path/lib -L/lib -L/lib -lhdf5 -lhdf5_hl -lnetcdf -lnetcdff
%XIOS_INC            -Ixios_path/inc
%XIOS_LIB            -Lxios_path/lib -lxios -lstdc++
%CPP                 nemo_cpp
%CC                  nemo_cc
%FC                  nemo_fc
%FCFLAGS             nemo_fcflags
%FFLAGS              %FCFLAGS
%LD                  %FC
%LDFLAGS             nemo_ldflags
%FPPFLAGS            nemo_fppflags
%AR                  ar
%ARFLAGS             rs
%MK                  gmake
%USER_INC            %NCDF_INC %XIOS_INC
%USER_LIB            %NCDF_LIB %XIOS_LIB
EOF

	diff arch/arch-$ARCH_NAME.fcm expected_output.txt
	assert_success

	rm -rf "arch"
	rm expected_output.txt
}

@test "get_arch_compilation_flags returns the compilation flags in CPU case" {
	PU="cpu"
	ARCH_CPU="cpu/default"
	ARCH_GPU="gpu/default"
	ADDITIONAL_COMPILATION_FLAGS_CPU="--cpu-flag"
	ADDITIONAL_COMPILATION_FLAGS_GPU="--gpu-flag"
	get_arch_compilation_flags $PU $ARCH_CPU $ARCH_GPU $ADDITIONAL_COMPILATION_FLAGS_CPU $ADDITIONAL_COMPILATION_FLAGS_GPU
	assert_equal "${add_flags}" "${ADDITIONAL_COMPILATION_FLAGS_CPU}"
	assert_equal "${arch}" "${ARCH_CPU}"
}

@test "get_arch_compilation_flags returns the compilation flags in GPU case" {
	PU="gpu"
	ARCH_CPU="cpu/default"
	ARCH_GPU="gpu/default"
	ADDITIONAL_COMPILATION_FLAGS_CPU="--cpu-flag"
	ADDITIONAL_COMPILATION_FLAGS_GPU="--gpu-flag"
	get_arch_compilation_flags $PU $ARCH_CPU $ARCH_GPU $ADDITIONAL_COMPILATION_FLAGS_CPU $ADDITIONAL_COMPILATION_FLAGS_GPU
	assert_equal "${add_flags}" "${ADDITIONAL_COMPILATION_FLAGS_GPU}"
	assert_equal "${arch}" "${ARCH_GPU}"
}

## install_aqua

# Stand-in for `singularity exec`: drops the container flags and runs the inner
# script locally with the environment the real call would inject.
#
# `env -i` mirrors --cleanenv, so the inner shell sees only what was passed with
# --env, plus a PATH to reach the stubs. That is also what keeps this runnable
# under kcov: kcov traces bash through PS4/BASH_ENV, which reference BASH_SOURCE,
# and the inner script's `set -u` aborts on it in a `bash -c` shell.
singularity() {
	local envs=() script=""
	while [[ $# -gt 0 ]]; do
		case "$1" in
		--env)
			envs+=("$2")
			shift 2
			;;
		-c)
			script="$2"
			shift 2
			;;
		*)
			shift
			;;
		esac
	done
	env -i PATH="${PATH}" "${envs[@]}" bash -c "${script}"
}

# Stubs for the two commands the inner script calls. Only catgen has a side
# effect: it writes the entry under the exp key it was configured with, which is
# the experiment name and never the expver. python3 just records its arguments,
# so the assertions can tell which entry install_aqua asked it to patch --
# update_aqua_config.py itself is covered by the Python tests.
write_command_stubs() {
	cat >"${STUB_BIN}/aqua" <<-'STUB'
		#!/bin/bash
		[ "$1" = "catgen" ] || exit 0
		touch "${HPCROOTDIR}/catgen_called.flag"
		ENTRY_DIR="${HPCROOTDIR}/catalog/catalogs/${CATALOG_NAME}/catalog/${MODEL_AND_RES}"
		mkdir -p "${ENTRY_DIR}"
		echo "sources: {}" >"${ENTRY_DIR}/${EXPERIMENT_NAME}.yaml"
	STUB

	cat >"${STUB_BIN}/python3" <<-'STUB'
		#!/bin/bash
		echo "$@" >>"${HPCROOTDIR}/python3_calls.log"
	STUB

	chmod +x "${STUB_BIN}/aqua" "${STUB_BIN}/python3"
}

# An operational-style run: the expver is pinned to 0001 while the catalog entry
# still carries the experiment name.
setup_install_aqua() {
	export HPCROOTDIR="${BATS_TEST_TMPDIR}/hpcroot"
	export STUB_BIN="${BATS_TEST_TMPDIR}/bin"
	mkdir -p "${HPCROOTDIR}" "${STUB_BIN}"
	PATH="${STUB_BIN}:${PATH}"

	write_command_stubs

	export AQUA="/app/AQUA"
	export AQUA_CONTAINER="${BATS_TEST_TMPDIR}/aqua.sif"
	export AQUA_REGENCAT="False"
	export AQUA_START_DATE="19900101"
	export CATALOG_NAME="climatedt-gen2"
	export DATA_PORTFOLIO="full"
	export EXPID="a000"
	export EXPVER="0001"
	export HPCARCH_short="MN5"
	export MODEL_NAME_UPPER="IFS-NEMO"
	export PROJDEST="proj"
	export SIM_START_DATE="19900101"

	ENTRY_DIR="${HPCROOTDIR}/catalog/catalogs/${CATALOG_NAME}/catalog/IFS-NEMO-5km"
}

# install_aqua arguments, with the realizations and experiment name last.
run_install_aqua() {
	install_aqua "${BATS_TEST_TMPDIR}/.aqua" "False" "" "ifs-nemo" "production" "" \
		"5km" "$1" "$2"
}

@test "install_aqua patches the entry catgen wrote, not one named after the expver" {
	setup_install_aqua

	run_install_aqua "6 7" "a000"

	[ -f "${ENTRY_DIR}/a000.yaml" ]
	run cat "${HPCROOTDIR}/python3_calls.log"
	assert_output --partial "update-realizations"
	assert_output --partial "--catalog_file ${ENTRY_DIR}/a000.yaml"
	assert_output --partial "--realizations 6 7"
}

@test "install_aqua leaves an existing entry alone when REGENERATE_CATALOGS is false" {
	setup_install_aqua

	mkdir -p "${ENTRY_DIR}"
	echo "sources: {}" >"${ENTRY_DIR}/a000.yaml"

	run_install_aqua "6 7" "a000"

	[ ! -f "${HPCROOTDIR}/catgen_called.flag" ]
}

## fixtures

setup_test_env() {
	TEST_DIR="${BATS_TEST_TMPDIR}/stage-test"

	rm -rf -- "${TEST_DIR}"
	mkdir -p "${TEST_DIR}"
}

setup_git_test_env() {
	setup_test_env

	command -v git >/dev/null 2>&1 || {
		skip "git is not available"
	}

	export GIT_CONFIG_GLOBAL="${TEST_DIR}/gitconfig"
	export GIT_CONFIG_NOSYSTEM=1

	git config --global user.name "Bats Test"
	git config --global user.email "bats@example.com"
	git config --global protocol.file.allow always
}

create_repo() {
	local repo="$1"

	mkdir -p "${repo}"
	git -C "${repo}" init -q

	echo "initial" >"${repo}/file.txt"

	git -C "${repo}" add file.txt
	git -C "${repo}" commit -qm "Initial commit"
}

add_commit() {
	local repo="$1"
	local value="$2"

	echo "${value}" >>"${repo}/file.txt"

	git -C "${repo}" add file.txt
	git -C "${repo}" commit -qm "${value}"
}

setup_plain_model_fixture() {
	setup_test_env

	export MODEL_NAME="${TEST_DIR}/model"
	export INSTALL_DIR="${TEST_DIR}/install"

	mkdir -p "${MODEL_NAME}"
	echo "source" >"${MODEL_NAME}/source.txt"
}

setup_submodule_fixture() {
	setup_git_test_env

	create_repo "${TEST_DIR}/origin"
	add_commit "${TEST_DIR}/origin" "second"
	add_commit "${TEST_DIR}/origin" "third"

	mkdir -p "${TEST_DIR}/parent"
	git -C "${TEST_DIR}/parent" init -q

	git -C "${TEST_DIR}/parent" \
		submodule add -q \
		"${TEST_DIR}/origin" model

	git -C "${TEST_DIR}/parent" \
		commit -qm "Add model"

	export MODEL_NAME="${TEST_DIR}/parent/model"
	export INSTALL_DIR="${TEST_DIR}/install"
}

setup_nested_submodule_fixture() {
	setup_git_test_env

	create_repo "${TEST_DIR}/nested-origin"
	add_commit "${TEST_DIR}/nested-origin" "nested second"
	add_commit "${TEST_DIR}/nested-origin" "nested third"

	create_repo "${TEST_DIR}/outer-origin"

	git -C "${TEST_DIR}/outer-origin" \
		submodule add -q \
		"${TEST_DIR}/nested-origin" externals/nested

	git -C "${TEST_DIR}/outer-origin" \
		commit -qm "Add nested submodule"

	mkdir -p "${TEST_DIR}/parent"
	git -C "${TEST_DIR}/parent" init -q

	git -C "${TEST_DIR}/parent" \
		submodule add -q \
		"${TEST_DIR}/outer-origin" model

	git -C "${TEST_DIR}/parent" \
		commit -qm "Add model"

	git -C "${TEST_DIR}/parent" \
		submodule update --init --recursive -q

	export MODEL_NAME="${TEST_DIR}/parent/model"
	export INSTALL_DIR="${TEST_DIR}/install"
}

setup_deep_nested_submodule_fixture() {
	setup_git_test_env

	create_repo "${TEST_DIR}/deep-origin"
	add_commit "${TEST_DIR}/deep-origin" "deep second"

	create_repo "${TEST_DIR}/middle-origin"

	git -C "${TEST_DIR}/middle-origin" \
		submodule add -q \
		"${TEST_DIR}/deep-origin" deps/deep

	git -C "${TEST_DIR}/middle-origin" \
		commit -qm "Add deep submodule"

	create_repo "${TEST_DIR}/outer-origin"

	git -C "${TEST_DIR}/outer-origin" \
		submodule add -q \
		"${TEST_DIR}/middle-origin" deps/middle

	git -C "${TEST_DIR}/outer-origin" \
		commit -qm "Add middle submodule"

	mkdir -p "${TEST_DIR}/parent"
	git -C "${TEST_DIR}/parent" init -q

	git -C "${TEST_DIR}/parent" \
		submodule add -q \
		"${TEST_DIR}/outer-origin" model

	git -C "${TEST_DIR}/parent" \
		commit -qm "Add model"

	git -C "${TEST_DIR}/parent" \
		submodule update --init --recursive -q

	export MODEL_NAME="${TEST_DIR}/parent/model"
	export INSTALL_DIR="${TEST_DIR}/install"
}

setup_multiple_submodule_fixture() {
	setup_git_test_env

	create_repo "${TEST_DIR}/origin-a"
	create_repo "${TEST_DIR}/origin-b"

	add_commit "${TEST_DIR}/origin-a" "a second"
	add_commit "${TEST_DIR}/origin-b" "b second"

	mkdir -p "${TEST_DIR}/parent/models"
	git -C "${TEST_DIR}/parent" init -q

	git -C "${TEST_DIR}/parent" \
		submodule add -q \
		"${TEST_DIR}/origin-a" models/model-a

	git -C "${TEST_DIR}/parent" \
		submodule add -q \
		"${TEST_DIR}/origin-b" models/model-b

	git -C "${TEST_DIR}/parent" \
		commit -qm "Add models"

	export MODEL_NAME="${TEST_DIR}/parent/models"
	export INSTALL_DIR="${TEST_DIR}/install"
}

## _validate_git_tree

@test "_validate_git_tree accepts valid repository" {
	setup_git_test_env

	create_repo "${TEST_DIR}/repo"

	run _validate_git_tree "${TEST_DIR}/repo"

	assert_success
}

@test "_validate_git_tree accepts directory without git repositories" {
	setup_test_env

	mkdir -p "${TEST_DIR}/plain"

	run _validate_git_tree "${TEST_DIR}/plain"

	assert_success
}

@test "_validate_git_tree rejects invalid git metadata" {
	setup_git_test_env

	mkdir -p "${TEST_DIR}/repo/.git"

	run _validate_git_tree "${TEST_DIR}/repo"

	assert_failure
	assert_output --partial "Invalid Git repository"
}

## _reroot_git_structure

@test "_reroot_git_structure re-roots outer submodule" {
	setup_submodule_fixture

	local stage="${TEST_DIR}/stage"
	local expected_head
	local expected_remote

	cp -a "${MODEL_NAME}" "${stage}"

	expected_head=$(git -C "${MODEL_NAME}" rev-parse HEAD)
	expected_remote=$(git -C "${MODEL_NAME}" remote get-url origin)

	[ -f "${stage}/.git" ]

	run _reroot_git_structure "${MODEL_NAME}" "${stage}"

	assert_success

	# Outermost submodule becomes standalone.
	[ -d "${stage}/.git" ]

	# Exact commit is preserved.
	[ "$(git -C "${stage}" rev-parse HEAD)" = "${expected_head}" ]

	# Repository is shallow.
	[ "$(git -C "${stage}" rev-parse --is-shallow-repository)" = "true" ]

	# Original remote is preserved.
	[ "$(git -C "${stage}" remote get-url origin)" = "${expected_remote}" ]

	run _validate_git_tree "${stage}"

	assert_success
}

@test "_reroot_git_structure re-roots nested submodule" {
	setup_nested_submodule_fixture

	local stage="${TEST_DIR}/stage"
	local outer_head
	local nested_head
	local pointer

	cp -a "${MODEL_NAME}" "${stage}"

	outer_head=$(git -C "${MODEL_NAME}" rev-parse HEAD)

	nested_head=$(
		git -C "${MODEL_NAME}/externals/nested" rev-parse HEAD
	)

	run _reroot_git_structure "${MODEL_NAME}" "${stage}"

	assert_success

	# Outermost repo becomes standalone.
	[ -d "${stage}/.git" ]

	# Nested repo remains a submodule pointer.
	[ -f "${stage}/externals/nested/.git" ]

	[ "$(git -C "${stage}" rev-parse HEAD)" = "${outer_head}" ]

	[ "$(git -C "${stage}/externals/nested" rev-parse HEAD)" = "${nested_head}" ]

	[ "$(git -C "${stage}" rev-parse --is-shallow-repository)" = "true" ]

	[ "$(git -C "${stage}/externals/nested" \
		rev-parse --is-shallow-repository)" = "true" ]

	pointer=$(cat "${stage}/externals/nested/.git")

	[[ "${pointer}" == gitdir:* ]]
	[[ "${pointer}" != *"${TEST_DIR}/parent"* ]]

	run _validate_git_tree "${stage}"

	assert_success
}

@test "_reroot_git_structure does not modify source repositories" {
	setup_nested_submodule_fixture

	local stage="${TEST_DIR}/stage"
	local outer_pointer
	local nested_pointer
	local outer_head
	local nested_head

	cp -a "${MODEL_NAME}" "${stage}"

	outer_pointer=$(cat "${MODEL_NAME}/.git")
	nested_pointer=$(cat "${MODEL_NAME}/externals/nested/.git")

	outer_head=$(git -C "${MODEL_NAME}" rev-parse HEAD)

	nested_head=$(
		git -C "${MODEL_NAME}/externals/nested" rev-parse HEAD
	)

	run _reroot_git_structure "${MODEL_NAME}" "${stage}"

	assert_success

	[ -f "${MODEL_NAME}/.git" ]
	[ -f "${MODEL_NAME}/externals/nested/.git" ]

	[ "$(cat "${MODEL_NAME}/.git")" = "${outer_pointer}" ]

	[ "$(cat "${MODEL_NAME}/externals/nested/.git")" = "${nested_pointer}" ]

	[ "$(git -C "${MODEL_NAME}" rev-parse HEAD)" = "${outer_head}" ]

	[ "$(git -C "${MODEL_NAME}/externals/nested" \
		rev-parse HEAD)" = "${nested_head}" ]
}

@test "_reroot_git_structure handles three levels of submodules" {
	setup_deep_nested_submodule_fixture

	local stage="${TEST_DIR}/stage"
	local outer_head
	local middle_head
	local deep_head

	cp -a "${MODEL_NAME}" "${stage}"

	outer_head=$(git -C "${MODEL_NAME}" rev-parse HEAD)

	middle_head=$(
		git -C "${MODEL_NAME}/deps/middle" rev-parse HEAD
	)

	deep_head=$(
		git -C "${MODEL_NAME}/deps/middle/deps/deep" rev-parse HEAD
	)

	run _reroot_git_structure "${MODEL_NAME}" "${stage}"

	assert_success

	[ -d "${stage}/.git" ]
	[ -f "${stage}/deps/middle/.git" ]
	[ -f "${stage}/deps/middle/deps/deep/.git" ]

	[ "$(git -C "${stage}" rev-parse HEAD)" = "${outer_head}" ]

	[ "$(git -C "${stage}/deps/middle" rev-parse HEAD)" = "${middle_head}" ]

	[ "$(git -C "${stage}/deps/middle/deps/deep" \
		rev-parse HEAD)" = "${deep_head}" ]

	[ "$(git -C "${stage}" \
		rev-parse --is-shallow-repository)" = "true" ]

	[ "$(git -C "${stage}/deps/middle" \
		rev-parse --is-shallow-repository)" = "true" ]

	[ "$(git -C "${stage}/deps/middle/deps/deep" \
		rev-parse --is-shallow-repository)" = "true" ]

	run _validate_git_tree "${stage}"

	assert_success
}

@test "_reroot_git_structure handles multiple outermost submodules" {
	setup_multiple_submodule_fixture

	local stage="${TEST_DIR}/stage"
	local head_a
	local head_b

	cp -a "${MODEL_NAME}" "${stage}"

	head_a=$(git -C "${MODEL_NAME}/model-a" rev-parse HEAD)
	head_b=$(git -C "${MODEL_NAME}/model-b" rev-parse HEAD)

	run _reroot_git_structure "${MODEL_NAME}" "${stage}"

	assert_success

	[ -d "${stage}/model-a/.git" ]
	[ -d "${stage}/model-b/.git" ]

	[ "$(git -C "${stage}/model-a" rev-parse HEAD)" = "${head_a}" ]
	[ "$(git -C "${stage}/model-b" rev-parse HEAD)" = "${head_b}" ]

	[ "$(git -C "${stage}/model-a" \
		rev-parse --is-shallow-repository)" = "true" ]

	[ "$(git -C "${stage}/model-b" \
		rev-parse --is-shallow-repository)" = "true" ]

	run _validate_git_tree "${stage}"

	assert_success
}

## stage_model_to_install_dir

@test "stage_model_to_install_dir stages plain model directory" {
	setup_plain_model_fixture

	run stage_model_to_install_dir

	assert_success

	[ -f "${INSTALL_DIR}/source.txt" ]

	run cat "${INSTALL_DIR}/source.txt"

	assert_success
	assert_output "source"
}

@test "stage_model_to_install_dir stages git model end-to-end" {
	setup_submodule_fixture

	local expected_head

	expected_head=$(git -C "${MODEL_NAME}" rev-parse HEAD)

	run stage_model_to_install_dir

	assert_success

	[ -d "${INSTALL_DIR}/.git" ]

	[ "$(git -C "${INSTALL_DIR}" rev-parse HEAD)" = "${expected_head}" ]

	[ "$(git -C "${INSTALL_DIR}" \
		rev-parse --is-shallow-repository)" = "true" ]

	run _validate_git_tree "${INSTALL_DIR}"

	assert_success
}

@test "stage_model_to_install_dir stages nested submodules end-to-end" {
	setup_nested_submodule_fixture

	local outer_head
	local nested_head

	outer_head=$(git -C "${MODEL_NAME}" rev-parse HEAD)

	nested_head=$(
		git -C "${MODEL_NAME}/externals/nested" rev-parse HEAD
	)

	run stage_model_to_install_dir

	assert_success

	[ -d "${INSTALL_DIR}/.git" ]
	[ -f "${INSTALL_DIR}/externals/nested/.git" ]

	[ "$(git -C "${INSTALL_DIR}" rev-parse HEAD)" = "${outer_head}" ]

	[ "$(git -C "${INSTALL_DIR}/externals/nested" \
		rev-parse HEAD)" = "${nested_head}" ]

	run _validate_git_tree "${INSTALL_DIR}"

	assert_success
}

@test "stage_model_to_install_dir does not modify source repositories" {
	setup_nested_submodule_fixture

	local outer_pointer
	local nested_pointer
	local outer_head
	local nested_head

	outer_pointer=$(cat "${MODEL_NAME}/.git")
	nested_pointer=$(cat "${MODEL_NAME}/externals/nested/.git")

	outer_head=$(git -C "${MODEL_NAME}" rev-parse HEAD)

	nested_head=$(
		git -C "${MODEL_NAME}/externals/nested" rev-parse HEAD
	)

	run stage_model_to_install_dir

	assert_success

	[ "$(cat "${MODEL_NAME}/.git")" = "${outer_pointer}" ]

	[ "$(cat "${MODEL_NAME}/externals/nested/.git")" = "${nested_pointer}" ]

	[ "$(git -C "${MODEL_NAME}" rev-parse HEAD)" = "${outer_head}" ]

	[ "$(git -C "${MODEL_NAME}/externals/nested" \
		rev-parse HEAD)" = "${nested_head}" ]
}

## stage_model_to_install_dir failure cases

@test "stage_model_to_install_dir fails when MODEL_NAME is not set" {
	setup_test_env

	unset MODEL_NAME
	export INSTALL_DIR="${TEST_DIR}/install"

	run stage_model_to_install_dir

	assert_failure
	assert_output --partial "MODEL_NAME is not set"
}

@test "stage_model_to_install_dir fails when INSTALL_DIR is not set" {
	setup_test_env

	export MODEL_NAME="${TEST_DIR}/model"
	mkdir -p "${MODEL_NAME}"

	unset INSTALL_DIR

	run stage_model_to_install_dir

	assert_failure
	assert_output --partial "INSTALL_DIR is not set"
}

@test "stage_model_to_install_dir fails when MODEL_NAME does not exist" {
	setup_test_env

	export MODEL_NAME="${TEST_DIR}/does-not-exist"
	export INSTALL_DIR="${TEST_DIR}/install"

	run stage_model_to_install_dir

	assert_failure
	assert_output --partial "MODEL_NAME is not a directory"
}
