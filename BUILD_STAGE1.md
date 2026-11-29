# HALO Stage 1: bench prototype

By the end of this stage you'll have:
- the board's camera seeing objects,
- your iPhone recognizing them and asking Claude,
- the answers appearing on the tiny display,
- tap-to-ask on the touch pad.

Everything sits on a breadboard on your desk.

**Files**
- Board code: [`firmware/halo_stage1/halo_stage1.ino`](firmware/halo_stage1/halo_stage1.ino)
- iPhone page: https://hamzahkhalid1.github.io/halo-glasses/link.html (open it in **Bluefy**)

---

## 1. Before the parts arrive

You can do all of this now.

1. **Mac: install the Arduino IDE** from https://www.arduino.cc/en/software
2. **Mac: add the ESP32 boards.**
   1. Open Arduino IDE → **Settings**.
   2. In **Additional boards manager URLs**, paste:
      `https://espressif.github.io/arduino-esp32/package_esp32_index.json`
   3. Open **Tools → Board → Boards Manager**, search **esp32**, and install **"esp32" by Espressif Systems** (version 3.x).
3. **Mac: install the display library.** Open **Tools → Manage Libraries**, search **U8g2**, and install **"U8g2" by oliver**.
4. **iPhone: install Bluefy** from the App Store (free).
5. **iPhone: test the page now, without the board.**
   1. Open the iPhone page in Bluefy and tap **Test with phone camera**.
   2. Point the camera at a cup or bottle. The box under "Glasses display" shows exactly what the tiny screen will show.
   3. Optional: add your Claude API key under **Settings**, then type a question.

---

## 2. Solder the headers

The XIAO and the OLED may come with loose pin headers. Solder them on so the boards plug into the breadboard.

- Keep the iron on each joint for 2–3 seconds, so the solder flows into a small shiny cone.
- Don't solder anything to the little camera board on the XIAO Sense. It clicks onto the XIAO with a connector.
- Make sure the **camera board and antenna are attached** to the XIAO Sense. The camera board uses the small B2B connector; the antenna is a U.FL snap-on.

---

## 3. Wiring

Plug the XIAO, the OLED and the touch pad into the breadboard, then connect:

| From | To (XIAO pin) | Wire color (suggested) |
|---|---|---|
| OLED **VCC** | **3V3** | red |
| OLED **GND** | **GND** | black |
| OLED **SDA** | **D4** | blue |
| OLED **SCL** | **D5** | yellow |
| Touch pad **VCC** | **3V3** | red |
| Touch pad **GND** | **GND** | black |
| Touch pad **I/O** (or OUT / SIG) | **D1** | green |

```
              XIAO ESP32S3 Sense (USB-C at the top)
                     ┌──────[USB-C]──────┐
              D0  ── │ 1               14│ ── 5V
   touch I/O  D1  ── │ 2               13│ ── GND ── OLED GND, touch GND
              D2  ── │ 3               12│ ── 3V3 ── OLED VCC, touch VCC
              D3  ── │ 4               11│ ── D10
   OLED SDA   D4  ── │ 5               10│ ── D9
   OLED SCL   D5  ── │ 6                9│ ── D8
              D6  ── │ 7                8│ ── D7
                     └───────────────────┘
```

**Important:**
- Use **3V3**, never 5V, for the OLED and the touch pad.
- Some OLEDs order their pins as GND-VCC-SCL-SDA and others as VCC-GND-SCL-SDA. **Read the labels on your board.**
- Leave the speaker amp and battery off for now. They come in the next step.

---

## 4. Upload the board code

1. Plug the XIAO into your Mac with the **USB-C data cable**.
2. Open `firmware/halo_stage1/halo_stage1.ino` in the Arduino IDE.
3. **Pick your screen** at the top of the file. Keep `#define SCREEN_049` for the 0.49" display, or switch to `SCREEN_096` for the 0.96" one.
4. In the **Tools** menu, set:
   - **Board:** XIAO_ESP32S3
   - **PSRAM:** **OPI PSRAM** (the camera won't start without this)
   - **Port:** the one that appears when you plug the board in
5. Click **Upload** (→).
   - If the upload fails, hold the **B** (boot) button on the XIAO, tap **R** (reset), release B, and try again.
6. The OLED should show **"HALO waiting for phone..."**

---

## 5. Connect your iPhone

1. Open https://hamzahkhalid1.github.io/halo-glasses/link.html in **Bluefy**.
2. Tap **Connect glasses**, then choose **HALO** from the list.
3. Point the XIAO's camera at a cup, bottle, phone or person. The iPhone shows boxes around what it sees, and the tiny OLED lists them.
4. **Tap the touch pad.** HALO answers "What am I looking at?" on the OLED. Add your Claude API key in Settings for full answers.
5. **Hold the touch pad** to show the last answer again.

Expect about **1–3 frames per second**. That's the Bluetooth limit, and it's enough for recognizing objects.

---

## 6. If something doesn't work

| Problem | Fix |
|---|---|
| OLED stays blank | Check VCC/GND aren't swapped, and SDA→D4, SCL→D5. Make sure the right `SCREEN_` line is selected. |
| OLED says "Camera error" | Tools → PSRAM must be **OPI PSRAM**. Re-seat the camera board on the XIAO. |
| HALO doesn't appear in Bluefy | Check the OLED says "waiting for phone". Turn iPhone Bluetooth off and on. Re-upload the code. |
| Connected, but no picture | Wait 3 seconds (it retries). Move closer to the board. Make sure the antenna is attached. |
| Tap does nothing | Check the touch pad's I/O wire goes to D1, and that its small LED lights when touched. |
| "AI error" | Check the API key in Settings, and that the phone has internet. |

---

## Next: Stage 1b

- Voice questions from the XIAO's built-in mic
- Audio through the MAX98357A amp and the bone-conduction speaker
- Running on the LiPo battery
