// halo_motion.h: fall detection and auto sleep with a small MPU-6050 motion sensor (GY-521 board).
//
// Wiring: shares the display's I2C wires, so no new pins.
//   VCC -> 3V3, GND -> GND, SDA -> D4, SCL -> D5   (address 0x68, leave AD0 unconnected)
//
// How a fall looks to the sensor: a short moment of free fall (almost no force),
// then a hard impact, then lying still. Taking the glasses off and dropping them on a
// table can look the same, which is why the wearer can cancel with a tap.
// Auto sleep: on a head, glasses are never perfectly still (tiny head movements always show up on the
// gyro). Lying on a table, they are. So "still for a while" means "taken off".
//
// If no sensor is connected, fall detection and auto sleep simply stay off.

#pragma once
#include <Arduino.h>
#include <Wire.h>

namespace motion {

const uint8_t ADDR = 0x68;
bool present = false;
volatile bool fall = false;                  // set when a fall is detected; the sketch clears it
volatile uint32_t lastMove = 0;              // millis() when the glasses last moved
static SemaphoreHandle_t bus = nullptr;      // the I2C wires are shared with the display

static bool wr(uint8_t reg, uint8_t v) {
  Wire.beginTransmission(ADDR); Wire.write(reg); Wire.write(v);
  return Wire.endTransmission() == 0;
}
static bool rd(uint8_t reg, uint8_t *b, size_t n) {
  Wire.beginTransmission(ADDR); Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom((int)ADDR, (int)n) != (int)n) return false;
  for (size_t i = 0; i < n; i++) b[i] = Wire.read();
  return true;
}

// total acceleration in g (1.0 when still) and rotation on each axis in degrees/second; false if the read failed
static bool readMotion(float &g, float r[3]) {
  uint8_t b[14];
  if (!rd(0x3B, b, 14)) return false;                  // accel x,y,z, temperature, gyro x,y,z
  float x = (int16_t)(b[0] << 8 | b[1]) / 4096.0f;    // +/-8 g range: 4096 per g
  float y = (int16_t)(b[2] << 8 | b[3]) / 4096.0f;
  float z = (int16_t)(b[4] << 8 | b[5]) / 4096.0f;
  r[0] = (int16_t)(b[8] << 8 | b[9]) / 65.5f;         // +/-500 deg/s range: 65.5 per deg/s
  r[1] = (int16_t)(b[10] << 8 | b[11]) / 65.5f;
  r[2] = (int16_t)(b[12] << 8 | b[13]) / 65.5f;
  g = sqrtf(x * x + y * y + z * z);
  return true;
}

// milliseconds the glasses have been completely still (0 if no sensor)
uint32_t stillFor() { return present ? millis() - lastMove : 0; }

static void task(void *) {
  enum { IDLE, FREEFALL, AWAIT_IMPACT, SETTLE, CHECK } st = IDLE;
  uint32_t t = 0; float lo = 99, hi = 0;
  lastMove = millis();
  float bias[3] = {0, 0, 0}, gBase = 1; bool biasSet = false;   // every sensor reads a little off even when still
  for (;;) {
    float g = -1, r[3];
    if (xSemaphoreTake(bus, pdMS_TO_TICKS(30))) { if (!readMotion(g, r)) g = -1; xSemaphoreGive(bus); }
    uint32_t now = millis();
    if (g >= 0) {
      if (!biasSet) { for (int i = 0; i < 3; i++) bias[i] = r[i]; gBase = g; biasSet = true; }
      float dev = 0;                                     // rotation compared with the slowly learned offset
      for (int i = 0; i < 3; i++) { float d = r[i] - bias[i]; dev += d * d; bias[i] += (r[i] - bias[i]) * 0.005f; }
      // any real movement (a head always makes some): turning over 2 deg/s, or a jolt
      if (sqrtf(dev) > 2.0f || fabsf(g - gBase) > 0.06f) lastMove = now;
      gBase += (g - gBase) * 0.02f;
    }
    if (g >= 0) switch (st) {
      case IDLE:                                             // waiting
        if (g < 0.45f) { st = FREEFALL; t = now; }
        else if (g > 3.2f) { st = SETTLE; t = now; }         // a very hard knock on its own
        break;
      case FREEFALL:                                         // falling: almost no force
        if (g >= 0.45f) {
          bool long_enough = now - t >= 60;
          if (long_enough && g > 2.2f) { st = SETTLE; t = now; }
          else { st = long_enough ? AWAIT_IMPACT : IDLE; t = now; }
        }
        break;
      case AWAIT_IMPACT:                                     // the hit should follow within a second
        if (g > 2.2f) { st = SETTLE; t = now; }
        else if (now - t > 1000) st = IDLE;
        break;
      case SETTLE:                                           // let things settle
        if (now - t > 1500) { st = CHECK; t = now; lo = 99; hi = 0; }
        break;
      case CHECK:                                            // lying still for 1.5 s = a fall
        lo = min(lo, g); hi = max(hi, g);
        if (now - t > 1500) { if (hi - lo < 0.3f) fall = true; st = IDLE; }
        break;
    }
    vTaskDelay(pdMS_TO_TICKS(20));                           // 50 readings a second
  }
}

// call after the display has started; returns false if no sensor is connected
bool begin(SemaphoreHandle_t i2cLock) {
  bus = i2cLock;
  uint8_t who = 0;
  xSemaphoreTake(bus, portMAX_DELAY);
  present = rd(0x75, &who, 1) && (who == 0x68 || who == 0x70 || who == 0x72 || who == 0x98);   // MPU-6050 and clones
  if (present) { wr(0x6B, 0x01); wr(0x1C, 0x10); wr(0x1B, 0x08); wr(0x1A, 0x03); }   // wake up (gyro clock), +/-8 g, +/-500 deg/s, smooth out vibration
  xSemaphoreGive(bus);
  if (present) xTaskCreatePinnedToCore(task, "motion", 3072, nullptr, 1, nullptr, 0);
  return present;
}

}  // namespace motion
