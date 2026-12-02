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
  - OLED  SDA -> pin printed IO1 (GPIO1), SCL -> pin printed IO2 (really GPIO20), VCC -> 3V3, GND -> GND
    (MPU-6050 on the same two wires)
  - TTP223 OUT -> GPIO4, VCC -> 3V3, GND -> GND
*/

#include <Arduino.h>
#include <Wire.h>
#include <Preferences.h>
#include <U8g2lib.h>
#include "esp_camera.h"
#include "img_converters.h"   // frame2jpg: JPEG on the board for sensors without it (GC2145)
#include <BLE.h>          // the Bluetooth library built into esp32 core 4.x
#include "halo_ancs.h"     // iPhone notifications on the display
#include "halo_motion.h"   // fall detection (optional MPU-6050)

// one compressed camera frame (see the frame pipeline); defined up here so Arduino's generated prototypes can use it
struct Frame { uint8_t *buf; size_t len; uint32_t seq; int refs; };
volatile bool oledOk = false;                   // the display was found and set up
// a detected object to outline on the display (position and size as 0..255 of the camera frame)
struct Box { uint8_t x, y, w, h; char label[13]; };

// ---------- screen size ----------
// Both sizes are built in. Switch any time without an upload: the phone page's "Small display" switch,
// http://halo.local/screen?l=small (or big)&key=..., or the serial command SCREEN SMALL / SCREEN BIG.
// The choice is remembered. A display can't report its own size, so it has to be told.
U8G2_SSD1306_128X64_NONAME_F_HW_I2C oledBig(U8G2_R0, U8X8_PIN_NONE);   // 0.96" 128x64
U8G2_SSD1306_64X32_1F_F_HW_I2C oledSmall(U8G2_R0, U8X8_PIN_NONE);      // 0.49" 64x32
U8G2 *oledp = &oledBig;
#define oled (*oledp)
bool smallScreen = false;
const uint8_t *FONT = u8g2_font_6x10_tf; int CHAR_W = 6, LINE_H = 10, COLS = 21, ROWS = 6;
void useScreen(bool small) {
  smallScreen = small;
  oledp = small ? (U8G2 *)&oledSmall : (U8G2 *)&oledBig;
  if (small) { FONT = u8g2_font_5x7_tf; CHAR_W = 5; LINE_H = 8; COLS = 12; ROWS = 4; }
  else       { FONT = u8g2_font_6x10_tf; CHAR_W = 6; LINE_H = 10; COLS = 21; ROWS = 6; }
}
volatile int screenWanted = -1;                 // 0 big, 1 small: set by the phone / Wi-Fi / serial, applied in loop()

// Orientation, for the optics: a beam-splitter reflects the display, so the image usually has to be
// mirrored. 0 normal, 1 mirrored (left-right), 2 upside down, 3 mirrored + upside down.
// Set from the phone page, http://halo.local/screen?o=1&key=..., or the serial command SCREEN ORIENT 1.
int screenOrient = 0;
volatile int orientWanted = -1;
const u8g2_cb_t *orientCb(int o) {
  switch (o) { case 1: return U8G2_MIRROR; case 2: return U8G2_R2; case 3: return U8G2_MIRROR_VERTICAL; default: return U8G2_R0; }
}
void applyOrient() { oledBig.setDisplayRotation(orientCb(screenOrient)); oledSmall.setDisplayRotation(orientCb(screenOrient)); }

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
// The pin printed "IO2" on this board is really GPIO20 (found by the pin search), so SCL is 20.
int I2C_SDA = 1, I2C_SCL = 20;                  // if the display isn't found here, setup() looks on other free pins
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
// Sensors with built-in JPEG (OV2640, OV5640...) send JPEG directly and change size on the fly.
// Sensors without it (GC2145) send raw RGB565 and the board compresses each frame itself (softJpeg).
// The GC2145 driver crops every size below 800x600 to the middle of the view (320x240 showed only 40%
// of it, magnified), so softJpeg always captures the full 800x600 view and shrinks it here instead.
bool softJpeg = false;
const int SOFT_JPEG_QUALITY = 75, SOFT_JPEG_QUALITY_SHARP = 80;   // 0..100, higher = better and bigger
// Live frame size, chosen by the phone with '1', '2' or '3'. Bigger looks better but arrives less often:
//   sensors with JPEG:  320x240 / 480x320 / 640x480       GC2145 (softJpeg):  400x300 / 800x600 / 800x600
volatile int liveLevel = 0;
const framesize_t JPEG_SIZES[] = { FRAMESIZE_QVGA, FRAMESIZE_HVGA, FRAMESIZE_VGA };
volatile int sizeWanted = -1;                   // set by the phone, applied in loop()

bool startCamera() {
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
  c.xclk_freq_hz = 16000000;          // at 20 MHz this board drops lines from every frame
#else                               // XIAO ESP32S3 Sense pin map
  c.pin_d0 = 15; c.pin_d1 = 17; c.pin_d2 = 18; c.pin_d3 = 16;
  c.pin_d4 = 14; c.pin_d5 = 12; c.pin_d6 = 11; c.pin_d7 = 48;
  c.pin_xclk = 10; c.pin_pclk = 13; c.pin_vsync = 38; c.pin_href = 47;
  c.pin_sccb_sda = 40; c.pin_sccb_scl = 39; c.pin_pwdn = -1; c.pin_reset = -1;
#endif
  // RGB565, not YUV: on the GC2145 the YUV output isn't white-balanced (everything came out yellow)
  c.pixel_format = softJpeg ? PIXFORMAT_RGB565 : PIXFORMAT_JPEG;
  // JPEG: buffer sized for the 800x600 "sharp" frame, live size set below.
  // softJpeg: always the full 800x600 view (see the note above).
  c.frame_size = FRAMESIZE_SVGA;
  c.jpeg_quality = 12;                // higher number = smaller file
  // Two buffers: the camera keeps capturing while we use one, so each frame is fresh.
  // With one buffer every frame was taken when the previous request ended: about 250 ms of extra lag.
  c.fb_count = 2;
  c.fb_location = CAMERA_FB_IN_PSRAM;
  c.grab_mode = CAMERA_GRAB_LATEST;
  esp_err_t err = esp_camera_init(&c);
  if (err == ESP_ERR_NOT_SUPPORTED && !softJpeg) {   // no built-in JPEG: capture raw and compress here
    softJpeg = true;
    c.pixel_format = PIXFORMAT_RGB565;
    err = esp_camera_init(&c);
  }
  if (err != ESP_OK) return false;
  sensor_t *s = esp_camera_sensor_get();
  static bool told = false;
  if (!told) { told = true; Serial.printf("Camera PID 0x%04X, %s\n", s->id.PID, softJpeg ? "JPEG made on the board" : "JPEG from the sensor"); }
  if (!softJpeg) s->set_framesize(s, JPEG_SIZES[liveLevel]);   // live frames, small enough for Bluetooth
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

// ---------- object boxes on the display ----------
// The phone sends what it detects (see link.html: sendBoxes). The display outlines each object with its
// name, like the boxes in the app's camera view. Text (answers, notifications, fall alerts) takes over
// while it's showing, then the boxes come back.
// Message on the text characteristic: 0x01, count, then per box: x, y, w, h, label length, label bytes.
portMUX_TYPE boxMux = portMUX_INITIALIZER_UNLOCKED;
Box boxes[4];
int boxCount = 0;
volatile bool boxesNew = false, boxesShowing = false;
uint32_t boxesAt = 0;

void parseBoxes(const uint8_t *d, size_t n) {
  Box b[4]; int count = 0;
  size_t i = 1;
  int want = n ? min((int)d[0], 4) : 0;
  while (count < want && i + 5 <= n) {
    Box &x = b[count];
    x.x = d[i]; x.y = d[i + 1]; x.w = d[i + 2]; x.h = d[i + 3];
    size_t len = min((size_t)d[i + 4], (size_t)12);
    i += 5;
    if (i + len > n) break;
    memcpy(x.label, d + i, len); x.label[len] = 0;
    i += d[i - 1];
    count++;
  }
  portENTER_CRITICAL(&boxMux);
  memcpy(boxes, b, sizeof(Box) * count); boxCount = count; boxesNew = true;
  portEXIT_CRITICAL(&boxMux);
}

void drawBoxScreen() {
  Box b[4]; int n;
  portENTER_CRITICAL(&boxMux);
  n = boxCount; memcpy(b, boxes, sizeof(Box) * n);
  portEXIT_CRITICAL(&boxMux);
  if (i2cLock) xSemaphoreTake(i2cLock, portMAX_DELAY);
  oled.clearBuffer();
  const int W = oled.getDisplayWidth(), H = oled.getDisplayHeight();
  const int cw = smallScreen ? 4 : 5, ch = smallScreen ? 6 : 7;
  oled.setFont(smallScreen ? u8g2_font_4x6_tf : u8g2_font_5x7_tf);
  for (int k = 0; k < n; k++) {
    int x = b[k].x * W / 256, y = b[k].y * H / 256;
    int w = max(3, b[k].w * W / 256), h = max(3, b[k].h * H / 256);
    if (x + w > W) w = W - x;
    if (y + h > H) h = H - y;
    oled.drawFrame(x, y, w, h);
    char lab[13];
    int maxc = max(3, min(12, (W - x - 1) / cw));
    strncpy(lab, b[k].label, maxc); lab[maxc] = 0;
    int ty = y >= ch + 1 ? y - 1 : min(H - 1, y + ch + 1);   // name above the box, or just inside it
    oled.drawStr(x + 1, ty, lab);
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

// Ask the phone for a fast link right after it connects: the 2 Mbit radio mode, full-size radio
// packets, and a 15-30 ms connection interval (within Apple's rules, so iPhones accept it).
BLEServer bleServer;
volatile bool tuneLink = false;
void requestFastLink() {
  bleServer.setDataLen(connHandle, 251, 2120);
  bleServer.setPhy(connHandle, BLEPhy::PHY_2M, BLEPhy::PHY_2M);
  BLEConnParams p = { 12, 24, 0, 400 };          // 15-30 ms interval, no latency, 4 s timeout
  bleServer.updateConnParams(connHandle, p);
}
// ---------- camera frames ----------
// Sensors with JPEG change size on the fly. softJpeg always captures the full 800x600 view, so there is
// nothing to switch: the size is picked when the frame is compressed.
void setJpegSensorSize(framesize_t size) {
  if (softJpeg) return;
  sensor_t *s = esp_camera_sensor_get();
  if (!s) return;
  s->set_framesize(s, size);
  for (int i = 0; i < 2; i++) { camera_fb_t *old = esp_camera_fb_get(); if (old) esp_camera_fb_return(old); }   // drop frames taken at the old size
}

// Shrink an RGB565 frame to half width and height by averaging each 2x2 block: the whole view, a quarter
// of the pixels, and less sensor noise than a crop.
const int HALVE_MAX_W = 800;
bool halve565(const uint8_t *src, int w, int h, uint8_t *dst) {
  // Two source rows at a time are copied into fast internal memory, then read 32 bits (two pixels) at a
  // time: reading PSRAM byte by byte made this 77 ms per frame.
  static uint32_t row0[HALVE_MAX_W / 2], row1[HALVE_MAX_W / 2];
  if (w > HALVE_MAX_W) return false;
  const int W = w / 2, H = h / 2;
  for (int y = 0; y < H; y++) {
    memcpy(row0, src + (size_t)(2 * y) * w * 2, (size_t)w * 2);
    memcpy(row1, src + (size_t)(2 * y + 1) * w * 2, (size_t)w * 2);
    uint16_t *d = (uint16_t *)(dst + (size_t)y * W * 2);
    for (int x = 0; x < W; x++) {
      uint32_t p = row0[x], q = row1[x];          // each word = two big-endian RGB565 pixels
      uint16_t a = __builtin_bswap16(p), b = __builtin_bswap16(p >> 16), c = __builtin_bswap16(q), e = __builtin_bswap16(q >> 16);
      uint16_t R = ((a >> 11) + (b >> 11) + (c >> 11) + (e >> 11) + 2) >> 2;
      uint16_t G = (((a >> 5) & 63) + ((b >> 5) & 63) + ((c >> 5) & 63) + ((e >> 5) & 63) + 2) >> 2;
      uint16_t B = ((a & 31) + (b & 31) + (c & 31) + (e & 31) + 2) >> 2;
      d[x] = __builtin_bswap16((R << 11) | (G << 5) | B);
    }
  }
  return true;
}

// ---------- frame pipeline ----------
// Background encoder tasks keep the newest live frame compressed and ready, so compressing overlaps with
// sending over Bluetooth. Boards that compress on the board (softJpeg) run one encoder on each processor
// core, working on alternate frames: shrinking + compressing a frame takes about 200 ms, so one core alone
// managed only 5 fps.
// Frames only ever live in memory and are freed as soon as they're sent or replaced: nothing is stored.
SemaphoreHandle_t camLock = nullptr;            // the camera: encoders vs. size changes and sleep
portMUX_TYPE slotMux = portMUX_INITIALIZER_UNLOCKED;
// The newest compressed frame (struct Frame, defined at the top), shared by everyone sending it: Bluetooth
// and Wi-Fi viewers. Each sender holds a reference while it sends; it's freed when the last one lets go.
Frame *latest = nullptr;
uint32_t frameSeq = 0;                          // capture order: an older frame never replaces a newer one
TaskHandle_t encoderHandle[2] = { nullptr, nullptr };
volatile uint32_t lastAsk = 0;                  // when the phone last asked for a frame over Bluetooth
volatile int streamViewers = 0;                 // Wi-Fi video viewers (halo_wifi.h)

// compress (or, for sensors with JPEG, copy) the camera's current frame at its full size; the caller
// holds camLock and frees *out
bool grabJpeg(int quality, uint8_t **out, size_t *len) {
  *out = nullptr;
  camera_fb_t *fb = esp_camera_fb_get();
  if (!fb) return false;
  bool ok;
  if (softJpeg) ok = frame2jpg(fb, quality, out, len);
  else {
    *out = (uint8_t *)heap_caps_malloc(fb->len, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (!*out) *out = (uint8_t *)malloc(fb->len);
    ok = *out != nullptr;
    if (ok) { memcpy(*out, fb->buf, fb->len); *len = fb->len; }
  }
  esp_camera_fb_return(fb);                     // raw frame freed right away
  if (!ok) { free(*out); *out = nullptr; }
  return ok;
}

void frameRelease(Frame *f) {
  if (!f) return;
  portENTER_CRITICAL(&slotMux);
  bool last = --f->refs == 0;
  portEXIT_CRITICAL(&slotMux);
  if (last) { free(f->buf); free(f); }          // frame freed: nothing is kept
}
// the newest frame if it's newer than `seq` (the caller releases it), else nullptr
Frame *frameNewerThan(uint32_t seq) {
  portENTER_CRITICAL(&slotMux);
  Frame *f = (latest && latest->seq > seq) ? latest : nullptr;
  if (f) f->refs++;
  portEXIT_CRITICAL(&slotMux);
  return f;
}
// publish a compressed frame (newer frames only); takes ownership of buf
void publish(uint8_t *buf, size_t len, uint32_t seq) {
  Frame *nf = (Frame *)malloc(sizeof(Frame));
  if (!nf) { free(buf); return; }
  *nf = { buf, len, seq, 1 };                    // the one reference held by `latest`
  Frame *old = nullptr;
  portENTER_CRITICAL(&slotMux);
  if (!latest || seq > latest->seq) { old = latest; latest = nf; nf = nullptr; }
  portEXIT_CRITICAL(&slotMux);
  if (nf) { free(nf->buf); free(nf); }          // an older frame finished late: drop it
  frameRelease(old);
}
void clearLatest() {
  portENTER_CRITICAL(&slotMux);
  Frame *old = latest; latest = nullptr;
  portEXIT_CRITICAL(&slotMux);
  frameRelease(old);
}

bool watched() { return (connected && millis() - lastAsk < 1500) || streamViewers > 0; }

void encoderTask(void *arg) {
  const bool first = arg == nullptr;
  // softJpeg small size: each encoder shrinks the 800x600 view into its own 400x300 buffer
  uint8_t *half = softJpeg ? (uint8_t *)heap_caps_malloc(400 * 300 * 2, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT) : nullptr;
  for (;;) {
    if (asleep || !watched()) {                 // nobody watching: stay idle
      if (first) clearLatest();
      vTaskDelay(pdMS_TO_TICKS(20)); continue;
    }
    uint8_t *buf = nullptr; size_t len = 0; bool ok = false; uint32_t seq = 0;
    xSemaphoreTake(camLock, portMAX_DELAY);
    if (asleep) { xSemaphoreGive(camLock); continue; }
    if (half && liveLevel == 0) {
      camera_fb_t *fb = esp_camera_fb_get();
      if (fb && fb->format == PIXFORMAT_RGB565 && fb->width <= HALVE_MAX_W && fb->width * fb->height <= 800 * 600) {
        int w = fb->width / 2, h = fb->height / 2;
        seq = ++frameSeq;
        halve565(fb->buf, fb->width, fb->height, half);
        esp_camera_fb_return(fb);
        xSemaphoreGive(camLock);                // compress without the camera: the other core grabs the next frame meanwhile
        ok = fmt2jpg(half, (size_t)w * h * 2, w, h, PIXFORMAT_RGB565, SOFT_JPEG_QUALITY, &buf, &len);
      } else {
        if (fb) esp_camera_fb_return(fb);
        xSemaphoreGive(camLock);
      }
    } else {
      seq = ++frameSeq;
      ok = grabJpeg(SOFT_JPEG_QUALITY, &buf, &len);
      xSemaphoreGive(camLock);
    }
    if (ok) publish(buf, len, seq); else free(buf);
    // keep going while someone watches: waiting for the camera's next frame paces the loop
    vTaskDelay(ok ? 1 : pdMS_TO_TICKS(20));
  }
}

// size changes and sleep take the camera away from the encoders while they work
void changeLiveSize(int level) {
  xSemaphoreTake(camLock, portMAX_DELAY);
  liveLevel = level;
  setJpegSensorSize(JPEG_SIZES[level]);
  clearLatest();                                // drop a frame made at the old size
  xSemaphoreGive(camLock);
}

void sendJpeg(const uint8_t *jpg, size_t len) {
  uint8_t head[5] = { 'S', (uint8_t)len, (uint8_t)(len >> 8), (uint8_t)(len >> 16), (uint8_t)(len >> 24) };
  sendNotify(frameChar, head, 5);
  size_t chunk = mtu > 23 ? min<size_t>(mtu - 3, 509) : 180;
  for (size_t off = 0; off < len && connected; off += chunk) {
    size_t n = min(chunk, (size_t)(len - off));
    if (!sendNotify(frameChar, jpg + off, n)) break;
  }
}

void sendLiveFrame() {
  static uint32_t lastSent = 0;                 // never send the same frame twice
  lastAsk = millis();
  Frame *f = nullptr;
  for (uint32_t t0 = millis(); !(f = frameNewerThan(lastSent)) && connected && millis() - t0 < 1500; ) delay(2);
  if (!f) return;                               // the phone asks again after a moment
  lastSent = f->seq;
  sendJpeg(f->buf, f->len);
  frameRelease(f);
}

// sharp = one full 800x600 frame (for reading text)
void sendSharpFrame() {
  xSemaphoreTake(camLock, portMAX_DELAY);
  setJpegSensorSize(FRAMESIZE_SVGA);
  uint8_t *jpg = nullptr; size_t len = 0;
  bool ok = grabJpeg(SOFT_JPEG_QUALITY_SHARP, &jpg, &len);
  setJpegSensorSize(JPEG_SIZES[liveLevel]);     // back to live size before the slow Bluetooth send
  xSemaphoreGive(camLock);
  if (ok) { sendJpeg(jpg, len); free(jpg); }
}

// ---------- live video over Wi-Fi ----------
#include "halo_wifi.h"   // uses the frame pipeline above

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
  xSemaphoreTake(camLock, portMAX_DELAY);
  esp_camera_deinit();                    // the camera uses the most power
  clearLatest();
  xSemaphoreGive(camLock);
  setCpuFrequencyMhz(80);                 // Bluetooth keeps running at 80 MHz
  if (connected) notifyByte(eventChar, 'S');
}

void wakeUp() {
  setCpuFrequencyMhz(240);
  xSemaphoreTake(camLock, portMAX_DELAY);
  if (!startCamera()) Serial.println("Camera restart failed");
  asleep = false;                         // only now may the encoder task use the camera again
  xSemaphoreGive(camLock);
  displayPower(true);
  drawText(connected ? "HALO\nawake" : "HALO\nwaiting for\nphone...");
  if (connected) notifyByte(eventChar, 'R');
}

// start the I2C bus on these pins and check whether an SSD1306 display answers (at 0x3C, or 0x3D on some)
bool displayAt(int sda, int scl) {
  Wire.end();
  Wire.begin(sda, scl, 400000);
  Wire.setTimeOut(5);
  for (uint8_t addr : { 0x3C, 0x3D }) { Wire.beginTransmission(addr); if (Wire.endTransmission() == 0) return true; }
  return false;
}

// look for the display on its pins, then (camera board) on the other free pins, in case wires landed
// elsewhere or got swapped. Leaves the bus on the pins it found, or on the usual pins.
bool findDisplay() {
  if (displayAt(I2C_SDA, I2C_SCL)) return true;
#ifdef BOARD_S3CAM
  // every pin that's safe to test (not flash/PSRAM, USB serial or camera pins), in case this board's
  // printed labels don't match the chip's pin numbers
  static const int FREE[] = { 1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 16, 19, 20, 46 };
  for (int a : FREE) for (int b : FREE) if (a != b && displayAt(a, b)) {
    Serial.printf("Display found on SDA GPIO%d, SCL GPIO%d instead of SDA GPIO%d, SCL GPIO%d: using those\n", a, b, I2C_SDA, I2C_SCL);
    I2C_SDA = a; I2C_SCL = b;
    return true;
  }
  displayAt(I2C_SDA, I2C_SCL);                  // back to the usual pins
#endif
  return false;
}

// set the display up as soon as it's found
void startDisplay() {
  oled.begin();
  oledOk = true;
  Serial.printf("Display found (SDA GPIO%d, SCL GPIO%d)\n", I2C_SDA, I2C_SCL);
}

// No display at start-up: keep looking every few seconds, so a display connected (or fixed) later
// starts working without a restart.
void displayWatchTask(void *) {
  while (!oledOk) {
    vTaskDelay(pdMS_TO_TICKS(10000));
    xSemaphoreTake(i2cLock, portMAX_DELAY);
    bool found = findDisplay();
    if (found) startDisplay();
    xSemaphoreGive(i2cLock);
    if (found) { textChanged = true; holdUntil = 0; }   // loop() redraws the current text
  }
  vTaskDelete(nullptr);
}

void setup() {
  Serial.begin(115200);
#ifdef BOARD_ESP32CAM
  pinMode(FLASH_LED, OUTPUT); digitalWrite(FLASH_LED, LOW);   // no flash, ever
#endif
  pinMode(TOUCH_PIN, INPUT);
  i2cLock = xSemaphoreCreateMutex();
  camLock = xSemaphoreCreateMutex();
  // the display (and motion sensor) wires, set up before anything else starts the bus
  { Preferences p; p.begin("halo", true); useScreen(p.getBool("small", false)); screenOrient = p.getInt("orient", 0); p.end(); }   // remembered screen size and orientation
  applyOrient();
  if (findDisplay()) startDisplay();
  else {
    Serial.printf("No display found yet: check its wires (SDA GPIO%d, SCL GPIO%d, VCC 3V3, GND). Still looking.\n", I2C_SDA, I2C_SCL);
    oled.begin();                         // harmless without a display
    xTaskCreatePinnedToCore(displayWatchTask, "display", 4096, nullptr, 1, nullptr, 1);
  }
  drawText("HALO\nstarting...");
  Serial.println(motion::begin(i2cLock) ? "Fall detection on" : "No motion sensor: fall detection off");

#ifdef BOARD_ESP32CAM
  if (!startCamera()) { drawText("Camera error\nCheck the ribbon\nand 5V power"); Serial.println("Camera init failed"); }
#else
  if (!startCamera()) { drawText("Camera error\nCheck PSRAM:\nOPI PSRAM"); Serial.println("Camera init failed"); }
#endif
  // live-frame encoders: core 0, plus core 1 when the board compresses its own JPEGs. loop() sends from
  // core 1 and mostly waits on Bluetooth, and Bluetooth's own tasks outrank the encoders.
  xTaskCreatePinnedToCore(encoderTask, "jpeg0", 16384, nullptr, 1, &encoderHandle[0], 0);
  if (softJpeg) xTaskCreatePinnedToCore(encoderTask, "jpeg1", 16384, (void *)1, 1, &encoderHandle[1], 1);

  BLE.begin("HALO");
  BLE.setMTU(517);
  // pairing (once, "Just Works") is needed for iPhone notifications
  BLESecurity sec = BLE.getSecurity();
  sec.setIOCapability(BLEIOCapability::NoInputNoOutput);
  sec.setAuthenticationMode(true, false, true);
  ancs::setup();
  BLEServer server = BLE.createServer();
  bleServer = server;
  server.onConnect([](BLEServer &s, const BLEConnInfo &c) {
    connected = true; mtu = c.getMTU(); shownText = "HALO\nconnected"; textChanged = true;
    connHandle = c.getHandle(); ancsAt = millis() + 2500;   // let the app finish connecting first
    tuneLink = true;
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
    if (n && d[0] >= '1' && d[0] <= '3') sizeWanted = d[0] - '1';                     // live size: small / medium / large
    if (n && d[0] == 'm') screenWanted = 1;                                           // display: small 0.49" (64x32)
    if (n && d[0] == 'M') screenWanted = 0;                                           // ... big 0.96" (128x64)
    if (n >= 2 && d[0] == 'O' && d[1] >= '0' && d[1] <= '3') orientWanted = d[1] - '0';   // orientation: 'O' + 0..3
  });
  textChar.onWrite([](BLECharacteristic &c, const BLEConnInfo &) {
    size_t n = 0; const uint8_t *d = c.getValue(&n);
    if (n >= 2 && d[0] == 0x01) { parseBoxes(d + 1, n - 1); return; }   // object boxes
    shownText = c.getStringValue(); textChanged = true;
  });
  server.start();
  BLEAdvertising adv = BLE.getAdvertising();
  adv.addServiceUUID(SVC_UUID);
  adv.start();
  drawText(shownText);
  Serial.println("HALO ready on " BOARD_NAME ", advertising as \"HALO\"");
  hwifi::begin();                         // live video over Wi-Fi, once it's been set up
}

void loop() {
  hwifi::loop();
  if (tuneLink && connected) { tuneLink = false; requestFastLink(); }
  if (screenWanted >= 0) {                // switch display size, remember it, redraw
    bool small = screenWanted == 1; screenWanted = -1;
    if (small != smallScreen) {
      xSemaphoreTake(i2cLock, portMAX_DELAY);
      useScreen(small);
      if (oledOk) oled.begin();
      xSemaphoreGive(i2cLock);
      Preferences p; p.begin("halo", false); p.putBool("small", small); p.end();
      Serial.printf("Display size: %s\n", small ? "small 0.49\" (64x32)" : "big 0.96\" (128x64)");
      textChanged = true; holdUntil = 0;
    }
  }
  if (orientWanted >= 0) {                // flip / mirror the display, remember it, redraw
    int o = orientWanted; orientWanted = -1;
    if (o != screenOrient) {
      xSemaphoreTake(i2cLock, portMAX_DELAY);
      screenOrient = o; applyOrient();
      xSemaphoreGive(i2cLock);
      Preferences p; p.begin("halo", false); p.putInt("orient", o); p.end();
      static const char *NAMES[] = { "normal", "mirrored", "upside down", "mirrored + upside down" };
      Serial.printf("Display orientation: %s\n", NAMES[o]);
      textChanged = true; holdUntil = 0;
    }
  }
  if (sizeWanted >= 0) {                  // the phone picked a new live size
    int level = sizeWanted; sizeWanted = -1;
    if (level != liveLevel) { if (asleep) liveLevel = level; else changeLiveSize(level); }   // asleep: applied on wake
  }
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
  if (boxesNew && millis() >= holdUntil && !fallShowing) {          // the phone sent new object boxes
    boxesNew = false; boxesShowing = true; boxesAt = millis(); drawBoxScreen();
  }
  if (boxesShowing && millis() - boxesAt > 2500) { boxesShowing = false; textChanged = true; }   // boxes stopped coming
  if (textChanged && millis() >= holdUntil) { textChanged = false; boxesShowing = false; drawText(shownText); }
  if (connected && frameWanted) {
    bool sharp = sharpWanted; frameWanted = false; sharpWanted = false;
    if (sharp) sendSharpFrame(); else sendLiveFrame();
  }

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
