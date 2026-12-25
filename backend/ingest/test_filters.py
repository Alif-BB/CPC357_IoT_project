"""Unit tests for the GPS filters (SRD Table 16 lists pytest for this).

Run:  cd ingest && pip install pytest && pytest -q
"""
from datetime import datetime, timedelta, timezone

import pytest

import ingest
from ingest import Reject, build_reading, haversine_m

NOW = datetime(2026, 12, 21, 8, 0, 0, tzinfo=timezone.utc)
LAT, LNG = 5.3560, 100.3030  # inside the default USM box


def prev_at(seconds_ago, lat=LAT, lng=LNG):
    return {"latitude": lat, "longitude": lng,
            "timestamp": (NOW - timedelta(seconds=seconds_ago)).isoformat()}


def test_good_reading_without_speed_or_timestamp():
    r = build_reading({"lat": LAT, "lng": LNG}, None, NOW)
    assert r["speed_kmh"] == 0.0 and r["timestamp"] == NOW


def test_good_reading_with_speed_and_gps_time():
    r = build_reading({"lat": LAT, "lng": LNG, "speed": 25.5, "ts": "2026-12-21T07:59:58Z"}, None, NOW)
    assert r["speed_kmh"] == 25.5
    assert r["timestamp"] == NOW - timedelta(seconds=2)


@pytest.mark.parametrize("payload", [
    {}, {"lat": "abc", "lng": 100.3}, {"lat": 95, "lng": 100.3},
    {"lat": 0, "lng": 0}, {"lat": float("nan"), "lng": 100.3},
])
def test_bad_coordinates(payload):
    with pytest.raises(Reject) as e:
        build_reading(payload, None, NOW)
    assert e.value.reason == "bad_coordinates"


def test_outside_campus():
    with pytest.raises(Reject) as e:
        build_reading({"lat": 3.139, "lng": 101.687}, None, NOW)  # Kuala Lumpur
    assert e.value.reason == "outside_campus"


def test_bbox_can_be_disabled(monkeypatch):
    monkeypatch.setattr(ingest, "BBOX_ENABLED", False)
    assert build_reading({"lat": 3.139, "lng": 101.687}, None, NOW)


def test_speed_limit():
    with pytest.raises(Reject) as e:
        build_reading({"lat": LAT, "lng": LNG, "speed": 95}, None, NOW)
    assert e.value.reason == "speed_too_high"


def test_jump_over_100m_in_3s_is_rejected():
    # ~165 m north of the previous point, 3 s later
    with pytest.raises(Reject) as e:
        build_reading({"lat": LAT + 0.0015, "lng": LNG}, prev_at(3), NOW)
    assert e.value.reason == "gps_jump"


def test_normal_bus_movement_is_accepted_and_speed_derived():
    # ~55 m in 5 s is about 40 km/h: well under the 80 km/h limit
    r = build_reading({"lat": LAT + 0.0005, "lng": LNG}, prev_at(5), NOW)
    assert 35 < r["speed_kmh"] < 45


def test_jump_check_skipped_after_long_silence():
    assert build_reading({"lat": LAT + 0.004, "lng": LNG}, prev_at(120), NOW)


def test_out_of_order_rejected():
    with pytest.raises(Reject) as e:
        build_reading({"lat": LAT, "lng": LNG}, prev_at(-1), NOW)
    assert e.value.reason == "out_of_order"


def test_device_clock_far_off():
    with pytest.raises(Reject) as e:
        build_reading({"lat": LAT, "lng": LNG, "ts": "2020-01-01T00:00:00Z"}, None, NOW)
    assert e.value.reason == "bad_timestamp"


def test_haversine_is_sane():
    assert 110_000 < haversine_m(5.0, 100.0, 6.0, 100.0) < 112_000
