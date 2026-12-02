/*
  HALO Stage 1b firmware: Seeed XIAO ESP32S3 Sense
  Everything from Stage 1, plus:
  - Voice: hold the touch pad and talk. The built-in mic streams your voice to the phone
    (8 kHz, compressed) while you hold it, up to 8 seconds. Nothing is stored.
  - Speaker: the phone sends the answer text; the board speaks it through the
    MAX98357A amp and the bone-conduction transducer, with the volume capped.
  - Battery: runs from a LiPo soldered to the BAT pads (see BUILD_STAGE1.md).

  Touch pad
  - Tap:  "What am I looking at?"
  - Hold: talk (release to send)

  Buttons (optional, see BUILD_STAGE1.md section 11)
  - Right button: HUD + AI off. The display, camera and mic switch off and HALO is a plain
    pair of glasses. Press again to turn everything back on.
  - Left button: sun shade. Darkens / clears the liquid-crystal film in front of the lenses.

  Auto sleep (needs the same motion sensor)
  - Take the glasses off and put them down: after 45 seconds of lying completely still, the display
    and camera switch off and the processor slows down. Pick them up and they wake in a moment.

  Fall detection (halo_motion.h, optional MPU-6050 on the display's wires)
  - After a fall the display asks "FALL?" and the phone counts down to calling your emergency
    contact. Tap the touch pad if you're OK.

  iPhone notifications (halo_ancs.h)
  - Messages, calls and other alerts show on the display for 6 seconds. The first time, the iPhone
    asks to pair with HALO and to share notifications: tap Pair and Allow.

  Arduino IDE setup
  - Board package "esp32" by Espressif (4.x), board "XIAO_ESP32S3", Tools > PSRAM: "OPI PSRAM"
  - Libraries: "U8g2" (olikraus) and "ESP8266Audio" (Earle F. Philhower) from the Library Manager,
    plus ESP8266SAM as a ZIP from https://github.com/earlephilhower/ESP8266SAM (see BUILD_STAGE1.md)

  Wiring (Stage 1 + amp)
  - OLED   SDA -> D4, SCL -> D5, VCC -> 3V3, GND -> GND
  - TTP223 I/O -> D1, VCC -> 3V3, GND -> GND
  - MAX98357A  BCLK -> D2, LRC -> D3, DIN -> D6, VIN -> 3V3, GND -> GND, GAIN -> VIN (6 dB, quieter than the default)
               speaker + / - -> bone-conduction transducer
  - Right button (HUD off)  -> D0 and GND
  - Left button (sun shade) -> D7 and GND
  - Liquid-crystal light valve: one wire -> D8, the other -> D9 (driven with AC, no extra parts)
    Leave the microSD slot empty: it shares D8 and D9.
*/

#include <Arduino.h>
#if !defined(CONFIG_IDF_TARGET_ESP32S3)
#error "Stage 1b needs the XIAO ESP32S3 Sense (it uses the XIAO's microphone). On an ESP32-CAM, use halo_stage1."
#endif

#include <Wire.h>
#include <U8g2lib.h>
#include "esp_camera.h"
#include <ESP_I2S.h>
#include <BLE.h>          // the Bluetooth library built into esp32 core 4.x
#include "halo_ancs.h"     // iPhone notifications on the display
#include "halo_motion.h"   // fall detection (optional MPU-6050)
#include <AudioOutput.h>
#include <ESP8266SAM.h>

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

const int TOUCH_PIN = 2;                       // D1
const int AMP_BCLK = 3, AMP_LRC = 4, AMP_DIN = 43;   // D2, D3, D6
const int MIC_CLK = 42, MIC_DATA = 41;         // built-in PDM mic on the Sense board
const float SPEAKER_VOLUME = 0.35;             // 0..1. Capped low so people nearby can't hear it
const int MIC_GAIN = 4;
const uint32_t MAX_TALK_MS = 8000;
const int HUD_BTN = 1;                         // D0: right button to GND
const int SHADE_BTN = 44;                      // D7: left button to GND
const int SHADE_A = 7, SHADE_B = 8;            // D8, D9: liquid-crystal film
const int SHADE_HZ = 100;                      // AC drive: DC slowly damages liquid crystal

// ---------- Bluetooth: must match link.html ----------
static const BLEUUID SVC_UUID  ("7a1f0001-3c2b-4d8e-9a10-48414c4f0000");
static const BLEUUID FRAME_UUID("7a1f0002-3c2b-4d8e-9a10-48414c4f0000");   // notify: JPEG frames
static const BLEUUID CTRL_UUID ("7a1f0003-3c2b-4d8e-9a10-48414c4f0000");   // write: 'F' = send one frame, 'H' = one sharp frame
static const BLEUUID TEXT_UUID ("7a1f0004-3c2b-4d8e-9a10-48414c4f0000");   // write: text to show
static const BLEUUID EVENT_UUID("7a1f0005-3c2b-4d8e-9a10-48414c4f0000");   // notify: 'T' tap, 'D' talk start, 'U' talk end,
                                                                            //   'Z' HUD off, 'W' HUD on, 'K' shade on, 'k' shade off,
                                                                            //   'N' + app 0x1F title 0x1F message: iPhone notification, 'X' fall, 'x' fall cancelled,
                                                                            //   'S' asleep (taken off), 'R' awake again
static const BLEUUID AUDIO_UUID("7a1f0006-3c2b-4d8e-9a10-48414c4f0000");   // notify: 'A' start, mu-law audio, 'E' end
static const BLEUUID SAY_UUID  ("7a1f0007-3c2b-4d8e-9a10-48414c4f0000");   // write: text to speak

BLECharacteristic frameChar, eventChar, audioChar, ctrlChar, textChar, sayChar;
volatile bool connected = false, frameWanted = false, sharpWanted = false, textChanged = false, sayWanted = false, stateWanted = false;
bool hudOn = true, shadeOn = false;
bool notifOn = true;                            // show iPhone notifications (the app can turn this off)
volatile uint16_t connHandle = 0xFFFF;
volatile uint32_t ancsAt = 0;                   // when to start listening for iPhone notifications
uint32_t holdUntil = 0; bool restoreText = false;   // keep a notification on screen for a few seconds
bool fallOn = true, fallShowing = false;        // fall detection (the app can turn it off)
bool autoSleep = true, asleep = false;          // auto sleep when the glasses are taken off
const uint32_t SLEEP_AFTER_MS = 45000;          // completely still this long = not being worn
uint32_t fallUntil = 0;
SemaphoreHandle_t i2cLock = nullptr;            // display and motion sensor share the I2C wires
volatile uint16_t mtu = 23;
String shownText = "HALO\nwaiting for\nphone...", sayText;

I2SClass mic, spk;

// ---------- speaker output for the SAM speech synthesizer ----------
class I2SSpeaker : public AudioOutput {
  int16_t buf[128]; int n = 0; bool running = false; int rateNow = 0;
 public:
  bool SetRate(int hz) override { hertz = hz; return true; }
  bool begin() override {
    if (!running || rateNow != hertz) {
      if (running) spk.end();
      running = spk.begin(I2S_MODE_STD, hertz ? hertz : 22050, I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_MONO);
      rateNow = hertz;
    }
    n = 0; return running;
  }
  bool ConsumeSample(int16_t sample[2]) override {
    buf[n++] = Amplify(sample[0]);
    if (n == 128) { spk.write((uint8_t *)buf, sizeof(buf)); n = 0; }
    return true;
  }
  void flushBuf() { if (n) { spk.write((uint8_t *)buf, n * 2); n = 0; } }
  bool stop() override { flushBuf(); return true; }
};
I2SSpeaker speaker;
ESP8266SAM sam;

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
  c.frame_size = FRAMESIZE_SVGA;      // buffer sized for the 800x600 "sharp" frame used for reading text
  c.jpeg_quality = 14;
  c.fb_count = 2;                     // two buffers: each frame is fresh (one buffer added about 250 ms of lag)
  c.fb_location = CAMERA_FB_IN_PSRAM;
  c.grab_mode = CAMERA_GRAB_LATEST;
  if (esp_camera_init(&c) != ESP_OK) return false;
  sensor_t *s = esp_camera_sensor_get();
  s->set_framesize(s, FRAMESIZE_QVGA); // live frames: 320x240, small enough for Bluetooth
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
// retry a notification if the Bluetooth send queue is full. Note: in esp32 core 4.0.0, notify(data, len)
// always reports OK and silently drops the chunk when the queue is full; notify(connHandle, data, len)
// reports the real result, so use that.
bool sendNotify(BLECharacteristic &ch, const uint8_t *data, size_t len) {
  for (uint32_t t0 = millis(); connected && millis() - t0 < 2000; delay(4)) if (ch.notify(connHandle, data, len)) return true;
  if (connected) Serial.println("Bluetooth send queue stuck: data dropped");
  return false;
}
void notifyByte(BLECharacteristic &ch, uint8_t b) { sendNotify(ch, &b, 1); }
// ---------- send one camera frame ----------
// sharp = one 800x600 frame (for reading text). Takes about a second over Bluetooth.
void sendFrame(bool sharp) {
  sensor_t *s = esp_camera_sensor_get();
  if (sharp) {
    s->set_framesize(s, FRAMESIZE_SVGA);
    camera_fb_t *old = esp_camera_fb_get();          // drop the frame taken at the old size
    if (old) esp_camera_fb_return(old);
  }
  camera_fb_t *fb = esp_camera_fb_get();
  if (!fb) { if (sharp) s->set_framesize(s, FRAMESIZE_QVGA); return; }
  uint32_t len = fb->len;
  uint8_t head[5] = { 'S', (uint8_t)len, (uint8_t)(len >> 8), (uint8_t)(len >> 16), (uint8_t)(len >> 24) };
  sendNotify(frameChar, head, 5);
  size_t chunk = mtu > 23 ? min<size_t>(mtu - 3, 509) : 180;
  for (size_t off = 0; off < len && connected; off += chunk) {
    size_t n = min(chunk, (size_t)(len - off));
    if (!sendNotify(frameChar, fb->buf + off, n)) break;
  }
  esp_camera_fb_return(fb);             // frame is freed right away, nothing is kept
  if (sharp) s->set_framesize(s, FRAMESIZE_QVGA);
}

// ---------- voice: G.711 mu-law, 8 kHz ----------
uint8_t muLaw(int16_t pcm) {
  const int BIAS = 0x84, CLIP = 32635;
  int sign = (pcm >> 8) & 0x80;
  int s = sign ? -(int)pcm : pcm;
  if (s > CLIP) s = CLIP;
  s += BIAS;
  int exponent = 7;
  for (int mask = 0x4000; (s & mask) == 0 && exponent > 0; mask >>= 1) exponent--;
  int mantissa = (s >> (exponent + 3)) & 0x0F;
  return ~(sign | (exponent << 4) | mantissa);
}

void recordWhileHeld() {
  notifyByte(eventChar, 'D');
  drawText("Listening...");
  notifyByte(audioChar, 'A');
  int16_t in[320];                       // 20 ms at 16 kHz
  uint8_t out[160];                      // 20 ms at 8 kHz, mu-law
  uint32_t start = millis();
  size_t chunk = mtu > 23 ? min<size_t>(mtu - 3, 160) : 20;
  while (digitalRead(TOUCH_PIN) == HIGH && millis() - start < MAX_TALK_MS && connected) {
    size_t got = mic.readBytes((char *)in, sizeof(in)) / 2;
    int m = 0;
    for (size_t i = 0; i + 1 < got; i += 2) {        // 16 kHz -> 8 kHz, averaging pairs
      int32_t s = ((int32_t)in[i] + in[i + 1]) / 2 * MIC_GAIN;
      if (s > 32767) s = 32767; if (s < -32768) s = -32768;
      out[m++] = muLaw((int16_t)s);
    }
    for (int off = 0; off < m; off += chunk) {
      int n = min((int)chunk, m - off);
      if (n < 2) break;                              // 1-byte packets are reserved for markers
      sendNotify(audioChar, out + off, n);
    }
  }
  notifyByte(audioChar, 'E');
  notifyByte(eventChar, 'U');
  drawText("Thinking...");
  while (digitalRead(TOUCH_PIN) == HIGH) delay(5);  // wait for release if we hit the time limit
}

// ---------- plain-glasses mode and sun shade ----------
void sendState() {
  notifyByte(eventChar, hudOn ? 'W' : 'Z');
  notifyByte(eventChar, shadeOn ? 'K' : 'k');
  notifyByte(eventChar, asleep ? 'S' : 'R');
}

void setHud(bool on) {
  if (on == hudOn) return;
  if (asleep) {                          // pressed while asleep: camera and display are already off
    asleep = false; setCpuFrequencyMhz(240);
    if (connected) notifyByte(eventChar, 'R');
    if (!on) { hudOn = false; if (connected) notifyByte(eventChar, 'Z'); return; }
  }
  hudOn = on;
  if (on) {
    displayPower(true);
    if (!startCamera()) Serial.println("Camera restart failed");
    drawText(connected ? "HALO\non" : "HALO\nwaiting for\nphone...");
  } else {
    frameWanted = false; sayWanted = false;
    drawText("HUD off");
    delay(600);
    displayPower(false);                 // display dark
    esp_camera_deinit();                 // camera fully off
  }
  if (connected) notifyByte(eventChar, on ? 'W' : 'Z');
}

// The light valve is driven with a 100 Hz square wave on two pins in opposite phase,
// so the film sees about +/-3.3 V AC. Both pins low = clear.
void setShade(bool on) {
  shadeOn = on;
  if (on) {
    ledcAttachChannel(SHADE_A, SHADE_HZ, 8, 2);   // channels 2/3: the camera clock uses channel 0
    ledcAttachChannel(SHADE_B, SHADE_HZ, 8, 3);
    ledcOutputInvert(SHADE_B, true);
    ledcWrite(SHADE_A, 128);
    ledcWrite(SHADE_B, 128);
  } else {
    ledcDetach(SHADE_A); ledcDetach(SHADE_B);
    pinMode(SHADE_A, OUTPUT); digitalWrite(SHADE_A, LOW);
    pinMode(SHADE_B, OUTPUT); digitalWrite(SHADE_B, LOW);
  }
  if (connected) notifyByte(eventChar, on ? 'K' : 'k');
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
  asleep = true;
  frameWanted = false; sayWanted = false;
  drawText("zz\nsleeping");
  delay(500);
  displayPower(false);
  esp_camera_deinit();                    // the camera uses the most power
  setCpuFrequencyMhz(80);                 // Bluetooth keeps running at 80 MHz
  if (connected) notifyByte(eventChar, 'S');
  Serial.println("Asleep: glasses taken off");
}

void wakeUp() {
  asleep = false;
  setCpuFrequencyMhz(240);
  if (!startCamera()) Serial.println("Camera restart failed");
  displayPower(true);
  drawText(connected ? "HALO\nawake" : "HALO\nwaiting for\nphone...");
  if (connected) notifyByte(eventChar, 'R');
  Serial.println("Awake");
}

// ---------- fall detection ----------
void fallAlert() {
  if (!hudOn) displayPower(true);                  // wake the display even in plain-glasses mode
  drawText("FALL?\nTap the pad\nif you're OK");
  fallShowing = true; fallUntil = millis() + 30000;
  holdUntil = fallUntil; restoreText = true;
  if (connected) notifyByte(eventChar, 'X');       // the phone starts its countdown
  sam.Say(&speaker, "Did you fall? Tap if you are OK.");
}

// true once per press (button to GND, debounced)
bool pressed(int pin, bool &last, uint32_t &t) {
  bool down = digitalRead(pin) == LOW;
  if (down != last && millis() - t > 30) { last = down; t = millis(); return down; }
  return false;
}

void setup() {
  Serial.begin(115200);
  pinMode(TOUCH_PIN, INPUT);
  pinMode(HUD_BTN, INPUT_PULLUP);
  pinMode(SHADE_BTN, INPUT_PULLUP);
  setShade(false);
  i2cLock = xSemaphoreCreateMutex();
  oled.begin();
  drawText("HALO\nstarting...");
  Serial.println(motion::begin(i2cLock) ? "Fall detection on" : "No motion sensor: fall detection off");

  if (!startCamera()) { drawText("Camera error\nCheck PSRAM:\nOPI PSRAM"); Serial.println("Camera init failed"); }

  // the PDM mic needs the first I2S port, so start it before the speaker
  mic.setPinsPdmRx(MIC_CLK, MIC_DATA);
  if (!mic.begin(I2S_MODE_PDM_RX, 16000, I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_MONO)) Serial.println("Mic init failed");
  spk.setPins(AMP_BCLK, AMP_LRC, AMP_DIN);
  speaker.SetGain(SPEAKER_VOLUME);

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
  audioChar = svc.createCharacteristic(AUDIO_UUID, BLEProperty::Read | BLEProperty::Notify, BLEPermission::ReadOpen);
  ctrlChar  = svc.createCharacteristic(CTRL_UUID,  BLEProperty::Write,  BLEPermission::WriteOpen);
  textChar  = svc.createCharacteristic(TEXT_UUID,  BLEProperty::Write,  BLEPermission::WriteOpen);
  sayChar   = svc.createCharacteristic(SAY_UUID,   BLEProperty::Write,  BLEPermission::WriteOpen);
  ctrlChar.onWrite([](BLECharacteristic &c, const BLEConnInfo &) {
    size_t n = 0; const uint8_t *d = c.getValue(&n);
    if (n && d[0] == 'F') { if (hudOn && !asleep) frameWanted = true; else stateWanted = true; }   // off or asleep: tell the phone why
    if (n && d[0] == 'H') { if (hudOn && !asleep) { sharpWanted = true; frameWanted = true; } else stateWanted = true; }   // one sharp 800x600 frame
    if (n && d[0] == 'Q') stateWanted = true;                                         // phone asks for HUD / shade state
    if (n && d[0] == 'N') notifOn = true;                                             // iPhone notifications on
    if (n && d[0] == 'n') notifOn = false;                                            // ... and off
    if (n && d[0] == 'L') fallOn = true;                                              // fall detection on
    if (n && d[0] == 'l') fallOn = false;                                             // ... and off
    if (n && d[0] == 'A') autoSleep = true;                                           // auto sleep on
    if (n && d[0] == 'a') autoSleep = false;                                          // ... and off
  });
  textChar.onWrite([](BLECharacteristic &c, const BLEConnInfo &) { shownText = c.getStringValue(); textChanged = true; });
  sayChar.onWrite([](BLECharacteristic &c, const BLEConnInfo &) { if (hudOn) { sayText = c.getStringValue(); sayWanted = true; } });
  server.start();
  BLEAdvertising adv = BLE.getAdvertising();
  adv.addServiceUUID(SVC_UUID);
  adv.start();
  drawText(shownText);
  Serial.println("HALO ready, advertising as \"HALO\"");
}

void loop() {
  static bool hudLast = false, shadeLast = false; static uint32_t hudT = 0, shadeT = 0;
  if (pressed(HUD_BTN, hudLast, hudT)) setHud(!hudOn);
  if (pressed(SHADE_BTN, shadeLast, shadeT)) setShade(!shadeOn);   // works in both modes
  if (stateWanted && connected) { stateWanted = false; sendState(); }
  if (ancsAt && connected && millis() > ancsAt) { ancsAt = 0; ancs::begin(connHandle); }
  // auto sleep: still for 45 s = taken off; any movement = picked up again
  if (motion::present) {
    uint32_t still = motion::stillFor();
    if (!asleep && autoSleep && hudOn && !fallShowing && still > SLEEP_AFTER_MS) goToSleep();
    else if (asleep && (still < 300 || !autoSleep)) wakeUp();
  }
  if (motion::fall) { motion::fall = false; if (fallOn && !asleep) fallAlert(); }   // works in plain-glasses mode too
  if (fallShowing) {
    if (digitalRead(TOUCH_PIN) == HIGH) {                                    // "I'm OK"
      fallShowing = false;
      if (connected) notifyByte(eventChar, 'x');
      drawText("OK, glad\nyou're fine"); holdUntil = millis() + 2000; restoreText = true;
      while (digitalRead(TOUCH_PIN) == HIGH) delay(5);
    } else if (millis() > fallUntil) fallShowing = false;
  }
  if (asleep) { textChanged = false; ancs::pending = false; delay(50); return; }   // lying on the table: nothing else runs
  if (!hudOn) {                                                              // plain glasses: nothing else runs
    textChanged = false; ancs::pending = false;
    if (restoreText && millis() >= holdUntil) { restoreText = false; displayPower(false); }
    delay(20); return;
  }

  if (ancs::pending) { ancs::pending = false; if (notifOn) showNotification(); }
  if (restoreText && millis() >= holdUntil) { restoreText = false; textChanged = true; }
  if (textChanged && millis() >= holdUntil) { textChanged = false; drawText(shownText); }
  if (sayWanted) {
    sayWanted = false;
    String t = sayText;
    sam.Say(&speaker, t.c_str());        // blocks until finished speaking
  }
  if (connected && frameWanted) { bool sharp = sharpWanted; frameWanted = false; sharpWanted = false; sendFrame(sharp); }

  // touch: short tap = 'T', hold for 0.4 s = talk
  static bool down = false; static uint32_t t0 = 0;
  bool now = digitalRead(TOUCH_PIN) == HIGH;
  if (now && !down) { down = true; t0 = millis(); }
  if (now && down && millis() - t0 > 400) {
    if (connected) recordWhileHeld();
    down = false;
  }
  if (!now && down) {
    down = false;
    if (millis() - t0 > 40 && connected) notifyByte(eventChar, 'T');
  }
  delay(5);
}
