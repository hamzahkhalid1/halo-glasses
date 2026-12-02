/*
  HALO Stage 1 firmware: Seeed XIAO ESP32S3 Sense, ESP32-CAM (AI Thinker type) or ESP32-S3 camera board (GC2145)
  The code detects the board by itself: just pick the right board in Tools > Board.

  What it does
  - Camera: takes a small JPEG (320x240) whenever the phone asks, and sends it over Bluetooth.
    Frames are never stored: each one is sent and then freed. There is no recording feature.
  - Display: shows text the phone sends (detections, Claude's answers) on an SSD1306 OLED.
  - Touch: a TTP223 pad sends "tap" / "hold" events to the phone.
  - Auto sleep (same motion sensor): after 45 s lying completely still (taken off), the display and
    camera switch off and the processor slows down. Picking the glasses up wakes them.
  - Fall detection (halo_motion.h): with an optional MPU-6050 on the display's wires, a fall shows
    "FALL?" and the phone counts down to calling your emergency contact. Tap the pad if you're OK.
  - iPhone notifications (halo_ancs.h): messages, calls and other alerts show on the display
    for 6 seconds. The first time, the iPhone asks to pair and to share notifications: tap Pair and Allow.

  Arduino IDE setup (see BUILD_STAGE1.md for the full steps)
  - Board package: "esp32" by Espressif (4.x). Library: "U8g2" by olikraus
  - XIAO:      Board "XIAO_ESP32S3", Tools > PSRAM: "OPI PSRAM"   (the camera needs it)
  - ESP32-CAM: Board "AI Thinker ESP32-CAM"                       (PSRAM is on already)
  - ESP32-S3 camera board (N16R8, GC2145 camera, CH340 USB): Board "ESP32S3 Dev Module",
    PSRAM "OPI PSRAM", Flash Size "16MB", Partition Scheme "16M Flash (3MB APP/9.9MB FATFS)"

  Wiring, XIAO ESP32S3 Sense
  - OLED  SDA -> D4 (GPIO5), SCL -> D5 (GPIO6), VCC -> 3V3, GND -> GND
  - TTP223 OUT -> D1 (GPIO2), VCC -> 3V3, GND -> GND
  Wiring, ESP32-CAM (no SD card in the slot: the display uses its pins)
  - OLED  SDA -> IO14, SCL -> IO15, VCC -> 3V3, GND -> GND
  - TTP223 OUT -> IO13, VCC -> 3V3, GND -> GND
  Wiring, ESP32-S3 camera board
  - OLED  SDA -> GPIO1, SCL -> GPIO2, VCC -> 3V3, GND -> GND   (MPU-6050 on the same two wires)
  - TTP223 OUT -> GPIO4, VCC -> 3V3, GND -> GND
*/

#include <Arduino.h>
#include <Wire.h>
#include <U8g2lib.h>
#include "esp_camera.h"
#include "img_converters.h"   // frame2jpg: JPEG on the board for sensors without it (GC2145)
#include <BLE.h>          // the Bluetooth library built into esp32 core 4.x
#include "halo_ancs.h"     // iPhone notifications on the display
#include "halo_motion.h"   // fall detection (optional MPU-6050)

// ---------- pick your screen: comment one line out ----------
// #define SCREEN_049   // 0.49" 64x32
#define SCREEN_096   // 0.96" 128x64

#ifdef SCREEN_049
U8G2_SSD1306_64X32_1F_F_HW_I2C oled(U8G2_R0, U8X8_PIN_NONE);
const uint8_t *FONT = u8g2_font_5x7_tf;  const int CHAR_W = 5, LINE_H = 8, COLS = 12, ROWS = 4;
#else
U8G2_SSD1306_128X64_NONAME_F_HW_I2C oled(U8G2_R0, U8X8_PIN_NONE);
const uint8_t *FONT = u8g2_font_6x10_tf; const int CHAR_W = 6, LINE_H = 10, COLS = 21, ROWS = 6;
#endif

// ---------- board pins (picked automatically from Tools > Board) ----------
#if defined(ARDUINO_XIAO_ESP32S3)               // Seeed XIAO ESP32S3 Sense
#define BOARD_XIAO
#define BOARD_NAME "XIAO"
const int TOUCH_PIN = 2;                        // D1
const int I2C_SDA = 5, I2C_SCL = 6;             // D4, D5
#elif defined(CONFIG_IDF_TARGET_ESP32S3)        // ESP32-S3 camera board (Board "ESP32S3 Dev Module")
#define BOARD_S3CAM
#define BOARD_NAME "ESP32-S3 camera board"
// The camera uses GPIO 5, 14, 15, 17, 18, 21, 38-42, 45, 47, 48. GPIO 10-13 are held high on the board
// (likely the microSD slot), so they are left alone too.
const int TOUCH_PIN = 4;
const int I2C_SDA = 1, I2C_SCL = 2;
#elif defined(CONFIG_IDF_TARGET_ESP32)          // ESP32-CAM (AI Thinker type)
#define BOARD_ESP32CAM
#define BOARD_NAME "ESP32-CAM"
const int TOUCH_PIN = 13;                       // IO13
const int I2C_SDA = 14, I2C_SCL = 15;           // IO14, IO15 (SD card pins: leave the slot empty)
const int FLASH_LED = 4;                        // the bright white LED: kept off
#else
#error "HALO supports the XIAO ESP32S3 Sense, the ESP32-S3 camera board and the ESP32-CAM. Check Tools > Board."
#endif

// ---------- Bluetooth: must match link.html ----------
static const BLEUUID SVC_UUID  ("7a1f0001-3c2b-4d8e-9a10-48414c4f0000");
static const BLEUUID FRAME_UUID("7a1f0002-3c2b-4d8e-9a10-48414c4f0000");   // notify: JPEG frames
static const BLEUUID CTRL_UUID ("7a1f0003-3c2b-4d8e-9a10-48414c4f0000");   // write: 'F' = send one frame, 'H' = one sharp frame
static const BLEUUID TEXT_UUID ("7a1f0004-3c2b-4d8e-9a10-48414c4f0000");   // write: text to show
static const BLEUUID EVENT_UUID("7a1f0005-3c2b-4d8e-9a10-48414c4f0000");   // notify: 'T' tap, 'H' hold, 'N' + iPhone notification, 'X' fall, 'x' fall cancelled, 'S' asleep, 'R' awake

BLECharacteristic frameChar, eventChar, ctrlChar, textChar;
volatile bool connected = false, frameWanted = false, sharpWanted = false, textChanged = false;
volatile uint16_t mtu = 23;
String shownText = "HALO\nwaiting for\nphone...";
bool notifOn = true;                            // show iPhone notifications (the app can turn this off)
volatile uint16_t connHandle = 0xFFFF;
volatile uint32_t ancsAt = 0;                   // when to start listening for iPhone notifications
uint32_t holdUntil = 0; bool restoreText = false;   // keep a notification on screen for a few seconds
bool fallOn = true, fallShowing = false;        // fall detection (the app can turn it off)
bool autoSleep = true, asleep = false;          // auto sleep when the glasses are taken off
volatile bool sleepNotice = false;              // tell the phone we're asleep
const uint32_t SLEEP_AFTER_MS = 45000;          // completely still this long = not being worn
uint32_t fallUntil = 0;
SemaphoreHandle_t i2cLock = nullptr;            // display and motion sensor share the I2C wires

// ---------- camera ----------
// Sensors with built-in JPEG (OV2640, OV5640...) send JPEG directly. Sensors without it (GC2145) send raw
// RGB565 and the board compresses each frame itself (softJpeg).
bool softJpeg = false;
const int SOFT_JPEG_QUALITY = 60, SOFT_JPEG_QUALITY_SHARP = 75;   // 0..100, higher = better and bigger

bool startCamera(framesize_t size = FRAMESIZE_QVGA) {
  camera_config_t c = {};
  c.ledc_channel = LEDC_CHANNEL_0;  c.ledc_timer = LEDC_TIMER_0;
  c.xclk_freq_hz = 20000000;
#if defined(BOARD_ESP32CAM)         // AI Thinker ESP32-CAM pin map
  c.pin_d0 = 5;  c.pin_d1 = 18; c.pin_d2 = 19; c.pin_d3 = 21;
  c.pin_d4 = 36; c.pin_d5 = 39; c.pin_d6 = 34; c.pin_d7 = 35;
  c.pin_xclk = 0; c.pin_pclk = 22; c.pin_vsync = 25; c.pin_href = 23;
  c.pin_sccb_sda = 26; c.pin_sccb_scl = 27; c.pin_pwdn = 32; c.pin_reset = -1;
#elif defined(BOARD_S3CAM)          // ESP32-S3 camera board (GC2145). Found by probing: d7..d0 = 39 41 42 5 40 14 47 45
  c.pin_d0 = 45; c.pin_d1 = 47; c.pin_d2 = 14; c.pin_d3 = 40;
  c.pin_d4 = 5;  c.pin_d5 = 42; c.pin_d6 = 41; c.pin_d7 = 39;
  c.pin_xclk = 15; c.pin_pclk = 48; c.pin_vsync = 21; c.pin_href = 38;
  c.pin_sccb_sda = 17; c.pin_sccb_scl = 18; c.pin_pwdn = -1; c.pin_reset = -1;
  c.xclk_freq_hz = 10000000;          // at 20 MHz this board drops the first 24 lines of every frame
#else                               // XIAO ESP32S3 Sense pin map
  c.pin_d0 = 15; c.pin_d1 = 17; c.pin_d2 = 18; c.pin_d3 = 16;
  c.pin_d4 = 14; c.pin_d5 = 12; c.pin_d6 = 11; c.pin_d7 = 48;
  c.pin_xclk = 10; c.pin_pclk = 13; c.pin_vsync = 38; c.pin_href = 47;
  c.pin_sccb_sda = 40; c.pin_sccb_scl = 39; c.pin_pwdn = -1; c.pin_reset = -1;
#endif
  c.pixel_format = softJpeg ? PIXFORMAT_RGB565 : PIXFORMAT_JPEG;
  // JPEG: buffer sized for the 800x600 "sharp" frame, switched on the fly. Raw frames can't change size
  // after start-up, so softJpeg starts at the size it needs (see sendFrame).
  c.frame_size = softJpeg ? size : FRAMESIZE_SVGA;
  c.jpeg_quality = 14;                // higher number = smaller file
  c.fb_count = 1;
  c.fb_location = CAMERA_FB_IN_PSRAM;
  c.grab_mode = CAMERA_GRAB_LATEST;
  esp_err_t err = esp_camera_init(&c);
  if (err == ESP_ERR_NOT_SUPPORTED && !softJpeg) {   // no built-in JPEG: capture raw and compress here
    softJpeg = true;
    c.pixel_format = PIXFORMAT_RGB565;
    c.frame_size = size;
    err = esp_camera_init(&c);
  }
  if (err != ESP_OK) return false;
  sensor_t *s = esp_camera_sensor_get();
  static bool told = false;
  if (!told) { told = true; Serial.printf("Camera PID 0x%04X, %s\n", s->id.PID, softJpeg ? "JPEG made on the board" : "JPEG from the sensor"); }
  if (!softJpeg) s->set_framesize(s, FRAMESIZE_QVGA); // live frames: 320x240, small enough for Bluetooth
  return true;
}

// ---------- display ----------
void drawText(const String &s) {
  if (i2cLock) xSemaphoreTake(i2cLock, portMAX_DELAY);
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
  if (i2cLock) xSemaphoreGive(i2cLock);
}

void displayPower(bool on) {
  if (i2cLock) xSemaphoreTake(i2cLock, portMAX_DELAY);
  oled.setPowerSave(on ? 0 : 1);
  if (i2cLock) xSemaphoreGive(i2cLock);
}

// ---------- Bluetooth helpers ----------
// retry a notification if the Bluetooth send queue is full. Big frames fill the queue after about
// 11 chunks. Note: in esp32 core 4.0.0, notify(data, len) always reports OK and silently drops the
// chunk when the queue is full; notify(connHandle, data, len) reports the real result, so use that.
bool sendNotify(BLECharacteristic &ch, const uint8_t *data, size_t len) {
  for (uint32_t t0 = millis(); connected && millis() - t0 < 2000; delay(4)) if (ch.notify(connHandle, data, len)) return true;
  if (connected) Serial.println("Bluetooth send queue stuck: frame dropped");
  return false;
}
void notifyByte(BLECharacteristic &ch, uint8_t b) { sendNotify(ch, &b, 1); }
// ---------- send one camera frame ----------
// sharp = one 800x600 frame (for reading text). Takes about a second over Bluetooth.
// Switch between live 320x240 and the sharp 800x600 size. Sensors with JPEG switch on the fly;
// raw (softJpeg) frames need the camera restarted at the new size (about half a second).
void setFrameSize(bool sharpSize) {
  if (softJpeg) {
    esp_camera_deinit();
    if (!startCamera(sharpSize ? FRAMESIZE_SVGA : FRAMESIZE_QVGA)) { Serial.println("Camera restart failed"); return; }
    for (int i = 0; i < 4; i++) {                   // let exposure settle after the restart
      camera_fb_t *f = esp_camera_fb_get(); if (f) esp_camera_fb_return(f);
    }
  } else {
    sensor_t *s = esp_camera_sensor_get();
    s->set_framesize(s, sharpSize ? FRAMESIZE_SVGA : FRAMESIZE_QVGA);
    if (sharpSize) { camera_fb_t *old = esp_camera_fb_get(); if (old) esp_camera_fb_return(old); }   // drop the frame taken at the old size
  }
}

void sendFrame(bool sharp) {
  if (sharp) setFrameSize(true);
  camera_fb_t *fb = esp_camera_fb_get();
  if (!fb) { if (sharp) setFrameSize(false); return; }
  uint8_t *jpg = fb->buf; size_t len = fb->len;
  uint8_t *made = nullptr;                          // JPEG compressed here (sensors without JPEG)
  if (softJpeg) {
    bool ok = frame2jpg(fb, sharp ? SOFT_JPEG_QUALITY_SHARP : SOFT_JPEG_QUALITY, &made, &len);
    esp_camera_fb_return(fb); fb = nullptr;          // raw frame freed as soon as it's compressed
    if (sharp) { setFrameSize(false); sharp = false; }   // back to live size before the slow Bluetooth send
    if (!ok) { free(made); return; }
    jpg = made;
  }
  uint8_t head[5] = { 'S', (uint8_t)len, (uint8_t)(len >> 8), (uint8_t)(len >> 16), (uint8_t)(len >> 24) };
  sendNotify(frameChar, head, 5);
  size_t chunk = mtu > 23 ? min<size_t>(mtu - 3, 509) : 180;
  for (size_t off = 0; off < len && connected; off += chunk) {
    size_t n = min(chunk, (size_t)(len - off));
    if (!sendNotify(frameChar, jpg + off, n)) break;
  }
  if (fb) esp_camera_fb_return(fb);     // frame is freed right away, nothing is kept
  free(made);
  if (sharp) setFrameSize(false);
}

// ---------- iPhone notifications ----------
// The display font is plain ASCII: keep plain characters, turn curly quotes into straight ones, drop emoji.
String plain(const char *s) {
  String o;
  for (const uint8_t *p = (const uint8_t *)s; *p; ) {
    if (*p < 0x80) { o += (char)*p++; continue; }
    if (p[0] == 0xE2 && p[1] == 0x80 && p[2]) {
      uint8_t c = p[2];
      if (c == 0x98 || c == 0x99) o += '\'';
      else if (c == 0x9C || c == 0x9D) o += '"';
      else if (c == 0xA6) o += "...";
      else if (c == 0x93 || c == 0x94) o += '-';
      p += 3; continue;
    }
    p++; while ((*p & 0xC0) == 0x80) p++;          // skip any other multi-byte character
  }
  return o;
}

void showNotification() {
  String app = plain(ancs::app), title = plain(ancs::title), msg = plain(ancs::message);
  String head = ancs::category == 1 ? "CALL: " + title : app + ": " + title;
  drawText(head + "\n" + msg);
  holdUntil = millis() + 6000; restoreText = true;  // app text waits until this has been read
  if (connected) {                                  // tell the phone too, so its display mirror matches
    String p = "N" + app + "\x1f" + title + "\x1f" + msg;
    size_t n = min((size_t)p.length(), (size_t)(mtu > 23 ? mtu - 3 : 20));
    sendNotify(eventChar, (const uint8_t *)p.c_str(), n);
  }
}

// ---------- auto sleep ----------
void goToSleep() {
  asleep = true; frameWanted = false;
  drawText("zz\nsleeping");
  delay(500);
  displayPower(false);
  esp_camera_deinit();                    // the camera uses the most power
  setCpuFrequencyMhz(80);                 // Bluetooth keeps running at 80 MHz
  if (connected) notifyByte(eventChar, 'S');
}

void wakeUp() {
  asleep = false;
  setCpuFrequencyMhz(240);
  if (!startCamera()) Serial.println("Camera restart failed");
  displayPower(true);
  drawText(connected ? "HALO\nawake" : "HALO\nwaiting for\nphone...");
  if (connected) notifyByte(eventChar, 'R');
}

void setup() {
  Serial.begin(115200);
#ifdef BOARD_ESP32CAM
  pinMode(FLASH_LED, OUTPUT); digitalWrite(FLASH_LED, LOW);   // no flash, ever
#endif
  pinMode(TOUCH_PIN, INPUT);
  i2cLock = xSemaphoreCreateMutex();
  Wire.begin(I2C_SDA, I2C_SCL);           // the display (and motion sensor) wires, before anything else starts the bus
  oled.begin();
  drawText("HALO\nstarting...");
  Serial.println(motion::begin(i2cLock) ? "Fall detection on" : "No motion sensor: fall detection off");

#ifdef BOARD_ESP32CAM
  if (!startCamera()) { drawText("Camera error\nCheck the ribbon\nand 5V power"); Serial.println("Camera init failed"); }
#else
  if (!startCamera()) { drawText("Camera error\nCheck PSRAM:\nOPI PSRAM"); Serial.println("Camera init failed"); }
#endif

  BLE.begin("HALO");
  BLE.setMTU(517);
  // pairing (once, "Just Works") is needed for iPhone notifications
  BLESecurity sec = BLE.getSecurity();
  sec.setIOCapability(BLEIOCapability::NoInputNoOutput);
  sec.setAuthenticationMode(true, false, true);
  ancs::setup();
  BLEServer server = BLE.createServer();
  server.onConnect([](BLEServer &s, const BLEConnInfo &c) {
    connected = true; mtu = c.getMTU(); shownText = "HALO\nconnected"; textChanged = true;
    connHandle = c.getHandle(); ancsAt = millis() + 2500;   // let the app finish connecting first
  });
  server.onDisconnect([](BLEServer &s, const BLEConnInfo &c, uint8_t reason) {
    connected = false; frameWanted = false; mtu = 23; ancsAt = 0;
    shownText = "HALO\nwaiting for\nphone..."; textChanged = true;
    s.startAdvertising();
  });
  server.onMtuChanged([](BLEServer &s, const BLEConnInfo &c, uint16_t m) { mtu = m; });
  BLEService svc = server.createService(SVC_UUID);
  frameChar = svc.createCharacteristic(FRAME_UUID, BLEProperty::Read | BLEProperty::Notify, BLEPermission::ReadOpen);
  eventChar = svc.createCharacteristic(EVENT_UUID, BLEProperty::Read | BLEProperty::Notify, BLEPermission::ReadOpen);
  ctrlChar  = svc.createCharacteristic(CTRL_UUID,  BLEProperty::Write,  BLEPermission::WriteOpen);
  textChar  = svc.createCharacteristic(TEXT_UUID,  BLEProperty::Write,  BLEPermission::WriteOpen);
  ctrlChar.onWrite([](BLECharacteristic &c, const BLEConnInfo &) {
    size_t n = 0; const uint8_t *d = c.getValue(&n);
    if (n && d[0] == 'F') { if (asleep) sleepNotice = true; else frameWanted = true; }
    if (n && d[0] == 'H') { if (asleep) sleepNotice = true; else { sharpWanted = true; frameWanted = true; } }   // 'H': one sharp 800x600 frame
    if (n && d[0] == 'N') notifOn = true;                                             // iPhone notifications on
    if (n && d[0] == 'n') notifOn = false;                                            // ... and off
    if (n && d[0] == 'L') fallOn = true;                                              // fall detection on
    if (n && d[0] == 'l') fallOn = false;                                             // ... and off
    if (n && d[0] == 'A') autoSleep = true;                                           // auto sleep on
    if (n && d[0] == 'a') autoSleep = false;                                          // ... and off
  });
  textChar.onWrite([](BLECharacteristic &c, const BLEConnInfo &) { shownText = c.getStringValue(); textChanged = true; });
  server.start();
  BLEAdvertising adv = BLE.getAdvertising();
  adv.addServiceUUID(SVC_UUID);
  adv.start();
  drawText(shownText);
  Serial.println("HALO ready on " BOARD_NAME ", advertising as \"HALO\"");
}

void loop() {
  if (ancsAt && connected && millis() > ancsAt) { ancsAt = 0; ancs::begin(connHandle); }
  if (motion::present) {                  // auto sleep: still for 45 s = taken off; movement = picked up
    uint32_t still = motion::stillFor();
    if (!asleep && autoSleep && !fallShowing && still > SLEEP_AFTER_MS) goToSleep();
    else if (asleep && (still < 300 || !autoSleep)) wakeUp();
  }
  if (sleepNotice && connected) { sleepNotice = false; notifyByte(eventChar, asleep ? 'S' : 'R'); }
  if (asleep) { textChanged = false; ancs::pending = false; motion::fall = false; delay(50); return; }
  if (motion::fall) {
    motion::fall = false;
    if (fallOn) {
      drawText("FALL?\nTap the pad\nif you're OK");
      fallShowing = true; fallUntil = millis() + 30000; holdUntil = fallUntil; restoreText = true;
      if (connected) notifyByte(eventChar, 'X');                             // the phone starts its countdown
    }
  }
  if (fallShowing) {
    if (digitalRead(TOUCH_PIN) == HIGH) {                                    // "I'm OK"
      fallShowing = false;
      if (connected) notifyByte(eventChar, 'x');
      drawText("OK, glad\nyou're fine"); holdUntil = millis() + 2000; restoreText = true;
      while (digitalRead(TOUCH_PIN) == HIGH) delay(5);
    } else if (millis() > fallUntil) fallShowing = false;
  }
  if (ancs::pending) { ancs::pending = false; if (notifOn) showNotification(); }
  if (restoreText && millis() >= holdUntil) { restoreText = false; textChanged = true; }
  if (textChanged && millis() >= holdUntil) { textChanged = false; drawText(shownText); }
  if (connected && frameWanted) { bool sharp = sharpWanted; frameWanted = false; sharpWanted = false; sendFrame(sharp); }

  // touch: short tap = 'T', hold for 0.8 s = 'H'
  static bool down = false; static uint32_t t0 = 0; static bool held = false;
  bool now = digitalRead(TOUCH_PIN) == HIGH;
  if (now && !down) { down = true; t0 = millis(); held = false; }
  if (now && down && !held && millis() - t0 > 800) {
    held = true;
    if (connected) notifyByte(eventChar, 'H');
  }
  if (!now && down) {
    down = false;
    if (!held && millis() - t0 > 40 && connected) notifyByte(eventChar, 'T');
  }
  delay(5);
}
