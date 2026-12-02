// halo_wifi.h: HALO live video over Wi-Fi (Stage 1)
//
// Bluetooth carries a few small frames a second at best. Over Wi-Fi the glasses stream continuously,
// as fast as the camera and the board can compress (Bluetooth stays on for everything else).
//
// Set up once from a computer, with the glasses plugged in by USB:
//   python tools/halo_wifi.py
// You type your Wi-Fi name and password into that tool; they're saved on the board, not in this code.
// It then prints the address to open on your phone, for example
//   http://halo.local/?key=0123456789abcdef
// The key is made up by the board the first time and kept. Without it the camera can't be watched, so
// other people on the same Wi-Fi can't see what you see. Video is never recorded or stored.
//
// The ESP32 only uses 2.4 GHz Wi-Fi. For an iPhone Personal Hotspot, turn on "Maximize Compatibility".
//
// Serial commands (115200 baud, one per line; tools/halo_wifi.py sends these for you):
//   WIFI <name><TAB><password>   join this Wi-Fi and remember it
//   WIFI?                        show the status and the viewing address
//   WIFI OFF                     forget the Wi-Fi
//   WIFI NEWKEY                  make a new viewing key (old addresses stop working)
//
// Included by halo_stage1.ino after the frame pipeline: uses frameNewerThan(), frameRelease(),
// streamViewers, liveLevel, sizeWanted and softJpeg from there.

#pragma once
#include <WiFi.h>
#include <ESPmDNS.h>
#include <Preferences.h>
#include "esp_http_server.h"
#include <Update.h>

namespace hwifi {

Preferences prefs;
String ssid, pass;
char key[17] = "";
httpd_handle_t ctrlServer = nullptr, streamServer = nullptr;
bool serversUp = false, wasUp = false, toldFail = false;
uint32_t joinAt = 0;
volatile uint32_t sentFrames = 0, sentBytes = 0;
uint32_t statAt = 0, statFrames = 0, statBytes = 0;
float fps = 0, kbPerFrame = 0;

void makeKey() {
  static const char HEX_DIGITS[] = "0123456789abcdef";
  for (int i = 0; i < 16; i++) key[i] = HEX_DIGITS[esp_random() & 15];
  key[16] = 0;
  prefs.putString("key", key);
}

String address() { return String("http://") + WiFi.localIP().toString() + "/?key=" + key; }
String niceAddress() { return String("http://halo.local/?key=") + key; }

const char *sizeName() {
  if (softJpeg) return liveLevel == 0 ? "400x300" : "800x600";
  static const char *names[] = { "320x240", "480x320", "640x480" };
  return names[liveLevel];
}

bool keyOk(httpd_req_t *req) {
  char q[96], k[24];
  if (httpd_req_get_url_query_str(req, q, sizeof q) == ESP_OK &&
      httpd_query_key_value(q, "key", k, sizeof k) == ESP_OK && strcmp(k, key) == 0) return true;
  httpd_resp_set_status(req, "403 Forbidden");
  httpd_resp_set_type(req, "text/plain");
  httpd_resp_sendstr(req, "HALO: this address needs the viewing key. Run tools/halo_wifi.py to see it.");
  return false;
}

// the live-view page: the video plus a fast / detailed switch
const char PAGE[] = R"HTML(<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>HALO live</title>
<style>
  body { margin: 0; background: #05080c; color: #cfe9ff; font: 15px -apple-system, system-ui, sans-serif;
         display: flex; flex-direction: column; align-items: center; }
  img { width: 100%; max-width: 960px; display: block; background: #000; aspect-ratio: 4 / 3; }
  .bar { display: flex; gap: 10px; align-items: center; padding: 12px; flex-wrap: wrap; justify-content: center; }
  button { background: #12202c; color: #cfe9ff; border: 1px solid #2a4458; border-radius: 8px; padding: 8px 16px; font: inherit; }
  button.on { background: #7ff0ff; color: #05080c; border-color: #7ff0ff; }
  #st { font-variant-numeric: tabular-nums; opacity: .8; }
</style></head><body>
<img id="v" alt="HALO live camera">
<div class="bar">
  <button id="b1">Fast</button><button id="b2">Detailed</button>
  <span id="st">connecting...</span>
</div>
<script>
  const k = new URLSearchParams(location.search).get('key') || '';
  const q = 'key=' + encodeURIComponent(k);
  const v = document.getElementById('v'), st = document.getElementById('st');
  const b1 = document.getElementById('b1'), b2 = document.getElementById('b2');
  function play() { v.src = 'http://' + location.hostname + ':81/stream?' + q + '&t=' + Date.now(); }
  v.onerror = () => setTimeout(play, 1000);          // reconnect after sleep or a Wi-Fi hiccup
  play();
  async function poll() {
    try {
      const s = await (await fetch('/status?' + q)).json();
      st.textContent = `${s.fps.toFixed(1)} fps · ${s.kb.toFixed(1)} KB · ${s.size} · Wi-Fi ${s.rssi} dBm`;
      b1.className = s.level == 0 ? 'on' : ''; b2.className = s.level > 0 ? 'on' : '';
    } catch (e) { st.textContent = 'offline'; }
  }
  const size = l => fetch('/size?' + q + '&l=' + l).then(poll);
  b1.onclick = () => size(1); b2.onclick = () => size(2);
  setInterval(poll, 1000); poll();
</script></body></html>)HTML";

esp_err_t pageHandler(httpd_req_t *req) {
  if (!keyOk(req)) return ESP_OK;
  httpd_resp_set_type(req, "text/html");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  return httpd_resp_send(req, PAGE, HTTPD_RESP_USE_STRLEN);
}

esp_err_t statusHandler(httpd_req_t *req) {
  if (!keyOk(req)) return ESP_OK;
  char j[260];
  snprintf(j, sizeof j, "{\"fps\":%.1f,\"kb\":%.1f,\"level\":%d,\"size\":\"%s\",\"rssi\":%d,\"viewers\":%d,"
                        "\"display\":%s,\"screen\":\"%s\",\"orient\":%d,\"sda\":%d,\"scl\":%d}",
           fps, kbPerFrame, (int)liveLevel, sizeName(), (int)WiFi.RSSI(), (int)streamViewers,
           oledOk ? "true" : "false", smallScreen ? "small" : "big", screenOrient, I2C_SDA, I2C_SCL);
  httpd_resp_set_type(req, "application/json");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  return httpd_resp_sendstr(req, j);
}

// display size: /screen?l=small or /screen?l=big; orientation: /screen?o=0..3 (both remembered)
esp_err_t screenHandler(httpd_req_t *req) {
  if (!keyOk(req)) return ESP_OK;
  char q[96], l[8];
  if (httpd_req_get_url_query_str(req, q, sizeof q) == ESP_OK && httpd_query_key_value(q, "l", l, sizeof l) == ESP_OK) {
    if (!strcmp(l, "small")) screenWanted = 1;
    else if (!strcmp(l, "big")) screenWanted = 0;
  }
  char o[4];
  if (httpd_req_get_url_query_str(req, q, sizeof q) == ESP_OK && httpd_query_key_value(q, "o", o, sizeof o) == ESP_OK &&
      o[0] >= '0' && o[0] <= '3') orientWanted = o[0] - '0';
  return httpd_resp_sendstr(req, "ok");
}

// Pin finder: lists which test pins read LOW. Touch a labelled pin to GND with a wire and it shows up
// here, which tells us that label's real chip pin. Only while no display is in use on those wires.
esp_err_t pinsHandler(httpd_req_t *req) {
  if (!keyOk(req)) return ESP_OK;
  static const int PINS[] = { 0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 16, 19, 20, 46 };
  String j = "{\"low\":[";
  bool first = true;
  if (!oledOk) {
    xSemaphoreTake(i2cLock, portMAX_DELAY);
    Wire.end();
    for (int p : PINS) {
      pinMode(p, INPUT_PULLUP);
      delayMicroseconds(200);
      if (digitalRead(p) == LOW) { j += first ? "" : ","; j += p; first = false; }
    }
    Wire.begin(I2C_SDA, I2C_SCL, 400000);
    xSemaphoreGive(i2cLock);
  }
  j += "],\"display\":"; j += oledOk ? "true}" : "false}";
  httpd_resp_set_type(req, "application/json");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  return httpd_resp_sendstr(req, j.c_str());
}

esp_err_t sizeHandler(httpd_req_t *req) {
  if (!keyOk(req)) return ESP_OK;
  char q[96], l[4];
  if (httpd_req_get_url_query_str(req, q, sizeof q) == ESP_OK && httpd_query_key_value(q, "l", l, sizeof l) == ESP_OK &&
      l[0] >= '1' && l[0] <= '3') sizeWanted = l[0] - '1';
  return httpd_resp_sendstr(req, "ok");
}

// MJPEG: every new frame is sent as one part of a never-ending multipart response
esp_err_t streamHandler(httpd_req_t *req) {
  if (!keyOk(req)) return ESP_OK;
  httpd_resp_set_type(req, "multipart/x-mixed-replace;boundary=halofrm");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  __atomic_add_fetch(&streamViewers, 1, __ATOMIC_SEQ_CST);
  uint32_t seq = 0, idleMs = 0;
  esp_err_t r = ESP_OK;
  while (r == ESP_OK) {
    Frame *f = frameNewerThan(seq);
    if (!f) {
      vTaskDelay(pdMS_TO_TICKS(5));
      if ((idleMs += 5) > 10000) break;         // no frames for 10 s (glasses asleep): the page reconnects later
      continue;
    }
    idleMs = 0; seq = f->seq;
    char head[96];
    int n = snprintf(head, sizeof head, "--halofrm\r\nContent-Type: image/jpeg\r\nContent-Length: %u\r\n\r\n", (unsigned)f->len);
    r = httpd_resp_send_chunk(req, head, n);
    if (r == ESP_OK) r = httpd_resp_send_chunk(req, (const char *)f->buf, f->len);
    if (r == ESP_OK) r = httpd_resp_send_chunk(req, "\r\n", 2);
    if (r == ESP_OK) { sentFrames++; sentBytes += f->len; }
    frameRelease(f);                            // the frame is freed once sent: nothing is kept
  }
  __atomic_sub_fetch(&streamViewers, 1, __ATOMIC_SEQ_CST);
  return ESP_OK;
}

// Firmware update over Wi-Fi: POST the .bin to /update?key=... (needs the key, like everything else).
// The board writes it to its spare firmware slot, checks it, then restarts into it; a bad upload
// leaves the old firmware running. Anyone with the key can update the firmware: keep it private.
esp_err_t updateHandler(httpd_req_t *req) {
  if (!keyOk(req)) return ESP_OK;
  static uint8_t buf[2048];
  size_t total = req->content_len, got = 0;
  if (!total || !Update.begin(total)) { httpd_resp_sendstr(req, "update: can't start (no room for a second firmware?)"); return ESP_OK; }
  Serial.printf("Firmware update over Wi-Fi: %u bytes", (unsigned)total); Serial.println();
  while (got < total) {
    int r = httpd_req_recv(req, (char *)buf, min(sizeof buf, total - got));
    if (r == HTTPD_SOCK_ERR_TIMEOUT) continue;
    if (r <= 0) { Update.abort(); httpd_resp_sendstr(req, "update: connection lost, old firmware kept"); return ESP_OK; }
    if (Update.write(buf, r) != (size_t)r) { Update.abort(); httpd_resp_sendstr(req, "update: write failed, old firmware kept"); return ESP_OK; }
    got += r;
  }
  if (!Update.end(true)) { httpd_resp_sendstr(req, "update: check failed, old firmware kept"); return ESP_OK; }
  httpd_resp_sendstr(req, "update: ok, restarting");
  Serial.println("Firmware update OK, restarting");
  delay(500);
  ESP.restart();
  return ESP_OK;
}

void addRoute(httpd_handle_t s, const char *uri, esp_err_t (*h)(httpd_req_t *), httpd_method_t method = HTTP_GET) {
  httpd_uri_t u = {};
  u.uri = uri; u.method = method; u.handler = h;
  httpd_register_uri_handler(s, &u);
}

void startServers() {
  // two servers: the video stream keeps its server busy, so the page and controls get their own
  httpd_config_t c = HTTPD_DEFAULT_CONFIG();
  c.server_port = 80; c.ctrl_port = 32768; c.max_uri_handlers = 7; c.recv_wait_timeout = 15; c.lru_purge_enable = true;
  if (httpd_start(&ctrlServer, &c) == ESP_OK) {
    addRoute(ctrlServer, "/", pageHandler);
    addRoute(ctrlServer, "/status", statusHandler);
    addRoute(ctrlServer, "/size", sizeHandler);
    addRoute(ctrlServer, "/pins", pinsHandler);
    addRoute(ctrlServer, "/screen", screenHandler);
    addRoute(ctrlServer, "/update", updateHandler, HTTP_POST);
  }
  httpd_config_t s = HTTPD_DEFAULT_CONFIG();
  s.server_port = 81; s.ctrl_port = 32769; s.max_uri_handlers = 2; s.lru_purge_enable = true;
  if (httpd_start(&streamServer, &s) == ESP_OK) addRoute(streamServer, "/stream", streamHandler);
  serversUp = ctrlServer && streamServer;
  if (!serversUp) Serial.println("Wi-Fi: couldn't start the video server");
}

void join() {
  WiFi.mode(WIFI_STA);
  WiFi.setHostname("halo");
  WiFi.begin(ssid.c_str(), pass.c_str());       // with Bluetooth on, Wi-Fi keeps its default power saving
  joinAt = millis(); toldFail = false;
  Serial.printf("Wi-Fi: joining \"%s\"...\n", ssid.c_str());
}

void printStatus() {
  if (!ssid.length()) { Serial.println("Wi-Fi: not set up. Run tools/halo_wifi.py on a computer."); return; }
  if (WiFi.status() == WL_CONNECTED) {
    Serial.printf("Wi-Fi: connected to \"%s\" (%d dBm)\n", ssid.c_str(), (int)WiFi.RSSI());
    Serial.println("Wi-Fi: watch live video at " + niceAddress());
    Serial.println("Wi-Fi: or, if that doesn't open, " + address());
  } else Serial.printf("Wi-Fi: not connected to \"%s\" yet\n", ssid.c_str());
}

void command(const String &line) {
  if (line == "WIFI?") { printStatus(); return; }
  if (line == "SCREEN SMALL") { screenWanted = 1; return; }
  if (line == "SCREEN BIG") { screenWanted = 0; return; }
  if (line.startsWith("SCREEN ORIENT ")) { int o = line.substring(14).toInt(); if (o >= 0 && o <= 3) orientWanted = o; return; }
  if (line == "DISPLAY?") {
    Serial.printf(oledOk ? "Display: found (SDA GPIO%d, SCL GPIO%d)\n" : "Display: not found yet (looking on SDA GPIO%d, SCL GPIO%d and other free pins)\n", I2C_SDA, I2C_SCL);
    return;
  }
  if (line == "WIFI OFF") {
    prefs.remove("ssid"); prefs.remove("pass"); ssid = pass = "";
    WiFi.disconnect(true); Serial.println("Wi-Fi: forgotten");
    return;
  }
  if (line == "WIFI NEWKEY") { makeKey(); Serial.println("Wi-Fi: new viewing key made"); printStatus(); return; }
  if (line.startsWith("WIFI ")) {
    String rest = line.substring(5);
    int tab = rest.indexOf('\t');
    if (tab <= 0) { Serial.println("Wi-Fi: use WIFI <name><TAB><password>"); return; }
    ssid = rest.substring(0, tab); pass = rest.substring(tab + 1);
    prefs.putString("ssid", ssid); prefs.putString("pass", pass);   // the password is never printed
    WiFi.disconnect(); wasUp = false;
    join();
  }
}

void begin() {
  prefs.begin("halo", false);
  ssid = prefs.getString("ssid", ""); pass = prefs.getString("pass", "");
  String k = prefs.getString("key", "");
  if (k.length() == 16) strcpy(key, k.c_str()); else makeKey();
  if (ssid.length()) join(); else printStatus();
}

void loop() {
  static String line;
  while (Serial.available()) {                  // setup commands from tools/halo_wifi.py
    char c = Serial.read();
    if (c == '\r') continue;
    if (c == '\n') { line.trim(); if (line.length()) command(line); line = ""; }
    else if (line.length() < 200) line += c;
  }

  bool up = WiFi.status() == WL_CONNECTED;
  if (up && !wasUp) {
    wasUp = true;
    if (!serversUp) startServers();
    MDNS.begin("halo");                         // halo.local
    MDNS.addService("http", "tcp", 80);
    printStatus();
  } else if (!up && wasUp) {
    wasUp = false;
    Serial.println("Wi-Fi: lost the connection, retrying...");
  } else if (!up && ssid.length() && !toldFail && millis() - joinAt > 20000) {
    toldFail = true;
    Serial.printf("Wi-Fi: can't join \"%s\". Check the password, and that it's a 2.4 GHz network "
                  "(iPhone hotspot: turn on Maximize Compatibility). Still trying.\n", ssid.c_str());
  }

  uint32_t now = millis();
  if (now - statAt >= 1000) {                   // numbers for the page
    uint32_t df = sentFrames - statFrames, db = sentBytes - statBytes;
    fps = df * 1000.0f / (now - statAt); kbPerFrame = df ? db / 1024.0f / df : kbPerFrame;
    statAt = now; statFrames = sentFrames; statBytes = sentBytes;
  }
}

}  // namespace hwifi
