// halo_motion.h: fall detection with a small MPU-6050 motion sensor (GY-521 board).
//
// Wiring: shares the display's I2C wires, so no new pins.
//   VCC -> 3V3, GND -> GND, SDA -> D4, SCL -> D5   (address 0x68, leave AD0 unconnected)
//
// How a fall looks to the sensor: a short moment of free fall (almost no force),
// then a hard impact, then lying still. Taking the glasses off and dropping them on a
// table can look the same, which is why the wearer can cancel with a tap.
// If no sensor is connected, fall detection simply stays off.

#pragma once
#include <Arduino.h>
#include <Wire.h>

namespace motion {

const uint8_t ADDR = 0x68;
bool present = false;
volatile bool fall = false;                  // set when a fall is detected; the sketch clears it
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

// total acceleration in g (1.0 when still), or -1 if the read failed
static float readG() {
  uint8_t b[6];
  if (!rd(0x3B, b, 6)) return -1;
  float x = (int16_t)(b[0] << 8 | b[1]) / 4096.0f;    // +/-8 g range: 4096 per g
  float y = (int16_t)(b[2] << 8 | b[3]) / 4096.0f;
  float z = (int16_t)(b[4] << 8 | b[5]) / 4096.0f;
  return sqrtf(x * x + y * y + z * z);
}

static void task(void *) {
  enum { IDLE, FREEFALL, AWAIT_IMPACT, SETTLE, CHECK } st = IDLE;
  uint32_t t = 0; float lo = 99, hi = 0;
  for (;;) {
    float g = -1;
    if (xSemaphoreTake(bus, pdMS_TO_TICKS(30))) { g = readG(); xSemaphoreGive(bus); }
    uint32_t now = millis();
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
  if (present) { wr(0x6B, 0x00); wr(0x1C, 0x10); wr(0x1A, 0x03); }   // wake up, +/-8 g, smooth out vibration
  xSemaphoreGive(bus);
  if (present) xTaskCreatePinnedToCore(task, "fall", 3072, nullptr, 1, nullptr, 0);
  return present;
}

}  // namespace motion
