#!/usr/bin/env python3
"""Build db/seed.sql from the CSV files in data/.   Standard library only.

    python3 db/build_seed.py

Edit data/stops.csv, data/routes.csv or data/route_stops.csv, run this again,
then load the new seed.sql into PostgreSQL (see the header of seed.sql).

If data/road_geometry.json exists (made by db/fetch_road_geometry.py), each
segment uses the real road path and road distance from it. Any segment without
road data falls back to a straight-line x 1.15 estimate.

What it fills:  routes, bus_stops, route_segments.
What it skips:  campus_blocks / block_nearby_stops (route-search module),
                segment_speed_profiles (these must come from real telemetry).
"""
from __future__ import annotations

import csv
import json
import math
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = HERE.parent / "data"
OUT = HERE / "seed.sql"
GEOMETRY_FILE = DATA / "road_geometry.json"

# Fallback when a leg has no road data: straight-line distance x this factor.
ROAD_FACTOR = 1.15
# Road paths are thinned so that no point is dropped that moves the line by more than this.
SIMPLIFY_TOLERANCE_M = 2.0


# ----------------------------------------------------------------- helpers

def haversine_m(lat1, lng1, lat2, lng2):
    r = 6371000.0
    d_lat, d_lng = math.radians(lat2 - lat1), math.radians(lng2 - lng1)
    a = (math.sin(d_lat / 2) ** 2
         + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(d_lng / 2) ** 2)
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def q(text):
    """SQL string literal."""
    return "'" + str(text).replace("'", "''") + "'"


def fail(msg):
    sys.exit(f"ERROR: {msg}")


def read(name, optional=False):
    path = DATA / name
    if optional and not path.exists():
        return []
    with open(path, newline="", encoding="utf-8") as f:
        return [{k.strip(): (v or "").strip() for k, v in row.items()} for row in csv.DictReader(f)]


def simplify(points, tol_m):
    """Ramer-Douglas-Peucker thinning of a [[lat, lng], ...] path (keeps both ends)."""
    n = len(points)
    if n < 3:
        return points
    lat0, lng0 = points[0]
    kx, ky = 111320.0 * math.cos(math.radians(lat0)), 110540.0
    xy = [((p[1] - lng0) * kx, (p[0] - lat0) * ky) for p in points]
    keep = [False] * n
    keep[0] = keep[-1] = True
    stack = [(0, n - 1)]
    while stack:
        i, j = stack.pop()
        if j <= i + 1:
            continue
        (x1, y1), (x2, y2) = xy[i], xy[j]
        dx, dy = x2 - x1, y2 - y1
        len2 = dx * dx + dy * dy
        best, idx = -1.0, -1
        for k in range(i + 1, j):
            x, y = xy[k]
            if len2 == 0:
                d = math.hypot(x - x1, y - y1)
            else:
                t = max(0.0, min(1.0, ((x - x1) * dx + (y - y1) * dy) / len2))
                d = math.hypot(x - (x1 + t * dx), y - (y1 + t * dy))
            if d > best:
                best, idx = d, k
        if best > tol_m:
            keep[idx] = True
            stack.append((i, idx))
            stack.append((idx, j))
    return [p for p, k in zip(points, keep) if k]


# ------------------------------------------------------- data loading (shared)

def load_network():
    """Read and validate the CSVs. Returns (stops, routes)."""
    stops = {}
    lookup = {}  # upper-case name or alias -> stop_id
    for r in read("stops.csv"):
        sid = int(r["stop_id"])
        lat, lng = float(r["latitude"]), float(r["longitude"])
        if not (5.0 < lat < 6.0 and 100.0 < lng < 101.0):
            fail(f"stop {r['stop_name']}: ({lat}, {lng}) is not near Penang")
        if sid in stops:
            fail(f"duplicate stop_id {sid}")
        stops[sid] = {"id": sid, "name": r["stop_name"], "lat": lat, "lng": lng}
        names = [r["stop_name"]] + [a for a in r["aliases"].split(";") if a.strip()]
        for n in names:
            key = n.strip().upper()
            if key in lookup and lookup[key] != sid:
                fail(f"name/alias '{n}' belongs to two different stops")
            lookup[key] = sid

    routes = {}
    for r in read("routes.csv"):
        code = r["route_code"]
        routes[code] = {
            "id": int(r["route_id"]), "code": code, "name": r["route_name"],
            "active": r["is_active"].lower() in ("true", "1", "yes"),
            "color": 0xFF000000 | int(r["color_hex"], 16),
            "loop": r["is_loop"].lower() in ("true", "1", "yes"),
            "stops": [],
        }
    if len({r["id"] for r in routes.values()}) != len(routes):
        fail("duplicate route_id in routes.csv")

    for r in read("route_stops.csv"):
        code = r["route_code"]
        if code not in routes:
            fail(f"route_stops.csv mentions unknown route '{code}'")
        sid = lookup.get(r["stop_name"].upper())
        if sid is None:
            fail(f"route {code}: stop '{r['stop_name']}' is not in stops.csv (name or alias)")
        routes[code]["stops"].append((int(r["stop_order"]), sid))

    used = set()
    for route in routes.values():
        route["stops"].sort()
        orders = [o for o, _ in route["stops"]]
        if orders != list(range(1, len(orders) + 1)):
            fail(f"route {route['code']}: stop_order must be 1..n with no gaps, got {orders}")
        if len(orders) < 2:
            fail(f"route {route['code']} needs at least 2 stops")
        route["stops"] = [sid for _, sid in route["stops"]]
        used.update(route["stops"])
    unused = set(stops) - used
    if unused:
        fail(f"stops not used by any route: {[stops[s]['name'] for s in sorted(unused)]}")
    return stops, routes


def build_legs(routes):
    """Every directed leg of every route, in route/order sequence."""
    legs = []
    for route in sorted(routes.values(), key=lambda r: r["id"]):
        ids = route["stops"]
        pairs = list(zip(ids, ids[1:]))
        if route["loop"]:
            pairs.append((ids[-1], ids[0]))  # closing leg back to the first stop
        for order, (a, b) in enumerate(pairs, 1):
            if a == b:
                fail(f"route {route['code']}: leg {order} starts and ends at the same stop")
            legs.append({"route_id": route["id"], "route_code": route["code"],
                         "order": order, "from": a, "to": b,
                         "id": route["id"] * 100 + order})
    return legs


def load_via_points():
    """Optional data/via_points.csv -> {(from_stop_id, to_stop_id): [(lat, lng), ...]}."""
    via = {}
    for r in read("via_points.csv", optional=True):
        if not r.get("from_stop_id"):
            continue
        key = (int(r["from_stop_id"]), int(r["to_stop_id"]))
        via.setdefault(key, []).append((int(r["via_order"]), float(r["latitude"]), float(r["longitude"])))
    return {k: [(lat, lng) for _, lat, lng in sorted(v)] for k, v in via.items()}


def leg_coords(stops, via, a, b):
    """The 'lng,lat;lng,lat' string that identifies a routing request for leg a -> b."""
    pts = [(stops[a]["lat"], stops[a]["lng"])] + via.get((a, b), []) + [(stops[b]["lat"], stops[b]["lng"])]
    return ";".join(f"{lng:.6f},{lat:.6f}" for lat, lng in pts)


def load_geometry():
    if not GEOMETRY_FILE.exists():
        return {}
    try:
        return json.loads(GEOMETRY_FILE.read_text(encoding="utf-8"))
    except ValueError:
        fail(f"{GEOMETRY_FILE} is damaged. Delete it and run fetch_road_geometry.py again.")


# --------------------------------------------------------------------- main

def main():
    stops, routes = load_network()
    legs = build_legs(routes)
    via = load_via_points()
    geometry = load_geometry()

    segments = []
    estimated = []
    for g in legs:
        a, b = g["from"], g["to"]
        entry = geometry.get(f"{a}-{b}")
        if entry and entry.get("coords") == leg_coords(stops, via, a, b):
            distance = round(float(entry["distance_m"]), 1)
            path = simplify(entry["coordinates"], SIMPLIFY_TOLERANCE_M)
            source = "road"
        else:  # no road data yet (or the stop moved since it was fetched)
            sa, sb = stops[a], stops[b]
            distance = round(haversine_m(sa["lat"], sa["lng"], sb["lat"], sb["lng"]) * ROAD_FACTOR, 1)
            path = [[sa["lat"], sa["lng"]], [sb["lat"], sb["lng"]]]
            source = "estimate"
            estimated.append(f"{routes_by_id(routes)[g['route_id']]['code']} #{g['order']} "
                             f"{stops[a]['name']} -> {stops[b]['name']}")
        segments.append({
            "id": g["id"], "route_id": g["route_id"], "from": a, "to": b, "order": g["order"],
            "distance": distance, "source": source,
            "waypoints": [{"latitude": round(p[0], 6), "longitude": round(p[1], 6)} for p in path],
        })

    n_road = sum(1 for s in segments if s["source"] == "road")
    n_est = len(segments) - n_road

    L = []
    add = L.append
    add("""-- =============================================================================
-- USM Bus Tracker - static campus data (routes, bus_stops, route_segments)
-- GENERATED by db/build_seed.py from the CSV files in data/  -  do not edit by hand.
--
-- Load it from the project folder on the server:
--   docker compose exec -T postgres psql -U usm -d usmbus -v ON_ERROR_STOP=1 < db/seed.sql
--
-- Safe to run again: rows are updated in place, ids stay stable, and anything
-- already collected (segment_speed_profiles, telemetry_logs) is kept.
-- Rows in routes / bus_stops / route_segments that are NOT in the CSVs are removed.
--
-- SEGMENT DATA SOURCES: %d of %d segments use road paths and road distances from
-- OpenStreetMap routing (OSRM). Map data (c) OpenStreetMap contributors, ODbL.
-- %d segment(s) are ESTIMATES: straight-line distance x %s, path = the two stop positions.
-- =============================================================================
BEGIN;
""" % (n_road, len(segments), n_est, ROAD_FACTOR))

    add("-- ---- routes")
    add("INSERT INTO routes (route_id, route_code, route_name, is_active, color_value) VALUES")
    add(",\n".join(f"  ({r['id']}, {q(r['code'])}, {q(r['name'])}, {str(r['active']).upper()}, {r['color']})"
                   for r in sorted(routes.values(), key=lambda r: r["id"])))
    add("ON CONFLICT (route_id) DO UPDATE SET route_code = EXCLUDED.route_code,\n"
        "  route_name = EXCLUDED.route_name, is_active = EXCLUDED.is_active,\n"
        "  color_value = EXCLUDED.color_value;\n")

    add("-- ---- bus stops (stop zone radius = 25 m, SRD Table 2)")
    add("INSERT INTO bus_stops (stop_id, stop_name, latitude, longitude, geofence_radius_m) VALUES")
    add(",\n".join(f"  ({s['id']}, {q(s['name'])}, {s['lat']!r}, {s['lng']!r}, 25)" for s in stops.values()))
    add("ON CONFLICT (stop_id) DO UPDATE SET stop_name = EXCLUDED.stop_name,\n"
        "  latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude;\n")

    add("-- ---- route segments (directed legs between consecutive stops)")
    add("INSERT INTO route_segments (segment_id, route_id, from_stop_id, to_stop_id,\n"
        "                            sequence_order, distance_m, waypoints) VALUES")
    add(",\n".join(
        f"  ({g['id']}, {g['route_id']}, {g['from']}, {g['to']}, {g['order']}, {g['distance']}, "
        f"{q(json.dumps(g['waypoints'], separators=(',', ':')))}::jsonb)" for g in segments))
    add("ON CONFLICT (segment_id) DO UPDATE SET route_id = EXCLUDED.route_id,\n"
        "  from_stop_id = EXCLUDED.from_stop_id, to_stop_id = EXCLUDED.to_stop_id,\n"
        "  sequence_order = EXCLUDED.sequence_order, distance_m = EXCLUDED.distance_m,\n"
        "  waypoints = EXCLUDED.waypoints;\n")

    add("-- ---- remove anything that is no longer in the CSVs")
    add(f"DELETE FROM route_segments WHERE segment_id NOT IN ({', '.join(str(g['id']) for g in segments)});")
    add(f"DELETE FROM bus_stops WHERE stop_id NOT IN ({', '.join(str(s) for s in sorted(stops))});")
    add(f"DELETE FROM routes WHERE route_id NOT IN ({', '.join(str(r['id']) for r in sorted(routes.values(), key=lambda r: r['id']))});\n")

    add("""-- ---- let the auto-numbering continue after the ids used above
DO $$
BEGIN
  PERFORM setval(pg_get_serial_sequence('routes', 'route_id'),         (SELECT max(route_id)   FROM routes));
  PERFORM setval(pg_get_serial_sequence('bus_stops', 'stop_id'),       (SELECT max(stop_id)    FROM bus_stops));
  PERFORM setval(pg_get_serial_sequence('route_segments', 'segment_id'), (SELECT max(segment_id) FROM route_segments));
END $$;

COMMIT;

-- ---- what is in the database now
SELECT 'routes' AS "table", count(*) AS rows FROM routes
UNION ALL SELECT 'bus_stops', count(*) FROM bus_stops
UNION ALL SELECT 'route_segments', count(*) FROM route_segments;
""")
    OUT.write_text("\n".join(L), encoding="utf-8")

    print(f"Wrote {OUT}")
    print(f"  {len(routes)} routes, {len(stops)} stops, {len(segments)} segments "
          f"({n_road} from real road data, {n_est} estimated)")
    for route in sorted(routes.values(), key=lambda r: r["id"]):
        segs = [g for g in segments if g["route_id"] == route["id"]]
        print(f"  route {route['code']}: {len(route['stops'])} stops -> {len(segs)} segments, "
              f"{sum(g['distance'] for g in segs):.0f} m{' (loop)' if route['loop'] else ''}")
    if estimated:
        print("\nStill estimated (no road data yet):")
        for e in estimated:
            print("  -", e)


def routes_by_id(routes):
    return {r["id"]: r for r in routes.values()}


if __name__ == "__main__":
    main()
