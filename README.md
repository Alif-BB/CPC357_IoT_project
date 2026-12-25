
# USM Real-Time Campus Bus Tracker (CPC357)

A real-time IoT campus public transport tracking and telemetry analytics system built for **Universiti Sains Malaysia (USM)** Main Campus commuter buses, supporting **UN Sustainable Development Goal (SDG) 11: Sustainable Cities and Communities**.

> **Course:** CPC357 – IoT Architecture & Smart Applications, School of Computer Sciences, Universiti Sains Malaysia
> **Demo Video (YouTube):** `[INSERT_YOUR_YOUTUBE_LINK_HERE]`

---

## Group Members

| No. | Name                           | Matric No.       |
| --- | ------------------------------ | ---------------- |
| 1   | Mohamad Alif Ridzuan Bin Ahmad | 22300072         |
| 2   | `[Group Member 2 Name]`      | `[Matric No.]` |
| 3   | `[Group Member 3 Name]`      | `[Matric No.]` |

---

## Project Overview

Unpredictable campus bus schedules cause long waiting times and encourage students to rely on private vehicles, worsening campus traffic congestion and carbon emissions. This project solves that gap with an end-to-end IoT pipeline:

1. **IoT Edge Tracker:** An **ESP32 + u-blox NEO-6M GPS** module mounted inside a vehicle publishes live coordinates, speed, satellite count, and UTC timestamps every **3 seconds** over **MQTT**.
2. **Self-Hosted Docker Backend:** A containerized microservices stack ingests telemetry, filters GPS outliers (USM bounding box, >80 km/h speed cap, >100 m Haversine jump check), computes a **3-point rolling smoothed speed (`V_smooth`)**, writes live state immediately to **Redis (Hot Tier)**, and batch-persists history every 30 seconds to **PostgreSQL (Cold Tier)**.
3. **Visualization & Analytics App (Flutter):** A cross-platform Flutter application (Web/Android) connects to a **FastAPI** server to display:
   - **Live Bus Map:** Real-time bus positions, 5 USM shuttle routes (Routes A–E, 52 road-snapped segments), and 19 campus bus stops.
   - **Telemetry Analytics Dashboard:** Historical Route A field-test KPIs, a **Raw GPS vs. 3-Point Smoothed Speed** line chart, and the recorded GPS trail on OpenStreetMap.
4. **Interactive Map Editor & Virtual Bus Simulator:** A browser-based tool (`:8080`) for editing stops/waypoints and replaying virtual buses (`vbus_a`–`vbus_e`) over MQTT so evaluators can test live tracking without physical hardware.

---

## System Architecture

```text
  Vehicle / Bus                   Self-Hosted Server (Docker Compose)                     User Device
 ┌──────────────────┐   Wi-Fi    ┌───────────────┐   ┌───────────────────────────────┐   ┌──────────────┐
 │ ESP32            │ ─────────► │ Mosquitto     │──►│ Ingest Service (Python)       │   │ Flutter App  │
 │ + NEO-6M GPS     │  MQTT      │ Broker (:1883)│   │ Validate → Filter → Smooth    │   │ • Live Map   │
 │ (every 3 s)      │            └───────────────┘   │   ├─► Redis      (Hot Tier)   │   │ • Analytics  │
 └──────────────────┘                    ▲           │   └─► PostgreSQL (Cold Tier,  │   └──────▲───────┘
                                         │           │        30 s batch writes)     │          │ HTTP/JSON
                                ┌────────┴────────┐  └──────────────┬────────────────┘   ┌──────┴───────┐
                                │ Map Editor &    │                 └───────────────────►│ FastAPI      │
                                │ Virtual Bus Sim │  (:8080)                             │ Server(:8000)│
                                └─────────────────┘                                      └──────────────┘
```

---

## Repository Structure

```text
.
├── README.md                              # Project documentation & setup guide
├── pubspec.yaml                           # Flutter dependencies
├── lib/                                   # Flutter frontend (Live Map + Analytics tab)
│   ├── core/constants/app_constants.dart  # SRD parameters & API base URL config
│   ├── data/                              # Models, Riverpod providers, API repository
│   └── features/                          # Live Map & Route A Analytics screens
├── firmware/
│   └── bus_tracker/
│       └── bus_tracker.ino                # ESP32 + NEO-6M Arduino sketch
└── backend/
    ├── docker-compose.yml                 # Full 6-container backend stack
    ├── .env.example                       # Environment template (copy to .env)
    ├── mosquitto/mosquitto.conf           # MQTT broker configuration
    ├── db/
    │   ├── full_dump.sql                  # Auto-loaded DB snapshot (schema + routes + Route A test data)
    │   ├── init.sql                       # PostgreSQL relational schema (reference)
    │   ├── build_seed.py                  # CSV-to-SQL static transit seeder
    │   └── fetch_road_geometry.py         # OSRM road-path fetcher
    ├── data/                              # USM stops & routes CSVs
    ├── ingest/                            # MQTT subscriber, outlier filter & 2-tier writer
    ├── api/                               # FastAPI REST & analytics server
    └── map-editor/                        # Leaflet DB editor & virtual bus MQTT simulator
```

---

## Hardware Setup & Wiring

### Components Used

| Component                                         | Role & Justification                                                                                                                                                                      |
| ------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **ESP32 Development Board**                 | Dual-core 32-bit microcontroller with built-in 2.4 GHz Wi-Fi and multiple hardware UARTs (`Serial2`) at low cost, ideal for publishing lightweight MQTT telemetry over mobile hotspots. |
| **u-blox NEO-6M GPS Module**                | Dedicated GNSS receiver with ceramic patch antenna providing NMEA position, ground speed, UTC time, satellite count, and HDOP at 1 Hz over UART.                                          |
| **5V USB Power Bank / 12V Car USB Adapter** | Portable power supply for field testing on campus vehicles.                                                                                                                               |
| **Self-Hosted Server (Ubuntu + Docker)**    | Hosts Mosquitto, Redis, PostgreSQL, Ingest, FastAPI, and Map Editor containers locally (approved alternative to cloud hosting).                                                           |

### Pinout (ESP32 ↔ NEO-6M)

| NEO-6M Pin    | ESP32 Pin                   | Notes                                         |
| ------------- | --------------------------- | --------------------------------------------- |
| **TX**  | **GPIO 16 (`RX2`)** | UART2 receive (9600 baud)                     |
| **RX**  | **GPIO 17 (`TX2`)** | UART2 transmit (9600 baud)                    |
| **VCC** | **3V3 or 5V**         | Match your breakout board's voltage regulator |
| **GND** | **GND**               | Common ground                                 |

---

## Dependencies & Requirements

### 1. System / Evaluator Prerequisites

* **Docker** & **Docker Compose (v2)**
* **Flutter SDK** (3.x+) & **Google Chrome** (for running the web build)

### 2. Backend (Python 3.12 — auto-installed inside Docker)

* **Ingest (`backend/ingest/requirements.txt`):** `paho-mqtt`, `redis`, `SQLAlchemy`, `psycopg[binary]`
* **API & Map Editor (`backend/api/requirements.txt`):** `fastapi`, `uvicorn`, `redis`, `SQLAlchemy`, `psycopg[binary]`, `paho-mqtt`
* **Container Images:** `eclipse-mosquitto:2`, `postgres:16-alpine`, `redis:7-alpine`, `python:3.12-slim`

### 3. Frontend (Flutter / Dart — `pubspec.yaml`)

* `flutter_map` & `latlong2` (OpenStreetMap interactive map & polylines)
* `fl_chart` (Raw vs. Smoothed Speed telemetry line chart)
* `flutter_riverpod` (state management)
* `http` (REST API client)
* `geolocator` (device location services)

### 4. Firmware (Arduino IDE — only needed if flashing physical hardware)

* **ESP32 Board Package** (by Espressif Systems)
* **`PubSubClient`** (by Nick O'Leary)
* **`TinyGPSPlus`** (by Mikal Hart)

---

## Quick Start (Evaluator Guide)

Follow these 3 steps to run the complete system locally with pre-loaded USM routes, 19 bus stops, and real Route A field-test telemetry:

### Step 1: Start the Backend Stack

```bash
cd backend
cp .env.example .env
docker compose up -d --build
```

Wait ~10 seconds for PostgreSQL to auto-load `db/full_dump.sql`, then verify all 6 containers are healthy:

```bash
docker compose ps
curl http://localhost:8000/health
```

### Step 2: Launch the Flutter App

From the **repository root**:

```bash
flutter pub get
flutter run -d chrome
```

* **Live Map Tab:** Displays all 5 USM routes (A–E) and 19 campus stops.
* **Analytics Tab:** Displays KPIs, the **Raw vs. 3-Point Smoothed Speed** chart, and the recorded GPS trail from our real Route A car test (`bus_id = 1`).

### Step 3: Stream Live Telemetry (No Hardware Required)

To watch live buses move on the Flutter Live Map in real time:

1. Open the **Map Editor & Simulator** at **`http://localhost:8080`**.
2. Switch to the **Buses** tab and click **Start All** (publishes real MQTT packets every 3 seconds through Mosquitto → Ingest → Redis → FastAPI → Flutter).

---

## Flashing the Physical ESP32 Tracker (Optional)

1. Open `firmware/bus_tracker/bus_tracker.ino` in **Arduino IDE**.
2. Install `PubSubClient` and `TinyGPSPlus` via **Library Manager**.
3. Update the configuration block at the top of the sketch with your **2.4 GHz** Wi-Fi credentials and server/tunnel `MQTT_HOST` and `MQTT_PORT`.
4. Select your ESP32 board and upload. Take the device outdoors under clear sky (first GPS cold start takes 1–3 minutes).
5. Monitor live diagnostics from the server:
   ```bash
   docker compose exec mosquitto mosquitto_sub -h localhost -t "gps/esp32/#" -v
   ```

---

## API Endpoints & MQTT Topics

### REST API (`http://localhost:8000`)

| Method & Endpoint                            | Description                                              | Source                          |
| -------------------------------------------- | -------------------------------------------------------- | ------------------------------- |
| `GET /health`                              | Verifies PostgreSQL and Redis connectivity               | Postgres + Redis                |
| `GET /api/v1/stops`                        | Returns all 19 USM campus bus stops                      | PostgreSQL                      |
| `GET /api/v1/routes`                       | Returns all 5 active routes and 52 road-snapped segments | Redis cache / PostgreSQL        |
| `GET /api/v1/buses/live`                   | Returns live bus positions and `smoothed_speed_kmh`    | Redis (`bus:live:*`)          |
| `GET /api/v1/analytics/telemetry?bus_id=1` | Returns historical telemetry summary and GPS points      | PostgreSQL (`telemetry_logs`) |
| `GET /api/v1/segment-speeds`               | Returns historical segment speed profiles                | PostgreSQL                      |

### MQTT Topics (`:1883`)

| Topic                        | Purpose                                                                                   |
| ---------------------------- | ----------------------------------------------------------------------------------------- |
| `gps/<device_id>/location` | Live GPS JSON payload (`lat`, `lng`, `speed`, `ts`, `sats`, `hdop`) every 3 s |
| `gps/<device_id>/status`   | Retained `online` status with broker Last Will `offline`                              |
| `gps/<device_id>/debug`    | Non-persisted Wi-Fi/GPS diagnostics (`chars`, `sats`, `fix`, `rssi`)              |
| `gps/<device_id>/raw`      | Non-persisted raw NMEA stream for field troubleshooting                                   |

---

## Field Test Verification

On **24 December 2026**, the physical ESP32 + NEO-6M tracker was field-tested in a moving vehicle along **USM Route A (Aman Damai loop)** using a 2.4 GHz mobile hotspot bridged to the self-hosted server via a TCP tunnel. Real-time telemetry was filtered, smoothed, cached in Redis, batch-written to PostgreSQL, and visualized in the Flutter Analytics tab (pre-loaded in `backend/db/full_dump.sql`).

---

## SDG 11 Impact Alignment

* **Target 11.2 (Sustainable & Accessible Public Transport):** Eliminates waiting uncertainty for USM students by delivering real-time shuttle visibility and open-access tracking without requiring user login.
* **Target 11.6 (Reducing Urban Environmental Impact):** Encourages modal shift from private cars and motorcycles to campus shuttle buses, directly helping reduce campus traffic congestion and vehicle emissions in Penang.

---

## Attribution & Licences

* Campus road geometry and map tiles are derived from **OpenStreetMap** data (**© OpenStreetMap contributors**, licensed under ODbL) routed via OSRM.
