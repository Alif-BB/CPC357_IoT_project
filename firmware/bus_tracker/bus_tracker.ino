// USM Real-Time Bus Tracker - ESP32 + NEO-6M GPS Tracker Firmware (SRD UC-08)
//
// MQTT Topics:
//   gps/<DEVICE_ID>/location : JSON fix every 3 s (ingested to Redis & PostgreSQL)
//   gps/<DEVICE_ID>/status   : retained "online" / last-will "offline"
//   gps/<DEVICE_ID>/debug    : parsed GPS/Wi-Fi diagnostics every 3 s (ignored by ingest)
//   gps/<DEVICE_ID>/raw      : raw NMEA serial output every 3 s (ignored by ingest)
//
// Wiring:
//   NEO-6M TX  -> ESP32 GPIO16 (RX2)
//   NEO-6M RX  -> ESP32 GPIO17 (TX2)
//   NEO-6M VCC -> 3V3 / 5V (check module spec)
//   NEO-6M GND -> GND
//
// Required Arduino Libraries:
//   - WiFi (built-in with ESP32 board package)
//   - PubSubClient (by Nick O'Leary)
//   - TinyGPSPlus (by Mikal Hart)

#include <WiFi.h>
#include <PubSubClient.h>
#include <TinyGPSPlus.h>

// ===================== CONFIGURATION =====================
const char* WIFI_SSID = "YOUR_2_4GHZ_WIFI_SSID";
const char* WIFI_PASS = "YOUR_WIFI_PASSWORD";
const char* MQTT_HOST = "YOUR_SERVER_IP_OR_TUNNEL_HOST";
const int   MQTT_PORT = 1883;
const char* MQTT_USER = "gpsuser";
const char* MQTT_PASS = "YOUR_MQTT_PASSWORD";
const char* DEVICE_ID = "esp32";   // must match buses.device_id in PostgreSQL
// =========================================================

const unsigned long PUBLISH_INTERVAL_MS = 3000;  // 3-second telemetry interval

WiFiClient wifiClient;
PubSubClient mqtt(wifiClient);
TinyGPSPlus gps;

char topicLocation[64];
char topicStatus[64];
char topicDebug[64];
char topicRaw[64];

const size_t RAW_BUF_MAX = 400;
char rawBuf[RAW_BUF_MAX + 1];
size_t rawLen = 0;

void ensureMqtt() {
  static unsigned long lastAttempt = 0;
  if (WiFi.status() != WL_CONNECTED || mqtt.connected()) return;
  if (millis() - lastAttempt < 3000) return;
  lastAttempt = millis();

  Serial.print("MQTT connecting... ");
  if (mqtt.connect(DEVICE_ID, MQTT_USER, MQTT_PASS, topicStatus, 0, true, "offline")) {
    Serial.println("OK");
    mqtt.publish(topicStatus, "online", true);
  } else {
    Serial.print("failed, rc=");
    Serial.println(mqtt.state());
  }
}

void publishDebug() {
  bool hasLoc = gps.location.isValid();
  char msg[220];
  snprintf(msg, sizeof(msg),
           "{\"up_s\":%lu,\"rssi\":%d,\"chars\":%lu,\"nmea_ok\":%lu,\"nmea_bad\":%lu,"
           "\"sats\":%d,\"fix\":%s,\"age_ms\":%ld,\"hdop\":%.1f}",
           (unsigned long)(millis() / 1000), (int)WiFi.RSSI(),
           (unsigned long)gps.charsProcessed(),
           (unsigned long)gps.passedChecksum(), (unsigned long)gps.failedChecksum(),
           (int)gps.satellites.value(), hasLoc ? "true" : "false",
           hasLoc ? (long)gps.location.age() : -1L, gps.hdop.hdop());
  mqtt.publish(topicDebug, msg);
}

void publishRaw() {
  if (rawLen == 0) {
    mqtt.publish(topicRaw, "(no bytes received from GPS)");
  } else {
    rawBuf[rawLen] = '\0';
    mqtt.publish(topicRaw, rawBuf);
    rawLen = 0;
  }
}

void publishLocation() {
  bool hasFix = gps.location.isValid() && gps.location.age() < 2000 &&
                gps.date.isValid() && gps.time.isValid();
  if (!hasFix) {
    Serial.printf("Waiting for GPS fix... sats=%d chars=%lu\n",
                  (int)gps.satellites.value(), (unsigned long)gps.charsProcessed());
    return;
  }

  char msg[200];
  snprintf(msg, sizeof(msg),
           "{\"lat\":%.6f,\"lng\":%.6f,\"speed\":%.1f,"
           "\"ts\":\"%04d-%02d-%02dT%02d:%02d:%02dZ\",\"sats\":%d,\"hdop\":%.1f}",
           gps.location.lat(), gps.location.lng(), gps.speed.kmph(),
           gps.date.year(), gps.date.month(), gps.date.day(),
           gps.time.hour(), gps.time.minute(), gps.time.second(),
           (int)gps.satellites.value(), gps.hdop.hdop());

  if (mqtt.publish(topicLocation, msg)) {
    Serial.println(msg);
  } else {
    Serial.println("publish failed");
  }
}

void setup() {
  Serial.begin(115200);
  Serial2.begin(9600, SERIAL_8N1, 16, 17);  // NEO-6M GPS on GPIO16 (RX2) / GPIO17 (TX2)

  snprintf(topicLocation, sizeof(topicLocation), "gps/%s/location", DEVICE_ID);
  snprintf(topicStatus, sizeof(topicStatus), "gps/%s/status", DEVICE_ID);
  snprintf(topicDebug, sizeof(topicDebug), "gps/%s/debug", DEVICE_ID);
  snprintf(topicRaw, sizeof(topicRaw), "gps/%s/raw", DEVICE_ID);

  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
    Serial.print(".");
  }
  Serial.print("\nWiFi OK, IP: ");
  Serial.println(WiFi.localIP());

  mqtt.setServer(MQTT_HOST, MQTT_PORT);
  mqtt.setBufferSize(512);
}

void loop() {
  while (Serial2.available()) {
    char c = Serial2.read();
    gps.encode(c);
    if (rawLen < RAW_BUF_MAX) {
      rawBuf[rawLen++] = ((c >= 32 && c <= 126) || c == '\n' || c == '\r') ? c : '?';
    }
  }

  ensureMqtt();
  mqtt.loop();

  static unsigned long last = 0;
  if (millis() - last >= PUBLISH_INTERVAL_MS) {
    last = millis();
    if (mqtt.connected()) {
      publishDebug();
      publishRaw();
      publishLocation();
    }
  }
}
