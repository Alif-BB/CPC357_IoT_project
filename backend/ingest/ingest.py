"""USM Bus Tracker - ingest service (SRD UC-09, Section 4.1).

Pipeline for every message arriving on the MQTT broker:

    validate -> outlier filters -> 3-point smoothing -> Redis (immediately)
                                                     -> buffer -> PostgreSQL (every 30 s)

Expected MQTT topic : gps/<device_id>/location
Expected JSON body  : {"lat": 5.356, "lng": 100.303, "speed": 23.4,
                       "ts": "2026-12-21T08:15:30Z", "sats": 8, "hdop": 1.1}
                      "speed" and "ts" are optional (see build_reading).
"""
import json
import logging
import math
import os
import signal
import threading
import time
from collections import Counter
from datetime import datetime, timezone

import paho.mqtt.client as mqtt
import redis
from sqlalchemy import create_engine, text
from sqlalchemy.engine import URL

# =============================================================================
# Configuration (all overridable with environment variables)
# =============================================================================


def _env_float(name: str, default: float) -> float:
    return float(os.getenv(name, default))


def _env_bool(name: str, default: bool) -> bool:
    return os.getenv(name, str(default)).strip().lower() in ("1", "true", "yes", "on")


MQTT_HOST = os.getenv("MQTT_HOST", "host.docker.internal")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_USER = os.getenv("MQTT_USER", "")
MQTT_PASS = os.getenv("MQTT_PASS", "")
MQTT_TOPIC = os.getenv("MQTT_TOPIC", "gps/+/location")

REDIS_URL = os.getenv("REDIS_URL", "redis://redis:6379/0")

PG_HOST = os.getenv("PG_HOST", "postgres")
PG_PORT = int(os.getenv("PG_PORT", "5432"))
PG_USER = os.getenv("POSTGRES_USER", "usm")
PG_PASS = os.getenv("POSTGRES_PASSWORD", "")
PG_DB = os.getenv("POSTGRES_DB", "usmbus")

# --- Filters (SRD Table 2 / UC-09) ---
MAX_SPEED_KMH = _env_float("MAX_SPEED_KMH", 80)      # reject faster than this
MAX_JUMP_M = _env_float("MAX_JUMP_M", 100)           # reject jumps bigger than this ...
JUMP_WINDOW_S = _env_float("JUMP_WINDOW_S", 3)       # ... within this many seconds
STALE_RESET_S = _env_float("STALE_RESET_S", 30)      # skip jump check if last reading is older
SMOOTH_WINDOW = int(os.getenv("SMOOTH_WINDOW", "3"))  # 3-point rolling average
TS_MAX_SKEW_S = _env_float("TS_MAX_SKEW_S", 120)     # device clock vs server clock

# USM bounding box: min_lat,min_lng,max_lat,max_lng.
# PLACEHOLDER - tune it against the real campus boundary.
BBOX_ENABLED = _env_bool("BBOX_ENABLED", True)
BBOX = tuple(float(v) for v in os.getenv("BBOX", "5.340,100.285,5.370,100.320").split(","))

# --- Storage ---
BATCH_INTERVAL_S = _env_float("BATCH_INTERVAL_S", 30)  # PostgreSQL batch write
LIVE_TTL_S = int(os.getenv("LIVE_TTL_S", "3600"))      # how long Redis keeps a silent bus
MAX_BUFFER_ROWS = int(os.getenv("MAX_BUFFER_ROWS", "20000"))
DEVICE_REFRESH_S = _env_float("DEVICE_REFRESH_S", 60)

LOG_LEVEL = os.getenv("LOG_LEVEL", "INFO").upper()

logging.basicConfig(format="%(asctime)s %(levelname)-7s %(message)s", level=logging.WARNING)
log = logging.getLogger("ingest")
log.setLevel(LOG_LEVEL)

# The <device> part of the topic is wherever the "+" wildcard sits.
DEVICE_LEVEL = MQTT_TOPIC.split("/").index("+")

INSERT_TELEMETRY = text(
    """
    INSERT INTO telemetry_logs
        (bus_id, recorded_at, latitude, longitude, speed_kmh,
         smoothed_speed_kmh, hdop, satellites)
    VALUES
        (:bus_id, :recorded_at, :latitude, :longitude, :speed_kmh,
         :smoothed_speed_kmh, :hdop, :satellites)
    """
)


# =============================================================================
# Pure functions (easy to unit test - see test_filters.py)
# =============================================================================


class Reject(Exception):
    """A reading that must be discarded. `reason` is a short machine-friendly tag."""

    def __init__(self, reason: str, detail: str = ""):
        super().__init__(reason)
        self.reason = reason
        self.detail = detail


def haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Great-circle distance in metres (same formula as the Flutter GeoUtils)."""
    r = 6371000.0
    d_lat = math.radians(lat2 - lat1)
    d_lng = math.radians(lng2 - lng1)
    a = (
        math.sin(d_lat / 2) ** 2
        + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(d_lng / 2) ** 2
    )
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def parse_timestamp(value) -> datetime:
    """Accepts epoch seconds or an ISO-8601 string; always returns UTC."""
    if isinstance(value, (int, float)):
        return datetime.fromtimestamp(value, tz=timezone.utc)
    if isinstance(value, str):
        dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.astimezone(timezone.utc)
    raise ValueError("timestamp must be a string or a number")


def build_reading(payload: dict, prev: dict | None, now: datetime) -> dict:
    """Validate one payload and return a clean reading, or raise Reject.

    `prev` is the previous ACCEPTED reading for the same bus (the bus:live:{id}
    value from Redis), or None for the first reading.
    """
    # 1. Coordinates must be real numbers on Earth (and not the (0,0) "no fix" value)
    try:
        lat = float(payload["lat"])
        lng = float(payload["lng"])
    except (KeyError, TypeError, ValueError):
        raise Reject("bad_coordinates", "lat/lng missing or not numbers")
    if (
        not (math.isfinite(lat) and math.isfinite(lng))
        or not (-90 <= lat <= 90 and -180 <= lng <= 180)
        or (lat == 0 and lng == 0)
    ):
        raise Reject("bad_coordinates", f"lat={lat} lng={lng}")

    # 2. Timestamp: use the device's GPS time if sent, otherwise the server clock
    raw_ts = payload.get("ts")
    if raw_ts is None:
        ts = now
    else:
        try:
            ts = parse_timestamp(raw_ts)
        except (ValueError, TypeError, OverflowError, OSError):
            raise Reject("bad_timestamp", f"cannot parse {raw_ts!r}")
        skew = abs((now - ts).total_seconds())
        if skew > TS_MAX_SKEW_S:
            raise Reject("bad_timestamp", f"device clock is {skew:.0f}s away from server clock")

    # 3. Outside the USM bounding box
    if BBOX_ENABLED:
        min_lat, min_lng, max_lat, max_lng = BBOX
        if not (min_lat <= lat <= max_lat and min_lng <= lng <= max_lng):
            raise Reject("outside_campus", f"lat={lat:.6f} lng={lng:.6f}")

    # 4. Compare with the previous accepted reading
    dist_m = dt_s = None
    if prev:
        dt_s = (ts - datetime.fromisoformat(prev["timestamp"])).total_seconds()
        if dt_s <= 0:
            raise Reject("out_of_order", "reading is not newer than the previous one")
        if dt_s <= STALE_RESET_S:  # after a long silence, start fresh
            dist_m = haversine_m(prev["latitude"], prev["longitude"], lat, lng)
            # SRD: >100 m within 3 s. Scaled up linearly if readings are further apart.
            allowed_m = MAX_JUMP_M * max(dt_s, JUMP_WINDOW_S) / JUMP_WINDOW_S
            if dist_m > allowed_m:
                raise Reject("gps_jump", f"moved {dist_m:.0f} m in {dt_s:.1f} s (limit {allowed_m:.0f} m)")

    # 5. Speed: from the GPS module if provided, else derived from distance/time
    raw_speed = payload.get("speed")
    if raw_speed is not None:
        try:
            speed = float(raw_speed)
        except (TypeError, ValueError):
            raise Reject("bad_speed", f"cannot read speed {raw_speed!r}")
        if not math.isfinite(speed) or speed < 0:
            raise Reject("bad_speed", f"speed={speed}")
    elif dist_m is not None and dt_s:
        speed = dist_m / dt_s * 3.6
    else:
        speed = 0.0
    if speed > MAX_SPEED_KMH:
        raise Reject("speed_too_high", f"{speed:.1f} km/h > {MAX_SPEED_KMH:.0f}")

    return {
        "latitude": lat,
        "longitude": lng,
        "speed_kmh": round(speed, 2),
        "timestamp": ts,
        "satellites": _opt_int(payload.get("sats")),
        "hdop": _opt_float(payload.get("hdop")),
    }


def _opt_float(value):
    try:
        v = float(value)
        return v if math.isfinite(v) else None
    except (TypeError, ValueError):
        return None


def _opt_int(value):
    v = _opt_float(value)
    return int(v) if v is not None else None


# =============================================================================
# Service plumbing
# =============================================================================


class DeviceRegistry:
    """Maps MQTT device ids to rows in the `buses` table (the 'known bus ID' check)."""

    def __init__(self, engine):
        self.engine = engine
        self.devices: dict[str, dict] = {}
        self.loaded_at = float("-inf")

    def refresh(self):
        with self.engine.connect() as conn:
            rows = conn.execute(
                text("SELECT bus_id, device_id, plate_number, route_id FROM buses WHERE is_active")
            ).mappings().all()
        changed = {r["device_id"] for r in rows} != set(self.devices)
        self.devices = {r["device_id"]: dict(r) for r in rows}
        self.loaded_at = time.monotonic()
        if changed:  # only log when the list of buses actually changes
            log.info("Registered %d active bus(es): %s", len(self.devices), ", ".join(self.devices) or "none")

    def lookup(self, device_id: str):
        age = time.monotonic() - self.loaded_at
        # reload every minute, and re-check at most every 10 s when a device is unknown
        if age > DEVICE_REFRESH_S or (device_id not in self.devices and age > 10):
            try:
                self.refresh()
            except Exception:
                log.exception("Could not reload the buses table")
                self.loaded_at = time.monotonic()  # do not retry on every message
        return self.devices.get(device_id)


class Ingest:
    def __init__(self):
        self.stop = threading.Event()
        self.buffer: list[dict] = []
        self.buffer_lock = threading.Lock()
        self.accepted = 0
        self.rejected: Counter = Counter()

        self.engine = create_engine(
            URL.create("postgresql+psycopg", username=PG_USER, password=PG_PASS,
                       host=PG_HOST, port=PG_PORT, database=PG_DB),
            pool_pre_ping=True,
        )
        self.registry = DeviceRegistry(self.engine)
        self.redis = redis.Redis.from_url(REDIS_URL, decode_responses=True)

    # ---- startup ----------------------------------------------------------

    def wait_for_dependencies(self):
        while not self.stop.is_set():
            try:
                self.registry.refresh()
                self.redis.ping()
                return
            except Exception as exc:
                log.warning("Waiting for PostgreSQL/Redis (%s)", exc)
                self.stop.wait(3)

    # ---- MQTT callbacks (run on paho's network thread) ----------------------

    def on_connect(self, client, userdata, flags, reason_code, properties):
        if reason_code.is_failure:
            log.error("MQTT connection refused: %s (check MQTT_USER / MQTT_PASS)", reason_code)
            return
        log.info("Connected to MQTT broker %s:%s, subscribing to %s", MQTT_HOST, MQTT_PORT, MQTT_TOPIC)
        client.subscribe(MQTT_TOPIC, qos=0)

    def on_disconnect(self, client, userdata, flags, reason_code, properties):
        if not self.stop.is_set():
            log.warning("Disconnected from MQTT broker (%s); will retry", reason_code)

    def on_message(self, client, userdata, msg):
        try:
            self.process(msg.topic, msg.payload)
            self.accepted += 1
        except Reject as r:
            self.rejected[r.reason] += 1
            log.warning("REJECTED [%s] topic=%s %s", r.reason, msg.topic, r.detail)
        except Exception:
            log.exception("Unexpected error while handling %s", msg.topic)

    # ---- the actual pipeline ----------------------------------------------

    def process(self, topic: str, raw: bytes):
        device_id = topic.split("/")[DEVICE_LEVEL]
        bus = self.registry.lookup(device_id)
        if bus is None:
            raise Reject("unknown_device", f"'{device_id}' is not in the buses table")

        try:
            payload = json.loads(raw)
        except (ValueError, UnicodeDecodeError):
            raise Reject("bad_json", raw[:80].decode(errors="replace"))
        if not isinstance(payload, dict):
            raise Reject("bad_json", "payload is not a JSON object")

        bus_id = bus["bus_id"]
        live_key = f"bus:live:{bus_id}"
        window_key = f"bus:speed_window:{bus_id}"

        prev_raw = self.redis.get(live_key)
        prev = json.loads(prev_raw) if prev_raw else None

        reading = build_reading(payload, prev, datetime.now(timezone.utc))

        # 3-point rolling average of speed (V_smooth)
        pipe = self.redis.pipeline()
        pipe.rpush(window_key, reading["speed_kmh"])
        pipe.ltrim(window_key, -SMOOTH_WINDOW, -1)
        pipe.expire(window_key, LIVE_TTL_S)
        pipe.lrange(window_key, 0, -1)
        window = [float(v) for v in pipe.execute()[-1]]
        v_smooth = round(sum(window) / len(window), 1)

        # Hot tier: keys match the SRD and the Flutter LiveBus.fromJson field names
        live = {
            "bus_id": bus_id,
            "plate_number": bus["plate_number"],
            "route_id": bus["route_id"],
            "latitude": reading["latitude"],
            "longitude": reading["longitude"],
            "speed_kmh": reading["speed_kmh"],
            "smoothed_speed_kmh": v_smooth,
            "timestamp": reading["timestamp"].isoformat(),
            "satellites": reading["satellites"],
            "hdop": reading["hdop"],
        }
        self.redis.set(live_key, json.dumps(live), ex=LIVE_TTL_S)

        # Cold tier: just buffer; the main thread writes it every BATCH_INTERVAL_S
        row = {
            "bus_id": bus_id,
            "recorded_at": reading["timestamp"],
            "latitude": reading["latitude"],
            "longitude": reading["longitude"],
            "speed_kmh": reading["speed_kmh"],
            "smoothed_speed_kmh": v_smooth,
            "hdop": reading["hdop"],
            "satellites": reading["satellites"],
        }
        with self.buffer_lock:
            self.buffer.append(row)

        log.debug("OK bus=%s (%s) %.6f,%.6f speed=%.1f smooth=%.1f",
                  bus_id, bus["device_id"], reading["latitude"], reading["longitude"],
                  reading["speed_kmh"], v_smooth)

    # ---- PostgreSQL batch writer -------------------------------------------

    def flush(self):
        with self.buffer_lock:
            rows, self.buffer = self.buffer, []
        written = 0
        if rows:
            try:
                with self.engine.begin() as conn:
                    conn.execute(INSERT_TELEMETRY, rows)
                written = len(rows)
            except Exception as exc:
                reason = (str(exc).splitlines() or [type(exc).__name__])[0][:160]
                log.error("PostgreSQL write FAILED (%s). Keeping %d row(s), will retry next batch.",
                          reason, len(rows))
                with self.buffer_lock:  # put them back, oldest first, capped in size
                    self.buffer = (rows + self.buffer)[-MAX_BUFFER_ROWS:]
        log.info("Batch: wrote %d row(s) to PostgreSQL | accepted=%d rejected=%s",
                 written, self.accepted, dict(self.rejected) or "{}")
        self.accepted = 0
        self.rejected.clear()

    # ---- main loop ---------------------------------------------------------

    def run(self):
        for sig in (signal.SIGTERM, signal.SIGINT):
            signal.signal(sig, lambda *_: self.stop.set())

        self.wait_for_dependencies()

        client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="usm-ingest")
        if MQTT_USER:
            client.username_pw_set(MQTT_USER, MQTT_PASS)
        client.on_connect = self.on_connect
        client.on_disconnect = self.on_disconnect
        client.on_message = self.on_message
        client.reconnect_delay_set(min_delay=1, max_delay=30)
        client.connect_async(MQTT_HOST, MQTT_PORT, keepalive=30)
        client.loop_start()

        log.info("Ingest running. Batch interval: %.0fs", BATCH_INTERVAL_S)
        while not self.stop.wait(BATCH_INTERVAL_S):
            self.flush()

        log.info("Shutting down, flushing remaining rows...")
        client.loop_stop()
        client.disconnect()
        self.flush()


if __name__ == "__main__":
    Ingest().run()
