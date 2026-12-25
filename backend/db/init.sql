-- =============================================================================
-- USM Bus Tracker - PostgreSQL "cold tier" schema (SRD Section 3.8.5, Figure 13)
--
-- This file runs automatically ONCE, the first time the postgres container
-- starts with an empty data volume. Column names match the JSON keys that the
-- Flutter models (lib/data/models/*.dart) already read, so the future FastAPI
-- server can return rows with almost no translation.
--
-- NOTE: I could not see the ERD image (Figure 13), so compare this against it.
-- =============================================================================

-- ---------- Static campus transit topology ----------------------------------

CREATE TABLE routes (
    route_id     SERIAL PRIMARY KEY,
    route_code   VARCHAR(10)  NOT NULL UNIQUE,
    route_name   VARCHAR(100) NOT NULL,
    is_active    BOOLEAN      NOT NULL DEFAULT TRUE,
    -- ARGB colour used by the app (default = 0xFF5B21B6, deep purple)
    color_value  BIGINT       NOT NULL DEFAULT 4284162486
);

CREATE TABLE bus_stops (
    stop_id            SERIAL PRIMARY KEY,
    stop_name          VARCHAR(100)     NOT NULL,
    latitude           DOUBLE PRECISION NOT NULL,
    longitude          DOUBLE PRECISION NOT NULL,
    geofence_radius_m  REAL             NOT NULL DEFAULT 25   -- stop zone (SRD Table 2)
);

CREATE TABLE route_segments (
    segment_id      SERIAL PRIMARY KEY,
    route_id        INTEGER NOT NULL REFERENCES routes(route_id)    ON DELETE CASCADE,
    from_stop_id    INTEGER NOT NULL REFERENCES bus_stops(stop_id),
    to_stop_id      INTEGER NOT NULL REFERENCES bus_stops(stop_id),
    sequence_order  INTEGER NOT NULL,
    distance_m      REAL    NOT NULL,
    -- ordered [{"latitude":..,"longitude":..}, ...] tracing the road
    waypoints       JSONB   NOT NULL DEFAULT '[]'::jsonb,
    UNIQUE (route_id, sequence_order)
);

CREATE TABLE campus_blocks (
    block_id    SERIAL PRIMARY KEY,
    block_name  VARCHAR(120)     NOT NULL,
    latitude    DOUBLE PRECISION NOT NULL,
    longitude   DOUBLE PRECISION NOT NULL
);

-- Junction table: which stops are within walking distance of a block
CREATE TABLE block_nearby_stops (
    block_id         INTEGER NOT NULL REFERENCES campus_blocks(block_id) ON DELETE CASCADE,
    stop_id          INTEGER NOT NULL REFERENCES bus_stops(stop_id)      ON DELETE CASCADE,
    walk_distance_m  REAL    NOT NULL,
    est_walk_time_s  INTEGER NOT NULL,
    PRIMARY KEY (block_id, stop_id)
);

-- ---------- Buses and telemetry ---------------------------------------------

CREATE TABLE buses (
    bus_id        SERIAL PRIMARY KEY,
    -- the <device> part of the MQTT topic gps/<device>/location
    device_id     VARCHAR(50) NOT NULL UNIQUE,
    plate_number  VARCHAR(30) NOT NULL,
    route_id      INTEGER REFERENCES routes(route_id) ON DELETE SET NULL,
    is_active     BOOLEAN NOT NULL DEFAULT TRUE
);

-- One row per accepted GPS reading, inserted in 30-second batches (UC-09)
CREATE TABLE telemetry_logs (
    log_id              BIGSERIAL PRIMARY KEY,
    bus_id              INTEGER          NOT NULL REFERENCES buses(bus_id) ON DELETE CASCADE,
    recorded_at         TIMESTAMPTZ      NOT NULL,
    latitude            DOUBLE PRECISION NOT NULL,
    longitude           DOUBLE PRECISION NOT NULL,
    speed_kmh           REAL             NOT NULL,
    smoothed_speed_kmh  REAL             NOT NULL,
    hdop                REAL,
    satellites          SMALLINT,
    -- filled later, once readings are matched to a route segment
    segment_id          INTEGER REFERENCES route_segments(segment_id) ON DELETE SET NULL
);
CREATE INDEX idx_telemetry_bus_time ON telemetry_logs (bus_id, recorded_at DESC);
CREATE INDEX idx_telemetry_segment  ON telemetry_logs (segment_id, recorded_at)
    WHERE segment_id IS NOT NULL;

-- Aggregated V_history per segment (read by the app's adaptive ETA)
CREATE TABLE segment_speed_profiles (
    profile_id     SERIAL PRIMARY KEY,
    segment_id     INTEGER     NOT NULL REFERENCES route_segments(segment_id) ON DELETE CASCADE,
    time_period    VARCHAR(20) NOT NULL DEFAULT 'default',
    avg_speed_kmh  REAL        NOT NULL,
    sample_count   INTEGER     NOT NULL DEFAULT 0,
    last_updated   TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (segment_id, time_period)
);

-- ---------- Seed: register your test tracker --------------------------------
-- The ingest service rejects any device that is not listed here ("known bus ID").
INSERT INTO buses (device_id, plate_number) VALUES ('esp32', 'ESP32 Test Tracker');
