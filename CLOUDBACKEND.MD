
## Cloud Server Deployment Guide (Ubuntu Linux VM)

Follow this step-by-step guide to deploy the complete 6-container Docker backend (`mosquitto`, `postgres`, `redis`, `ingest`, `api`, `map-editor`) on any cloud provider (AWS EC2, Google Cloud Compute Engine, DigitalOcean, Azure, etc.).

---

### Step 1: Zip the `backend/` Folder (Local Machine)

From your repository root on your local machine (macOS/Linux), compress the `backend/` folder while excluding any local `.env` secrets or Python cache files:

```bash
zip -r backend.zip backend/ -x "backend/.env" "*/__pycache__/*" "*.pyc" "*.DS_Store"
```

---

### Step 2: Spin Up a Cloud Server

Provision a Linux virtual machine on your chosen cloud provider with the following minimum specs:

* **OS:** Ubuntu 22.04 LTS or Ubuntu 24.04 LTS (64-bit)
* **Compute:** 1–2 vCPU, **2 GB RAM** (minimum recommended for PostgreSQL + Redis + Python services)
* **Storage:** 20 GB SSD
* **Network:** Public IPv4 address enabled

Note down your server's **Public IP** (e.g., `<CLOUD_IP>`) and SSH credentials (username such as `ubuntu` or `root`, plus your `.pem` key or password).

---

### Step 3: Connect to the Cloud Server & Install Docker + `unzip`

SSH into your newly created cloud VM:

```bash
# If using an SSH key (e.g., AWS EC2):
ssh -i /path/to/your-key.pem ubuntu@<CLOUD_IP>

# Or if using password authentication:
ssh ubuntu@<CLOUD_IP>
```

Once logged in, update packages, install `unzip`, and install **Docker Engine + Docker Compose v2**:

```bash
# 1. Update apt and install unzip + curl
sudo apt update && sudo apt install -y unzip curl

# 2. Install Docker (official convenience script)
curl -fsSL https://get.docker.com | sudo sh

# 3. Allow your user to run docker without sudo
sudo usermod -aG docker $USER
newgrp docker

# 4. Verify Docker and Docker Compose v2 are installed
docker --version
docker compose version
```

---

### Step 4: Upload `backend.zip` to the Cloud Server

Open a **new terminal on your local machine** (in the folder containing `backend.zip`) and upload the archive via `scp` (note the trailing `:~` destination):

```bash
# With SSH key:
scp -i /path/to/your-key.pem backend.zip ubuntu@<CLOUD_IP>:~

# Or with password authentication:
scp backend.zip ubuntu@<CLOUD_IP>:~
```

---

### Step 5: Unzip and Navigate into `backend/`

Switch back to your **cloud server SSH terminal**:

```bash
unzip backend.zip
cd backend
```

*(Optional: delete the archive once extracted with `rm ~/backend.zip`.)*

---

### Step 6: Create & Configure `.env`

Copy the environment template to `.env` and open it for editing:

```bash
cp .env.example .env
nano .env
```

Update the values for your cloud deployment:

```env
# PostgreSQL (Cold Tier) — set a strong password for cloud hosting
POSTGRES_USER=usm
POSTGRES_PASSWORD=CHANGE_THIS_STRONG_PASSWORD
POSTGRES_DB=usmbus

# MQTT Broker (internal Docker network hostname)
MQTT_HOST=mosquitto
MQTT_PORT=1883
MQTT_USER=gpsuser
MQTT_PASS=CHANGE_THIS_MQTT_PASSWORD

# Ingest Service Settings
LOG_LEVEL=INFO
BBOX_ENABLED=true
BBOX=5.340,100.285,5.370,100.320
```

Save and exit `nano` (**`Ctrl + O`** → **`Enter`** → **`Ctrl + X`**).

---

### Step 7: Build & Start the Docker Stack

Launch all 6 containers in detached mode (note the double-dash `--build`):

```bash
docker compose up -d --build
```

Wait ~10 seconds for PostgreSQL to initialize and auto-load `db/full_dump.sql`, then verify all containers are running and healthy:

```bash
docker compose ps
curl http://localhost:8000/health
```

Expected output from `/health`:

```json
{"status":"ok","postgres":"ok","redis":"ok"}
```

---

### Step 8: Configure Firewall Rules

To allow your ESP32 tracker and Flutter app to reach the cloud server, open the required inbound TCP ports in **both** your cloud provider's Firewall / Security Group **and** Ubuntu's `ufw` (if active).

#### Required Inbound Ports

|                  Port | Protocol | Service                                 | Action                                               |
| --------------------: | -------- | --------------------------------------- | ---------------------------------------------------- |
|          **22** | TCP      | SSH                                     | **Allow** (restrict to your IP if possible)    |
|        **1883** | TCP      | Mosquitto MQTT Broker (ESP32 telemetry) | **Allow**                                      |
|        **8000** | TCP      | FastAPI Server (Flutter app REST API)   | **Allow**                                      |
|        **8080** | TCP      | Map Editor & Virtual Bus Simulator      | **Allow** (optional; close after demo)         |
| **5432 / 6379** | TCP      | PostgreSQL / Redis                      | **Keep CLOSED** (internal Docker network only) |

#### 1. Cloud Provider Firewall (AWS Security Group / GCP VPC Firewall / DigitalOcean Firewall)

Add inbound TCP rules allowing ports **`1883`**, **`8000`**, and **`8080`** from `0.0.0.0/0` (leaving `5432` and `6379` blocked).

#### 2. Ubuntu OS Firewall (`ufw`, if enabled)

Check if `ufw` is active on your VM (`sudo ufw status`). If it is active, allow the same ports:

```bash
sudo ufw allow 22/tcp
sudo ufw allow 1883/tcp
sudo ufw allow 8000/tcp
sudo ufw allow 8080/tcp
sudo ufw reload
```

---

### Step 9: Verify Public Access & Connect Devices

From your **local machine**, confirm the cloud API is reachable over the internet:

```bash
curl http://<CLOUD_IP>:8000/health
```

Then point your clients to your cloud server:

* **ESP32 Firmware (`bus_tracker.ino`):** Set `MQTT_HOST = "<CLOUD_IP>"` and `MQTT_PORT = 1883`.
* **Flutter App:** Launch pointing to your cloud IP:
  ```bash
  flutter run -d chrome --dart-define=USE_STUBS=false --dart-define=API_BASE_URL=http://<CLOUD_IP>:8000
  ```
* **Map Editor & Simulator:** Open `http://<CLOUD_IP>:8080` in your browser.
