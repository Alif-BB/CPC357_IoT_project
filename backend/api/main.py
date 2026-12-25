import json
import os
from datetime import datetime
from decimal import Decimal
from typing import Any

import redis
from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import URL, create_engine, text

# --- Configuration ---
PG_HOST = os.getenv("POSTGRES_HOST", "postgres")
PG_PORT = int(os.getenv("POSTGRES_PORT", "5432"))
PG_USER = os.getenv("POSTGRES_USER", "usm")
PG_PASS = os.getenv("POSTGRES_PASSWORD", "")
PG_DB = os.getenv("POSTGRES_DB", "usmbus")

REDIS_HOST = os.getenv("REDIS_HOST", "redis")
REDIS_PORT = int(os.getenv("REDIS_PORT", "6379"))
USE_REDIS_CACHE = os.getenv("USE_REDIS_CACHE", "true").lower() == "true"
TOPOLOGY_TTL_S = int(os.getenv("TOPOLOGY_TTL_S", "300"))

# --- Connections ---
db_url = URL.create(
    drivername="postgresql+psycopg",
    username=PG_USER,
    password=PG_PASS,
    host=PG_HOST,
    port=PG_PORT,
    database=PG_DB,
)
engine = create_engine(db_url, pool_pre_ping=True, pool_size=10, max_overflow=20)
redis_client = redis.Redis(host=REDIS_HOST, port=REDIS_PORT, decode_responses=True)

app = FastAPI(title="USM Real-Time Bus Tracker API", version="1.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


def _serialize_row(row: Any) -> dict[str, Any]:
    """Convert SQLAlchemy row mappings to JSON-safe dicts."""
    out: dict[str, Any] = {}
    for k, v in dict(row).items():
        if isinstance(v, Decimal):
            out[k] = float(v)
        elif isinstance(v, datetime):
            out[k] = v.isoformat()
        else:
            out[k] = v
    return out


# --- Health Check ---
@app.get("/health")
def health():
    status = {"postgres": "ok", "redis": "ok"}
    try:
        with engine.connect() as conn:
            conn.execute(text("SELECT 1"))
    except Exception as e:
        status["postgres"] = f"error: {e}"

    try:
        redis_client.ping()
    except Exception as e:
        status["redis"] = f"error: {e}"

    if status["postgres"] != "ok" or status["redis"] != "ok":
        raise HTTPException(status_code=503, detail=status)
    return {"status": "ok", **status}


# --- 1. Static Bus Stops ---
@app.get("/api/v1/stops")
def get_stops():
    with engine.connect() as conn:
        rows = conn.execute(
            text("SELECT * FROM bus_stops ORDER BY stop_id")
        ).mappings().all()
    return [_serialize_row(r) for r in rows]


# --- 2. Routes + Segments (cached in Redis as route:topology:{route_id}) ---
@app.get("/api/v1/routes")
def get_routes():
    if USE_REDIS_CACHE:
        keys = list(redis_client.scan_iter("route:topology:*"))
        if keys:
            raw = redis_client.mget(keys)
            cached = [json.loads(item) for item in raw if item]
            if cached:
                cached.sort(key=lambda r: r.get("route_id", 0))
                return cached

    with engine.connect() as conn:
        routes = conn.execute(
            text("SELECT * FROM routes WHERE is_active = TRUE ORDER BY route_id")
        ).mappings().all()
        segments = conn.execute(
            text("SELECT * FROM route_segments ORDER BY route_id, sequence_order")
        ).mappings().all()

    seg_by_route: dict[int, list[dict[str, Any]]] = {}
    for s in segments:
        s_dict = _serialize_row(s)
        seg_by_route.setdefault(s_dict["route_id"], []).append(s_dict)

    result = []
    pipe = redis_client.pipeline()
    for r in routes:
        r_dict = _serialize_row(r)
        r_dict["segments"] = seg_by_route.get(r_dict["route_id"], [])
        result.append(r_dict)
        if USE_REDIS_CACHE:
            pipe.setex(
                f"route:topology:{r_dict['route_id']}",
                TOPOLOGY_TTL_S,
                json.dumps(r_dict),
            )

    if USE_REDIS_CACHE and result:
        pipe.execute()

    return result


# --- 3. Campus Blocks + Nearby Stops (empty while Route Search is deferred) ---
@app.get("/api/v1/blocks")
def get_blocks():
    with engine.connect() as conn:
        blocks = conn.execute(
            text("SELECT * FROM campus_blocks ORDER BY block_id")
        ).mappings().all()
        nearby = conn.execute(
            text("SELECT * FROM block_nearby_stops ORDER BY block_id, walk_distance_m")
        ).mappings().all()

    nearby_by_block: dict[int, list[dict[str, Any]]] = {}
    for n in nearby:
        n_dict = _serialize_row(n)
        nearby_by_block.setdefault(n_dict["block_id"], []).append(n_dict)

    result = []
    for b in blocks:
        b_dict = _serialize_row(b)
        b_dict["nearby_stops"] = nearby_by_block.get(b_dict["block_id"], [])
        result.append(b_dict)
    return result


# --- 4. Historical Segment Speed Profiles ---
@app.get("/api/v1/segment-speeds")
def get_segment_speeds():
    with engine.connect() as conn:
        rows = conn.execute(
            text("SELECT * FROM segment_speed_profiles ORDER BY segment_id, time_period")
        ).mappings().all()
    return [_serialize_row(r) for r in rows]


# --- 5. Live Bus Positions (from Redis Hot Tier) ---
@app.get("/api/v1/buses/live")
def get_live_buses():
    keys = list(redis_client.scan_iter("bus:live:*"))
    if not keys:
        return []
    raw_values = redis_client.mget(keys)
    buses = [json.loads(v) for v in raw_values if v]
    buses.sort(key=lambda b: b.get("bus_id", 0))
    return buses


# --- 6. Historical Telemetry Analytics (for Flutter Analytics Tab) ---
@app.get("/api/v1/analytics/telemetry")
def get_telemetry_analytics(
    bus_id: int = Query(1),
    limit: int = Query(500, le=5000),
):
    with engine.connect() as conn:
        rows = conn.execute(
            text("""
                SELECT latitude, longitude, speed_kmh, smoothed_speed_kmh, recorded_at
                FROM telemetry_logs
                WHERE bus_id = :bus_id
                ORDER BY recorded_at DESC
                LIMIT :limit
            """),
            {"bus_id": bus_id, "limit": limit},
        ).mappings().all()

    points = list(reversed([
        {
            "lat": float(r["latitude"]),
            "lng": float(r["longitude"]),
            "raw_speed_kmh": float(r["speed_kmh"] or 0),
            "smoothed_speed_kmh": float(r["smoothed_speed_kmh"] or 0),
            "recorded_at": r["recorded_at"].isoformat(),
        }
        for r in rows
    ]))

    if not points:
        return {"summary": {"total_points": 0}, "points": []}

    speeds = [p["smoothed_speed_kmh"] for p in points]
    raw_speeds = [p["raw_speed_kmh"] for p in points]

    return {
        "summary": {
            "total_points": len(points),
            "avg_smoothed_kmh": round(sum(speeds) / len(speeds), 1),
            "avg_raw_kmh": round(sum(raw_speeds) / len(raw_speeds), 1),
            "max_speed_kmh": round(max(speeds), 1),
            "start_time": points[0]["recorded_at"],
            "end_time": points[-1]["recorded_at"],
        },
        "points": points,
    }
