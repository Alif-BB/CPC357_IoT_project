import json
import math
import os
import random
import threading
import time
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path
from typing import Any

import paho.mqtt.client as mqtt
import redis
from fastapi import FastAPI, HTTPException
from fastapi.responses import HTMLResponse
from pydantic import BaseModel
from sqlalchemy import URL, create_engine, text

# --- DB & Redis ---
db_url = URL.create(
    drivername="postgresql+psycopg",
    username=os.getenv("POSTGRES_USER", "usm"),
    password=os.getenv("POSTGRES_PASSWORD", ""),
    host=os.getenv("POSTGRES_HOST", "postgres"),
    port=int(os.getenv("POSTGRES_PORT", "5432")),
    database=os.getenv("POSTGRES_DB", "usmbus"),
)
engine = create_engine(db_url, pool_pre_ping=True)
redis_client = redis.Redis(
    host=os.getenv("REDIS_HOST", "redis"),
    port=int(os.getenv("REDIS_PORT", "6379")),
    decode_responses=True,
)

# --- MQTT Client (for Virtual Bus Simulator) ---
MQTT_HOST = os.getenv("MQTT_HOST", "host.docker.internal")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_USER = os.getenv("MQTT_USER", "gpsuser")
MQTT_PASS = os.getenv("MQTT_PASS", "")

mqtt_client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="usm-virtual-bus-sim")
if MQTT_USER:
    mqtt_client.username_pw_set(MQTT_USER, MQTT_PASS)
mqtt_client.connect_async(MQTT_HOST, MQTT_PORT, keepalive=60)
mqtt_client.loop_start()

app = FastAPI(title="USM Bus Map, DB & Virtual Bus Editor")


# --- Helpers ---
def _clean(row: Any) -> dict[str, Any]:
    return {k: (float(v) if isinstance(v, Decimal) else v) for k, v in dict(row).items()}


def _to_pairs(raw_wp: Any) -> tuple[list[list[float]], str, tuple[str, str]]:
    if isinstance(raw_wp, str):
        raw_wp = json.loads(raw_wp)
    if not raw_wp:
        return [], "list", ("lat", "lng")
    first = raw_wp[0]
    if isinstance(first, dict):
        lat_k = "latitude" if "latitude" in first else "lat"
        lng_k = "longitude" if "longitude" in first else "lng"
        return [[float(p[lat_k]), float(p[lng_k])] for p in raw_wp], "dict", (lat_k, lng_k)
    return [[float(p[0]), float(p[1])] for p in raw_wp], "list", ("lat", "lng")


def _format_pairs(pairs: list[list[float]], fmt: str, keys: tuple[str, str]) -> list[Any]:
    lat_k, lng_k = keys
    if fmt == "dict":
        return [{lat_k: round(p[0], 6), lng_k: round(p[1], 6)} for p in pairs]
    return [[round(p[0], 6), round(p[1], 6)] for p in pairs]


def _haversine_m(p1: list[float], p2: list[float]) -> float:
    r = 6371000.0
    lat1, lon1, lat2, lon2 = map(math.radians, [p1[0], p1[1], p2[0], p2[1]])
    dlat, dlon = lat2 - lat1, lon2 - lon1
    a = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def _path_distance_m(pairs: list[list[float]]) -> float:
    return round(sum(_haversine_m(pairs[i], pairs[i + 1]) for i in range(len(pairs) - 1)), 1)


def _clear_redis_routes():
    keys = list(redis_client.scan_iter("route:topology:*"))
    if keys:
        redis_client.delete(*keys)


# --- Virtual Bus Simulator State ---
SIM_LOCK = threading.Lock()
ROUTE_PATHS: dict[int, dict[str, Any]] = {}
VIRTUAL_BUSES: dict[str, dict[str, Any]] = {}
SIM_INTERVAL_S = 3.0


def _reload_route_paths():
    with engine.connect() as conn:
        routes = [_clean(r) for r in conn.execute(text("SELECT * FROM routes ORDER BY route_id")).mappings()]
        segs = [_clean(s) for s in conn.execute(text("SELECT * FROM route_segments ORDER BY route_id, sequence_order")).mappings()]

    paths: dict[int, dict[str, Any]] = {}
    for r in routes:
        rid = r["route_id"]
        r_segs = [s for s in segs if s["route_id"] == rid]
        pts: list[list[float]] = []
        stop_dists: list[float] = []
        cum_dists: list[float] = [0.0]

        for s in r_segs:
            pairs, _, _ = _to_pairs(s.get("waypoints"))
            if not pairs:
                continue
            start_idx = 1 if (pts and _haversine_m(pts[-1], pairs[0]) < 1.0) else 0
            for p in pairs[start_idx:]:
                if pts:
                    cum_dists.append(cum_dists[-1] + _haversine_m(pts[-1], p))
                pts.append(p)
            stop_dists.append(cum_dists[-1])

        total_m = cum_dists[-1] if cum_dists else 0.0
        paths[rid] = {
            "route_code": r["route_code"],
            "route_name": r["route_name"],
            "pts": pts,
            "cum_dists": cum_dists,
            "stop_dists": stop_dists,
            "total_m": total_m,
        }

    with SIM_LOCK:
        ROUTE_PATHS.clear()
        ROUTE_PATHS.update(paths)


def _pos_at_distance(path: dict[str, Any], dist_m: float) -> tuple[float, float]:
    pts = path["pts"]
    cum = path["cum_dists"]
    if not pts:
        return 5.356, 100.300
    total = path["total_m"]
    if total <= 0:
        return pts[0][0], pts[0][1]
    d = dist_m % total
    for i in range(len(cum) - 1):
        if cum[i] <= d <= cum[i + 1]:
            span = cum[i + 1] - cum[i]
            t = (d - cum[i]) / span if span > 0 else 0.0
            lat = pts[i][0] + t * (pts[i + 1][0] - pts[i][0])
            lng = pts[i][1] + t * (pts[i + 1][1] - pts[i][1])
            return lat, lng
    return pts[-1][0], pts[-1][1]


def _sync_virtual_buses_from_db():
    with engine.connect() as conn:
        rows = conn.execute(
            text("SELECT bus_id, device_id, plate_number, route_id FROM buses WHERE device_id LIKE 'vbus_%' ORDER BY route_id, bus_id")
        ).mappings().all()
    with SIM_LOCK:
        for r in rows:
            dev = r["device_id"]
            if dev not in VIRTUAL_BUSES:
                path = ROUTE_PATHS.get(r["route_id"])
                lat, lng = _pos_at_distance(path, 0.0) if path else (5.356, 100.300)
                VIRTUAL_BUSES[dev] = {
                    "bus_id": r["bus_id"],
                    "device_id": dev,
                    "plate_number": r["plate_number"],
                    "route_id": r["route_id"],
                    "running": False,
                    "speed_kmh": 25.0,
                    "dwell_enabled": True,
                    "dwell_remaining_s": 0.0,
                    "dist_m": 0.0,
                    "lat": lat,
                    "lng": lng,
                    "last_speed": 0.0,
                    "last_sent": None,
                }


def _sim_loop():
    while True:
        time.sleep(SIM_INTERVAL_S)
        now_iso = datetime.now(timezone.utc).isoformat()
        with SIM_LOCK:
            for dev, bus in VIRTUAL_BUSES.items():
                if not bus["running"]:
                    continue
                path = ROUTE_PATHS.get(bus["route_id"])
                if not path or path["total_m"] <= 0:
                    continue

                if bus["dwell_remaining_s"] > 0:
                    bus["dwell_remaining_s"] = max(0.0, bus["dwell_remaining_s"] - SIM_INTERVAL_S)
                    actual_speed = 0.0
                else:
                    target = float(bus["speed_kmh"])
                    actual_speed = max(0.0, round(target + random.uniform(-1.5, 1.5), 1)) if target > 0 else 0.0
                    step_m = (actual_speed / 3.6) * SIM_INTERVAL_S
                    old_d = bus["dist_m"] % path["total_m"]
                    new_d = (old_d + step_m) % path["total_m"]

                    if bus["dwell_enabled"] and step_m > 0:
                        for sd in path["stop_dists"]:
                            crossed = (old_d < sd <= new_d) or (new_d < old_d and (sd > old_d or sd <= new_d))
                            if crossed:
                                new_d = sd % path["total_m"]
                                bus["dwell_remaining_s"] = 15.0
                                actual_speed = 2.0
                                break
                    bus["dist_m"] = new_d

                lat, lng = _pos_at_distance(path, bus["dist_m"])
                bus["lat"] = round(lat, 6)
                bus["lng"] = round(lng, 6)
                bus["last_speed"] = actual_speed
                bus["last_sent"] = now_iso

                payload = {
                    "lat": bus["lat"],
                    "lng": bus["lng"],
                    "speed": actual_speed,
                    "ts": now_iso,
                    "sats": 10,
                    "hdop": 0.9,
                }
                mqtt_client.publish(f"gps/{dev}/location", json.dumps(payload))


_reload_route_paths()
_sync_virtual_buses_from_db()
threading.Thread(target=_sim_loop, daemon=True).start()


# --- Request Models ---
class SegmentUpdate(BaseModel):
    waypoints: list[list[float]]
    apply_to_shared: bool = True


class StopUpdate(BaseModel):
    stop_name: str
    latitude: float
    longitude: float
    geofence_radius_m: int = 25
    snap_connected_segments: bool = True


class SimBusUpdate(BaseModel):
    running: bool | None = None
    speed_kmh: float | None = None
    dwell_enabled: bool | None = None
    reset: bool = False


# --- Core Map & DB Endpoints ---
@app.get("/", response_class=HTMLResponse)
def index():
    return Path("index.html").read_text(encoding="utf-8")


@app.get("/api/data")
def get_all_data():
    with engine.connect() as conn:
        routes = [_clean(r) for r in conn.execute(text("SELECT * FROM routes ORDER BY route_id")).mappings()]
        stops = [_clean(s) for s in conn.execute(text("SELECT * FROM bus_stops ORDER BY stop_id")).mappings()]
        segs = []
        for s in conn.execute(text("SELECT * FROM route_segments ORDER BY route_id, sequence_order")).mappings():
            d = _clean(s)
            pairs, _, _ = _to_pairs(d.get("waypoints"))
            d["waypoints"] = pairs
            segs.append(d)
    return {"routes": routes, "stops": stops, "segments": segs}


@app.put("/api/segments/{segment_id}")
def update_segment(segment_id: int, body: SegmentUpdate):
    if len(body.waypoints) < 2:
        raise HTTPException(400, "A segment needs at least 2 waypoints.")
    with engine.begin() as conn:
        row = conn.execute(
            text("SELECT waypoints, from_stop_id, to_stop_id FROM route_segments WHERE segment_id = :id"),
            {"id": segment_id},
        ).mappings().first()
        if not row:
            raise HTTPException(404, "Segment not found")

        _, fmt, keys = _to_pairs(row["waypoints"])
        formatted = _format_pairs(body.waypoints, fmt, keys)
        dist_m = _path_distance_m(body.waypoints)

        if body.apply_to_shared:
            res = conn.execute(
                text("UPDATE route_segments SET waypoints = :wp, distance_m = :dist WHERE from_stop_id = :f AND to_stop_id = :t"),
                {"wp": json.dumps(formatted), "dist": dist_m, "f": row["from_stop_id"], "t": row["to_stop_id"]},
            )
        else:
            res = conn.execute(
                text("UPDATE route_segments SET waypoints = :wp, distance_m = :dist WHERE segment_id = :id"),
                {"wp": json.dumps(formatted), "dist": dist_m, "id": segment_id},
            )

    _clear_redis_routes()
    _reload_route_paths()
    return {"status": "saved", "segment_id": segment_id, "updated_count": res.rowcount, "distance_m": dist_m}


@app.put("/api/stops/{stop_id}")
def update_stop(stop_id: int, body: StopUpdate):
    snapped = 0
    with engine.begin() as conn:
        res = conn.execute(
            text("UPDATE bus_stops SET stop_name = :name, latitude = :lat, longitude = :lng, geofence_radius_m = :rad WHERE stop_id = :id"),
            {"id": stop_id, "name": body.stop_name, "lat": round(body.latitude, 6), "lng": round(body.longitude, 6), "rad": body.geofence_radius_m},
        )
        if res.rowcount == 0:
            raise HTTPException(404, "Stop not found")

        if body.snap_connected_segments:
            segs = conn.execute(
                text("SELECT segment_id, from_stop_id, to_stop_id, waypoints FROM route_segments WHERE from_stop_id = :id OR to_stop_id = :id"),
                {"id": stop_id},
            ).mappings().all()
            for s in segs:
                pairs, fmt, keys = _to_pairs(s["waypoints"])
                if len(pairs) < 2:
                    continue
                if s["from_stop_id"] == stop_id:
                    pairs[0] = [body.latitude, body.longitude]
                if s["to_stop_id"] == stop_id:
                    pairs[-1] = [body.latitude, body.longitude]
                formatted = _format_pairs(pairs, fmt, keys)
                conn.execute(
                    text("UPDATE route_segments SET waypoints = :wp, distance_m = :dist WHERE segment_id = :sid"),
                    {"wp": json.dumps(formatted), "dist": _path_distance_m(pairs), "sid": s["segment_id"]},
                )
                snapped += 1

    _clear_redis_routes()
    _reload_route_paths()
    return {"status": "saved", "stop_id": stop_id, "snapped_segments": snapped}


# --- Virtual Bus Management Endpoints ---
@app.post("/api/sim/init-per-route")
def init_virtual_buses_per_route():
    created = 0
    with engine.begin() as conn:
        routes = conn.execute(text("SELECT route_id, route_code FROM routes WHERE is_active = TRUE ORDER BY route_id")).mappings().all()
        for r in routes:
            dev = f"vbus_{r['route_code'].lower()}"
            plate = f"Virtual Bus {r['route_code']}"
            existing = conn.execute(text("SELECT bus_id FROM buses WHERE device_id = :dev"), {"dev": dev}).first()
            if not existing:
                conn.execute(
                    text("INSERT INTO buses (device_id, plate_number, route_id) VALUES (:dev, :plate, :rid)"),
                    {"dev": dev, "plate": plate, "rid": r["route_id"]},
                )
                created += 1
            else:
                conn.execute(
                    text("UPDATE buses SET route_id = :rid, plate_number = :plate WHERE device_id = :dev"),
                    {"dev": dev, "plate": plate, "rid": r["route_id"]},
                )
    _reload_route_paths()
    _sync_virtual_buses_from_db()
    return {"status": "ok", "created": created, "total_virtual_buses": len(VIRTUAL_BUSES)}


@app.get("/api/sim/buses")
def get_sim_buses():
    _sync_virtual_buses_from_db()
    with SIM_LOCK:
        buses = []
        for dev, b in sorted(VIRTUAL_BUSES.items(), key=lambda kv: kv[1]["route_id"] or 0):
            path = ROUTE_PATHS.get(b["route_id"], {})
            total = path.get("total_m", 0) or 1
            buses.append({
                **b,
                "route_code": path.get("route_code", "?"),
                "progress_pct": round((b["dist_m"] % total) / total * 100, 1),
            })
    return {"mqtt_connected": mqtt_client.is_connected(), "buses": buses}


@app.put("/api/sim/buses/{device_id}")
def update_sim_bus(device_id: str, body: SimBusUpdate):
    with SIM_LOCK:
        bus = VIRTUAL_BUSES.get(device_id)
        if not bus:
            raise HTTPException(404, "Virtual bus not found")
        if body.running is not None:
            bus["running"] = body.running
        if body.speed_kmh is not None:
            bus["speed_kmh"] = max(0.0, min(60.0, body.speed_kmh))
        if body.dwell_enabled is not None:
            bus["dwell_enabled"] = body.dwell_enabled
        if body.reset:
            bus["dist_m"] = 0.0
            bus["dwell_remaining_s"] = 0.0
            path = ROUTE_PATHS.get(bus["route_id"])
            if path:
                lat, lng = _pos_at_distance(path, 0.0)
                bus["lat"], bus["lng"] = round(lat, 6), round(lng, 6)
        return {"status": "ok", "bus": dict(bus)}


@app.post("/api/sim/start-all")
def start_all_buses():
    with SIM_LOCK:
        for b in VIRTUAL_BUSES.values():
            b["running"] = True
    return {"status": "started", "count": len(VIRTUAL_BUSES)}


@app.post("/api/sim/stop-all")
def stop_all_buses():
    with SIM_LOCK:
        for b in VIRTUAL_BUSES.values():
            b["running"] = False
    return {"status": "stopped", "count": len(VIRTUAL_BUSES)}
