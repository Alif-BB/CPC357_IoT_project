#!/usr/bin/env python3
"""Fetch real road paths and distances for every stop-to-stop leg.   Standard library only.

    python3 db/fetch_road_geometry.py --contact you@example.com

For each leg (stop A -> stop B) it asks OpenStreetMap routing (OSRM) for the road path,
saves the answers in data/road_geometry.json, and writes data/road_preview.html so you can
check every leg on a map against your route map.

Safe to stop and re-run: legs that are already saved (and whose stops have not moved)
are skipped. Fix a bad leg by adding "via" points in data/via_points.csv, then re-run.

Public OSRM server rules (please respect them): at most 1 request per second, reasonable
non-commercial use, identify your app in the User-Agent. Map data (c) OpenStreetMap contributors.
"""
from __future__ import annotations

import argparse
import datetime
import json
import ssl
import sys
import time
import urllib.error
import urllib.request

import build_seed as bs

# --- automatic warnings shown in the report and on the map ---
DETOUR_RATIO = 1.8        # road is this many times longer than a straight line ...
DETOUR_MIN_EXTRA_M = 80   # ... and at least this much longer (ignores tiny legs)
SNAP_WARN_M = 30          # a stop this far from the nearest road is suspicious (stop zone = 25 m)
MAX_ATTEMPTS = 3


class LegError(Exception):
    def __init__(self, message, retry=False):
        super().__init__(message)
        self.retry = retry


class Throttle:
    """Makes sure requests are at least `delay` seconds apart."""

    def __init__(self, delay):
        self.delay = delay
        self.last = 0.0

    def wait(self):
        pause = self.delay - (time.monotonic() - self.last)
        if pause > 0:
            time.sleep(pause)
        self.last = time.monotonic()


def fetch_leg(server, coords, user_agent):
    """Ask OSRM for one route. Returns a dict, or raises LegError."""
    url = (f"{server.rstrip('/')}/route/v1/driving/{coords}"
           "?overview=full&geometries=geojson&steps=false&alternatives=false")
    req = urllib.request.Request(url, headers={"User-Agent": user_agent, "Accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            body = json.load(resp)
    except urllib.error.HTTPError as e:
        detail = ""
        try:  # OSRM explains its refusals in a small JSON body
            info = json.loads(e.read().decode("utf-8", "replace"))
            detail = f"{info.get('code', '')}: {info.get('message', '')}".strip(": ")
        except ValueError:
            pass
        raise LegError(f"HTTP {e.code} {detail}".strip(), retry=e.code in (429, 500, 502, 503, 504))
    except urllib.error.URLError as e:
        if isinstance(e.reason, ssl.SSLCertVerificationError):
            sys.exit("\nSSL certificate problem: Python cannot verify the server's certificate.\n"
                     "On a Mac with Python from python.org, open /Applications/Python 3.x/ and run\n"
                     "'Install Certificates.command', then try again.")
        raise LegError(f"network problem: {e.reason}", retry=True)
    except (TimeoutError, OSError) as e:
        raise LegError(f"network problem: {e}", retry=True)
    except ValueError:
        raise LegError("the server sent something that is not JSON", retry=True)

    if body.get("code") != "Ok" or not body.get("routes"):
        raise LegError(f"{body.get('code')}: {body.get('message', 'no route found')}")
    route = body["routes"][0]
    waypoints = body.get("waypoints") or []
    return {
        "distance_m": round(float(route["distance"]), 1),
        "coordinates": [[round(lat, 6), round(lng, 6)] for lng, lat in route["geometry"]["coordinates"]],
        "snap_from_m": round(float(waypoints[0].get("distance", 0)), 1) if waypoints else None,
        "snap_to_m": round(float(waypoints[-1].get("distance", 0)), 1) if waypoints else None,
    }


def leg_flags(straight_m, road_m, snap_from, snap_to):
    flags = []
    if straight_m > 0 and road_m > DETOUR_RATIO * straight_m and road_m - straight_m > DETOUR_MIN_EXTRA_M:
        flags.append(f"road is {road_m / straight_m:.1f}x longer than a straight line - possible detour")
    for label, snap in (("start", snap_from), ("end", snap_to)):
        if snap is not None and snap > SNAP_WARN_M:
            flags.append(f"the {label} stop is {snap:.0f} m from the nearest road")
    return flags


def save_cache(cache):
    bs.GEOMETRY_FILE.write_text(json.dumps(cache, separators=(",", ":")), encoding="utf-8")


# ------------------------------------------------------------------ preview map

PREVIEW_HTML = r"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>USM Bus - road path check</title>
<link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.css">
<style>
  html, body { height: 100%; margin: 0; font: 14px/1.45 system-ui, sans-serif; }
  #wrap { display: flex; height: 100%; }
  #side { width: 330px; flex: none; overflow: auto; padding: 14px; box-sizing: border-box; border-right: 1px solid #d4d4d8; }
  #map { flex: 1; }
  h1 { font-size: 16px; margin: 0 0 6px; }
  h2 { font-size: 13px; margin: 16px 0 6px; text-transform: uppercase; letter-spacing: .04em; color: #52525b; }
  label { display: block; padding: 3px 0; cursor: pointer; }
  .sw { display: inline-block; width: 22px; height: 6px; border-radius: 3px; margin: 0 6px 2px 4px; vertical-align: middle; }
  .small { color: #52525b; font-size: 12.5px; }
  #flags div { padding: 6px 8px; margin: 4px 0; border: 1px solid #fca5a5; background: #fef2f2; color: #7f1d1d; border-radius: 6px; cursor: pointer; font-size: 12.5px; }
  #flags div.ok { border-color: #86efac; background: #f0fdf4; color: #14532d; cursor: default; }
</style></head><body>
<div id="wrap">
  <div id="side">
    <h1>Road path check</h1>
    <div class="small">Tick one route at a time and compare the line with your official route map.
      <b>Solid colour</b> = road path from OpenStreetMap. <b>Grey dashed</b> = no road data (straight line).
      <b>Red dashed</b> = automatic warning, please check.</div>
    <h2>Routes</h2><div id="routes"></div>
    <h2>Warnings</h2><div id="flags"></div>
    <p class="small" id="summary"></p>
  </div>
  <div id="map"></div>
</div>
<script src="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js"></script>
<script>
const DATA = __DATA__;
const esc = s => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));

const map = L.map('map');
L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  { maxZoom: 19, attribution: '&copy; OpenStreetMap contributors' }).addTo(map);

const bounds = L.latLngBounds([]);
DATA.stops.forEach(s => {
  bounds.extend([s.lat, s.lng]);
  L.circleMarker([s.lat, s.lng], { radius: 6, color: '#111827', weight: 2, fillColor: '#fff', fillOpacity: 1 })
    .bindTooltip(esc(s.name) + ' (stop ' + s.id + ')').addTo(map);
});

const groups = {};
const flagged = [];
let nRoad = 0, nEstimate = 0;
DATA.routes.forEach((r, idx) => {
  const group = L.layerGroup();
  const weight = Math.max(3, 10 - idx * 1.6);
  r.legs.forEach(leg => {
    const label = esc(r.code) + ' #' + leg.order + ': ' + esc(leg.from_name) + ' &rarr; ' + esc(leg.to_name);
    let line;
    if (leg.path) {
      nRoad++;
      line = L.polyline(leg.path, { color: r.color, weight: weight, opacity: 0.8 });
      line.bindTooltip(label + '<br>road ' + Math.round(leg.road_m) + ' m (straight line ' + Math.round(leg.straight_m) + ' m)', { sticky: true });
    } else {
      nEstimate++;
      line = L.polyline([leg.from_pos, leg.to_pos], { color: '#6b7280', weight: 3, dashArray: '6 6' });
      line.bindTooltip(label + '<br>NO ROAD DATA yet', { sticky: true });
    }
    group.addLayer(line);
    if (leg.flags.length) {
      const warn = L.polyline(leg.path || [leg.from_pos, leg.to_pos], { color: '#dc2626', weight: 3, dashArray: '4 7' });
      group.addLayer(warn);
      flagged.push({ text: r.code + ' #' + leg.order + ' ' + leg.from_name + ' -> ' + leg.to_name + ': ' + leg.flags.join('; '), line: line });
    }
  });
  groups[r.code] = group;
  group.addTo(map);

  const box = document.createElement('label');
  box.innerHTML = '<input type="checkbox" checked> <span class="sw" style="background:' + r.color + '"></span>' +
                  '<b>' + esc(r.code) + '</b> ' + esc(r.name) + ' <span class="small">(' + r.legs.length + ' legs)</span>';
  box.querySelector('input').addEventListener('change', e => {
    e.target.checked ? group.addTo(map) : map.removeLayer(group);
  });
  document.getElementById('routes').appendChild(box);
});

const flagBox = document.getElementById('flags');
if (!flagged.length) {
  flagBox.innerHTML = '<div class="ok">No automatic warnings. Still compare each route by eye.</div>';
}
flagged.forEach(f => {
  const d = document.createElement('div');
  d.textContent = f.text;
  d.addEventListener('click', () => {
    map.fitBounds(f.line.getBounds().pad(0.6));
    f.line.openTooltip();
  });
  flagBox.appendChild(d);
});

document.getElementById('summary').textContent =
  nRoad + ' legs with road data, ' + nEstimate + ' without. Generated ' + DATA.generated + '. Map data (c) OpenStreetMap contributors.';
if (bounds.isValid()) map.fitBounds(bounds.pad(0.1)); else map.setView([5.356, 100.303], 15);
</script></body></html>
"""


def write_preview(stops, routes, legs, cache, via):
    stop_list = [{"id": s["id"], "name": s["name"], "lat": s["lat"], "lng": s["lng"]} for s in stops.values()]
    route_list = []
    for route in sorted(routes.values(), key=lambda r: r["id"]):
        out_legs = []
        for g in (x for x in legs if x["route_id"] == route["id"]):
            a, b = g["from"], g["to"]
            sa, sb = stops[a], stops[b]
            straight = bs.haversine_m(sa["lat"], sa["lng"], sb["lat"], sb["lng"])
            entry = cache.get(f"{a}-{b}")
            ok = bool(entry) and entry.get("coords") == bs.leg_coords(stops, via, a, b)
            leg = {"order": g["order"], "from_name": sa["name"], "to_name": sb["name"],
                   "from_pos": [sa["lat"], sa["lng"]], "to_pos": [sb["lat"], sb["lng"]],
                   "straight_m": round(straight, 1), "path": None, "road_m": None, "flags": []}
            if ok:
                leg["path"] = entry["coordinates"]
                leg["road_m"] = entry["distance_m"]
                leg["flags"] = leg_flags(straight, entry["distance_m"], entry.get("snap_from_m"), entry.get("snap_to_m"))
            out_legs.append(leg)
        route_list.append({"code": route["code"], "name": route["name"],
                           "color": f"#{route['color'] & 0xFFFFFF:06x}", "legs": out_legs})
    data = {"stops": stop_list, "routes": route_list,
            "generated": datetime.datetime.now().strftime("%Y-%m-%d %H:%M")}
    blob = json.dumps(data, separators=(",", ":")).replace("</", "<\\/")
    path = bs.DATA / "road_preview.html"
    path.write_text(PREVIEW_HTML.replace("__DATA__", blob), encoding="utf-8")
    return path


# ------------------------------------------------------------------------ main

def main():
    ap = argparse.ArgumentParser(description="Fetch road paths for every stop-to-stop leg from OpenStreetMap routing (OSRM).")
    ap.add_argument("--contact", default="", help="your email; added to the User-Agent (the OSRM usage policy asks apps to identify themselves)")
    ap.add_argument("--server", default="https://router.project-osrm.org", help="OSRM server (default: the public demo server)")
    ap.add_argument("--delay", type=float, default=1.2, help="seconds between requests (public server: at least 1)")
    ap.add_argument("--force", action="store_true", help="fetch every leg again, even if already saved")
    ap.add_argument("--dry-run", action="store_true", help="only list what would be fetched")
    args = ap.parse_args()

    if any(h in args.server for h in ("project-osrm.org", "openstreetmap.de")) and args.delay < 1.0:
        sys.exit("The public OSRM servers allow at most 1 request per second. Use --delay 1 or higher.")
    user_agent = "USM-Bus-Tracker/1.0 (university final-year project" + (f"; {args.contact})" if args.contact else ")")

    stops, routes = bs.load_network()
    legs = bs.build_legs(routes)
    via = bs.load_via_points()
    cache = bs.load_geometry()

    unique = {}
    for g in legs:
        unique.setdefault(f"{g['from']}-{g['to']}", (g["from"], g["to"]))
    todo = [k for k, (a, b) in unique.items()
            if args.force or k not in cache or cache[k].get("coords") != bs.leg_coords(stops, via, a, b)]
    print(f"{len(legs)} legs on {len(routes)} routes = {len(unique)} different stop-to-stop legs "
          f"({len(legs) - len(unique)} are shared between routes).")
    print(f"{len(unique) - len(todo)} already saved, {len(todo)} to fetch"
          + (f" (about {len(todo) * args.delay / 60:.1f} minutes)." if todo else "."))

    failures = []
    if args.dry_run:
        for k in todo:
            a, b = unique[k]
            print(f"  would fetch: {stops[a]['name']} -> {stops[b]['name']}")
        return

    throttle = Throttle(args.delay)
    for i, key in enumerate(todo, 1):
        a, b = unique[key]
        name = f"{stops[a]['name']} -> {stops[b]['name']}"
        coords = bs.leg_coords(stops, via, a, b)
        result, error = None, None
        for attempt in range(1, MAX_ATTEMPTS + 1):
            throttle.wait()
            try:
                result = fetch_leg(args.server, coords, user_agent)
                break
            except LegError as e:
                error = str(e)
                if not e.retry or attempt == MAX_ATTEMPTS:
                    break
                time.sleep(5 * attempt)
        if result is None:
            print(f"[{i:2d}/{len(todo)}] FAILED  {name}: {error}")
            failures.append((name, error))
            continue
        straight = bs.haversine_m(stops[a]["lat"], stops[a]["lng"], stops[b]["lat"], stops[b]["lng"])
        result["coords"] = coords
        result["fetched"] = datetime.date.today().isoformat()
        cache[key] = result
        save_cache(cache)  # saved after every leg, so a stop halfway loses nothing
        print(f"[{i:2d}/{len(todo)}] ok      {name}: {result['distance_m']:.0f} m (straight line {straight:.0f} m)")

    # ---- report
    print("\n=== Check these legs ===")
    shown = 0
    for key, (a, b) in unique.items():
        entry = cache.get(key)
        if not entry or entry.get("coords") != bs.leg_coords(stops, via, a, b):
            continue
        straight = bs.haversine_m(stops[a]["lat"], stops[a]["lng"], stops[b]["lat"], stops[b]["lng"])
        for flag in leg_flags(straight, entry["distance_m"], entry.get("snap_from_m"), entry.get("snap_to_m")):
            print(f"  {stops[a]['name']} -> {stops[b]['name']}: {flag}")
            shown += 1
    if not shown:
        print("  no automatic warnings")
    if failures:
        print("\n=== Legs that could not be fetched ===")
        for name, error in failures:
            print(f"  {name}: {error}")
        print("  Try again later (the free server is sometimes busy). If it keeps failing for one leg,\n"
              "  add via points for it in data/via_points.csv, or trace that leg by hand.")

    preview = write_preview(stops, routes, legs, cache, via)
    print(f"\nWrote {bs.GEOMETRY_FILE.name} and {preview.name} in {bs.DATA}")
    print("Next: 1) open data/road_preview.html in your browser and check every route")
    print("      2) python3 db/build_seed.py   (rebuilds seed.sql with the real distances)")
    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
