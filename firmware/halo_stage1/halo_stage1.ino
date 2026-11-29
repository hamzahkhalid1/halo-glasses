/*
  HALO Stage 1 firmware: Seeed XIAO ESP32S3 Sense

  What it does
  - Camera: takes a small JPEG (320x240) whenever the phone asks, and sends it over Bluetooth.
    Frames are never stored: each one is sent and then freed. There is no recording feature.
  - Display: shows text the phone sends (detections, Claude's answers) on an SSD1306 OLED.
  - Touch: a TTP223 pad sends "tap" / "hold" events to the phone.

  Arduino IDE setup (see BUILD_STAGE1.md for the full steps)
  - Board package: "esp32" by Espressif (3.x). Board: "XIAO_ESP32S3".
  - Tools > PSRAM: "OPI PSRAM"   (the camera needs it)
  - Library: "U8g2" by olikraus

  Wiring
  - OLED  SDA -> D4 (GPIO5), SCL -> D5 (GPIO6), VCC -> 3V3, GND -> GND
  - TTP223 OUT -> D1 (GPIO2), VCC -> 3V3, GND -> GND
*/

#include <Arduino.h>
#include <Wire.h>
#include <U8g2lib.h>
#include "esp_camera.h"
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>

// ---------- pick your screen: comment one line out ----------
#define SCREEN_049   // 0.49" 64x32
// #define SCREEN_096   // 0.96" 128x64

#ifdef SCREEN_049
U8G2_SSD1306_64X32_1F_F_HW_I2C oled(U8G2_R0, U8X8_PIN_NONE);
const uint8_t *FONT = u8g2_font_5x7_tf;  const int CHAR_W = 5, LINE_H = 8, COLS = 12, ROWS = 4;
#else
U8G2_SSD1306_128X64_NONAME_F_HW_I2C oled(U8G2_R0, U8X8_PIN_NONE);
const uint8_t *FONT = u8g2_font_6x10_tf; const int CHAR_W = 6, LINE_H = 10, COLS = 21, ROWS = 6;
#endif

const int TOUCH_PIN = 2;   // D1

// ---------- Bluetooth: must match link.html ----------
#define SVC_UUID   "7a1f0001-3c2b-4d8e-9a10-48414c4f0000"
#define FRAME_UUID "7a1f0002-3c2b-4d8e-9a10-48414c4f0000"   // notify: JPEG frames
#define CTRL_UUID  "7a1f0003-3c2b-4d8e-9a10-48414c4f0000"   // write: 'F' = send one frame
#define TEXT_UUID  "7a1f0004-3c2b-4d8e-9a10-48414c4f0000"   // write: text to show
#define EVENT_UUID "7a1f0005-3c2b-4d8e-9a10-48414c4f0000"   // notify: 'T' tap, 'H' hold

BLECharacteristic *frameChar, *eventChar;
volatile bool connected = false, frameWanted = false, textChanged = false;
volatile uint16_t mtu = 23;
String shownText = "HALO\nwaiting for\nphone...";

// ---------- camera (XIAO ESP32S3 Sense pin map) ----------
bool startCamera() {
  camera_config_t c = {};
  c.ledc_channel = LEDC_CHANNEL_0;  c.ledc_timer = LEDC_TIMER_0;
  c.pin_d0 = 15; c.pin_d1 = 17; c.pin_d2 = 18; c.pin_d3 = 16;
  c.pin_d4 = 14; c.pin_d5 = 12; c.pin_d6 = 11; c.pin_d7 = 48;
  c.pin_xclk = 10; c.pin_pclk = 13; c.pin_vsync = 38; c.pin_href = 47;
  c.pin_sccb_sda = 40; c.pin_sccb_scl = 39; c.pin_pwdn = -1; c.pin_reset = -1;
  c.xclk_freq_hz = 20000000;
  c.pixel_format = PIXFORMAT_JPEG;
  c.frame_size = FRAMESIZE_QVGA;      // 320x240: enough for object detection, small enough for Bluetooth
  c.jpeg_quality = 14;                // higher number = smaller file
  c.fb_count = 1;
  c.fb_location = CAMERA_FB_IN_PSRAM;
  c.grab_mode = CAMERA_GRAB_LATEST;
  return esp_camera_init(&c) == ESP_OK;
}

// ---------- display ----------
void drawText(const String &s) {
  oled.clearBuffer();
  oled.setFont(FONT);
  int row = 0, col = 0;
  String word;
  auto putWord = [&](const String &w) {
    if (col > 0 && col + (int)w.length() > COLS) { row++; col = 0; }
    if (row >= ROWS) return;
    oled.drawStr(col * CHAR_W, (row + 1) * LINE_H - 1, w.c_str());
    col += w.length();
  };
  for (size_t i = 0; i <= s.length() && row < ROWS; i++) {
    char ch = i < s.length() ? s[i] : '\n';
    if (ch == ' ' || ch == '\n') {
      if (word.length()) { putWord(word); word = ""; }
      if (ch == ' ' && col > 0 && col < COLS) col++;
      if (ch == '\n') { row++; col = 0; }
    } else {
      word += ch;
      if ((int)word.length() >= COLS) { putWord(word); word = ""; }
    }
  }
  oled.sendBuffer();
}

// ---------- Bluetooth callbacks ----------
class ServerCB : public BLEServerCallbacks {
  void onConnect(BLEServer *s) override { connected = true; shownText = "HALO\nconnected"; textChanged = true; }
  void onDisconnect(BLEServer *s) override {
    connected = false; frameWanted = false; mtu = 23;
    shownText = "HALO\nwaiting for\nphone..."; textChanged = true;
    BLEDevice::startAdvertising();
  }
  void onMtuChanged(BLEServer *s, esp_ble_gatts_cb_param_t *p) override { mtu = p->mtu.mtu; }
};
class CtrlCB : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *c) override {
    String v = c->getValue();
    if (v.length() && v[0] == 'F') frameWanted = true;
  }
};
class TextCB : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *c) override { shownText = c->getValue(); textChanged = true; }
};

// ---------- send one camera frame ----------
void sendFrame() {
  camera_fb_t *fb = esp_camera_fb_get();
  if (!fb) return;
  uint32_t len = fb->len;
  uint8_t head[5] = { 'S', (uint8_t)len, (uint8_t)(len >> 8), (uint8_t)(len >> 16), (uint8_t)(len >> 24) };
  frameChar->setValue(head, 5); frameChar->notify();
  size_t chunk = mtu > 23 ? min<size_t>(mtu - 3, 509) : 180;
  for (size_t off = 0; off < len && connected; off += chunk) {
    size_t n = min(chunk, (size_t)(len - off));
    frameChar->setValue(fb->buf + off, n);
    frameChar->notify();
    delay(4);                           // give the Bluetooth stack time to send
  }
  esp_camera_fb_return(fb);             // frame is freed right away, nothing is kept
}

void setup() {
  Serial.begin(115200);
  pinMode(TOUCH_PIN, INPUT);
  oled.begin();
  drawText("HALO\nstarting...");

  if (!startCamera()) { drawText("Camera error\nCheck PSRAM:\nOPI PSRAM"); Serial.println("Camera init failed"); }

  BLEDevice::init("HALO");
  BLEDevice::setMTU(517);
  BLEServer *server = BLEDevice::createServer();
  server->setCallbacks(new ServerCB());
  BLEService *svc = server->createService(SVC_UUID);
  frameChar = svc->createCharacteristic(FRAME_UUID, BLECharacteristic::PROPERTY_NOTIFY);
  frameChar->addDescriptor(new BLE2902());
  eventChar = svc->createCharacteristic(EVENT_UUID, BLECharacteristic::PROPERTY_NOTIFY);
  eventChar->addDescriptor(new BLE2902());
  svc->createCharacteristic(CTRL_UUID, BLECharacteristic::PROPERTY_WRITE)->setCallbacks(new CtrlCB());
  svc->createCharacteristic(TEXT_UUID, BLECharacteristic::PROPERTY_WRITE)->setCallbacks(new TextCB());
  svc->start();
  BLEAdvertising *adv = BLEDevice::getAdvertising();
  adv->addServiceUUID(SVC_UUID);
  adv->setScanResponse(true);
  BLEDevice::startAdvertising();

  drawText(shownText);
  Serial.println("HALO ready, advertising as \"HALO\"");
}

void loop() {
  if (textChanged) { textChanged = false; drawText(shownText); }
  if (connected && frameWanted) { frameWanted = false; sendFrame(); }

  // touch: short tap = 'T', hold for 0.8 s = 'H'
  static bool down = false; static uint32_t t0 = 0; static bool held = false;
  bool now = digitalRead(TOUCH_PIN) == HIGH;
  if (now && !down) { down = true; t0 = millis(); held = false; }
  if (now && down && !held && millis() - t0 > 800) {
    held = true;
    if (connected) { uint8_t e = 'H'; eventChar->setValue(&e, 1); eventChar->notify(); }
  }
  if (!now && down) {
    down = false;
    if (!held && millis() - t0 > 40 && connected) { uint8_t e = 'T'; eventChar->setValue(&e, 1); eventChar->notify(); }
  }
  delay(5);
}
