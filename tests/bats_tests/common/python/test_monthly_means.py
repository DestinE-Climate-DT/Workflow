"""Unit tests for the NRT monthly-means runscript: sample windows, month coverage and re-stamping."""

import datetime as dt

import eccodes as ecc
import numpy as np
import pytest

from runscripts.monthly_means.monthly_means import (
    check_coverage,
    decode,
    in_month,
    message_window,
    month_bounds,
    pick_source,
    restamp,
    set_values,
    weight,
)

UTC = dt.timezone.utc
OCT = month_bounds(2026, 10)
FEB = month_bounds(2027, 2)


def grib(date, time, step_range, average):
    handle = ecc.codes_grib_new_from_samples("GRIB2")
    if average:
        ecc.codes_set(handle, "productDefinitionTemplateNumber", 8)
        ecc.codes_set(handle, "typeOfStatisticalProcessing", 0)
    ecc.codes_set(handle, "dataDate", date)
    ecc.codes_set(handle, "dataTime", time)
    ecc.codes_set(handle, "stepUnits", "h")
    ecc.codes_set(handle, "stepRange", step_range)
    return handle


def hours(start, end, step=1):
    t = start
    while t < end:
        yield t
        t += dt.timedelta(hours=step)


def test_month_bounds():
    assert OCT == (
        dt.datetime(2026, 10, 1, tzinfo=UTC),
        dt.datetime(2026, 11, 1, tzinfo=UTC),
    )
    assert FEB[1] == dt.datetime(2027, 3, 1, tzinfo=UTC)


@pytest.mark.parametrize(
    "date, time, step_range, average, window",
    [
        (
            20261031,
            2300,
            "0",
            False,
            ("2026-10-31 23:00", "2026-10-31 23:00"),
        ),
        (
            20261101,
            0,
            "0",
            False,
            ("2026-11-01 00:00", "2026-11-01 00:00"),
        ),
        (
            20261015,
            500,
            "0-1",
            True,
            ("2026-10-15 05:00", "2026-10-15 06:00"),
        ),
        (
            20261031,
            0,
            "0-24",
            True,
            ("2026-10-31 00:00", "2026-11-01 00:00"),
        ),
    ],
)
def test_message_window(date, time, step_range, average, window):
    handle = grib(date, time, step_range, average)
    expected = tuple(dt.datetime.fromisoformat(t).replace(tzinfo=UTC) for t in window)
    assert message_window(handle) == expected
    ecc.codes_release(handle)


def test_instantaneous_window_is_right_aligned():
    start, end = OCT
    samples = [(t, t) for t in hours(start, end + dt.timedelta(hours=1))]
    inside = [w for w in samples if in_month(w, start, end)]
    assert len(inside) == 744
    assert inside[0][1] == start + dt.timedelta(hours=1)
    assert inside[-1][1] == end
    check_coverage(inside, start, end)


def test_hourly_means_tile_the_month():
    start, end = OCT
    samples = [
        (t, t + dt.timedelta(hours=1))
        for t in hours(start - dt.timedelta(hours=2), end + dt.timedelta(hours=3))
    ]
    inside = [w for w in samples if in_month(w, start, end)]
    assert len(inside) == 744
    check_coverage(inside, start, end)
    assert sum(weight(w) for w in inside) == 744 * 3600


def test_daily_means_tile_february():
    start, end = FEB
    days = [
        (start + dt.timedelta(days=d), start + dt.timedelta(days=d + 1))
        for d in range(28)
    ]
    check_coverage(days, start, end)


@pytest.mark.parametrize("drop", [0, 300, 743])
def test_missing_hour_is_rejected(drop):
    start, end = OCT
    inside = [(t + dt.timedelta(hours=1),) * 2 for t in hours(start, end)]
    del inside[drop]
    with pytest.raises(ValueError):
        check_coverage(inside, start, end)


def test_missing_day_is_rejected():
    start, end = OCT
    days = [
        (start + dt.timedelta(days=d), start + dt.timedelta(days=d + 1))
        for d in range(31)
        if d != 10
    ]
    with pytest.raises(ValueError):
        check_coverage(days, start, end)


def test_mixed_samples_are_rejected():
    start, end = OCT
    with pytest.raises(ValueError):
        check_coverage([(end, end), (start, start + dt.timedelta(hours=1))], start, end)


def test_no_samples_are_rejected():
    with pytest.raises(ValueError):
        check_coverage([], *OCT)


PRESSURE, WIND_SPEED = (0, 3, 0, "sfc"), (0, 2, 1, "sfc")
CLTE = {
    134: (PRESSURE, "instant", "sp"),
    151: (PRESSURE, "instant", "msl"),
    207: (WIND_SPEED, "instant", "10si"),
    235055: (WIND_SPEED, "avg", "avg_10si"),
}


@pytest.mark.parametrize(
    "wanted_id, wanted_name, source",
    [
        (PRESSURE, "avg_sp", 134),
        (PRESSURE, "avg_msl", 151),
        (WIND_SPEED, "avg_10ws", 207),
    ],
)
def test_pick_source(wanted_id, wanted_name, source):
    assert pick_source(CLTE, wanted_id, wanted_name) == source


@pytest.mark.parametrize(
    "wanted_id, wanted_name", [(PRESSURE, "avg_tcc"), ((0, 0, 0, "sfc"), "avg_2t")]
)
def test_pick_source_rejects_no_unique_match(wanted_id, wanted_name):
    with pytest.raises(ValueError):
        pick_source(CLTE, wanted_id, wanted_name)


def test_restamp_daily_job_record_as_month_mean():
    handle = grib(20261031, 0, "0-24", average=True)
    restamp(handle, *OCT)
    assert ecc.codes_get(handle, "dataDate") == 20261001
    assert ecc.codes_get(handle, "dataTime") == 0
    assert ecc.codes_get(handle, "stepRange") == "0-744"
    assert ecc.codes_get(handle, "lengthOfTimeRange") == 744
    end_keys = ("year", "month", "day", "hour")
    assert [
        ecc.codes_get(handle, f"{k}OfEndOfOverallTimeInterval") for k in end_keys
    ] == [2026, 11, 1, 0]
    assert message_window(handle) == OCT
    ecc.codes_release(handle)


def test_values_and_missing_points_round_trip():
    handle = grib(20261001, 0, "0-744", average=True)
    n = ecc.codes_get(handle, "numberOfValues")
    values = np.linspace(270.0, 300.0, n)
    values[::7] = np.nan
    set_values(handle, values)
    copy, decoded = decode(ecc.codes_get_message(handle))
    assert np.array_equal(np.isnan(decoded), np.isnan(values))
    np.testing.assert_allclose(
        decoded[~np.isnan(values)], values[~np.isnan(values)], atol=1e-2
    )
    ecc.codes_release(copy)
    ecc.codes_release(handle)
