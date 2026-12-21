# Tests for templates/clean_opa.sh

setup() {
    bats_load_library bats-support
    bats_load_library bats-assert

    DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" >/dev/null 2>&1 && pwd)"
    PROJECT_DIR="${DIR}/../../.."

    export HPCROOTDIR="${BATS_TEST_TMPDIR}"
    OPA_DIR="${HPCROOTDIR}/opa/hydromet/20170101/member01"
    mkdir -p "${OPA_DIR}"
}

run_clean_opa() {
    run source "${PROJECT_DIR}/templates/clean_opa.sh" "${HPCROOTDIR}" 20170101 fc0 \
        t0zz_20170101_fc0_2_OPA_CLEAN_HYDROMET end-to-end fc0 1 "${PROJECT_DIR}/lib" \
        "$1" "$2" "$3"
}

touch_opa() {
    local name
    for name in "$@"; do
        touch "${OPA_DIR}/${name}"
    done
}

@test "clean_opa NRT keeps the chunk's last two days and removes older files" {
    old=(
        2017_02_26_T00_00_to_2017_02_26_T23_00_avg_tprate_raw_data.nc
        2017_02_26_T00_to_2017_02_26_T23_10u_timestep_60_hourly_mean.nc
        2017_02_26_10si_timestep_60_daily_mean.nc
        2017_02_26_T12_avg_tprate_timestep_60_daily_noon_mean.nc
        2017_02_26_LNOON_inputs.nc
        2017_01_10si_timestep_60_monthly_mean.nc
        2016_avg_tprate_timestep_60_yearly_iams.nc
    )
    kept=(
        2017_02_27_T00_00_to_2017_02_27_T23_00_avg_tprate_raw_data.nc
        2017_02_27_T00_to_2017_02_27_T23_10u_timestep_60_hourly_mean.nc
        2017_02_27_LNOON_inputs.nc
        2017_02_28_T00_00_to_2017_02_28_T23_00_avg_tprate_raw_data.nc
        2017_02_28_T12_avg_tprate_timestep_60_daily_noon_mean.nc
        2017_02_28_T12_00_to_2017_03_01_T11_00_2t_raw_data.nc
        2017_03_01_T00_00_to_2017_03_01_T23_00_avg_tprate_raw_data.nc
        2017_02_10si_timestep_60_monthly_mean.nc
        2017_10si_timestep_60_yearly_mean.nc
        combined_ncdf.nc
        checkpoint_avg_tprate_yearly_timestep_60_yearly_iams.pkl
    )
    touch_opa "${old[@]}" "${kept[@]}"

    run_clean_opa 2017 True 20170228
    assert_success

    for name in "${old[@]}"; do
        assert [ ! -e "${OPA_DIR}/${name}" ]
    done
    for name in "${kept[@]}"; do
        assert [ -e "${OPA_DIR}/${name}" ]
    done
}

@test "clean_opa NRT fails without a chunk date and removes nothing" {
    touch_opa 2017_01_01_10si_timestep_60_daily_mean.nc

    run_clean_opa 2017 True "%CHUNK_SECOND_TO_LAST_DATE%"
    assert_failure

    assert [ -e "${OPA_DIR}/2017_01_01_10si_timestep_60_daily_mean.nc" ]
}

@test "clean_opa removes years before CHUNK_START_YEAR - 1 outside NRT" {
    touch_opa 2017_12_31_10si_timestep_60_daily_mean.nc 2018_01_01_10si_timestep_60_daily_mean.nc

    run_clean_opa 2019 False 20190131
    assert_success

    assert [ ! -e "${OPA_DIR}/2017_12_31_10si_timestep_60_daily_mean.nc" ]
    assert [ -e "${OPA_DIR}/2018_01_01_10si_timestep_60_daily_mean.nc" ]
}
