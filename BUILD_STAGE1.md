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
   3. Open **Tools → Board → Boards Manager**, search **esp32**, and install **"esp32" by Espressif Systems** (version **4.x**; the HALO code was compile-checked with 4.0.0).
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
3. **Screen:** the code works with both the **0.96"** and the tiny **0.49"** OLED, with no editing. It starts set for the 0.96". For the 0.49", turn on **Settings → Vision → Small display** in the iPhone page once you're connected; the glasses remember it.
4. In the **Tools** menu, set:
   - **Board:** XIAO_ESP32S3
   - **PSRAM:** **OPI PSRAM** (the camera won't start without this)
   - **Port:** the one that appears when you plug the board in
5. Click **Upload** (→).
   - If the upload fails, hold the **B** (boot) button on the XIAO, tap **R** (reset), release B, and try again.
6. The OLED should show **"HALO waiting for phone..."**

---

## 4b. Using an ESP32-CAM instead of the XIAO

The same `halo_stage1` code runs on an ESP32-CAM (AI Thinker type, e.g. Meshnology). It finds out which board it's on by itself, so there's nothing to edit.

**What works:** camera, display, tap and hold, sharp frames for reading text, fall detection and auto sleep (with the motion sensor).
**What doesn't:** iPhone notifications on the display (the older chip's Bluetooth can't do them), and Stage 1b voice (the ESP32-CAM has no microphone).

**You need:** the ESP32-CAM, its USB board (the small "ESP32-CAM-MB" it usually comes with) and a USB **data** cable that fits the MB board. Many MB boards use **micro-USB**, not USB-C.

### Upload the code (ESP32-CAM sitting on the MB board)

1. Leave the **microSD slot empty**: the display uses its pins.
2. Push the ESP32-CAM into the MB board (camera facing up, the pin labels matching), and plug the MB into your Mac.
3. Open `firmware/halo_stage1/halo_stage1.ino`. In **Tools**, set **Board: AI Thinker ESP32-CAM** and the **Port** that appears.
4. Click **Upload**. If it says *"Failed to connect"*: hold the **IO0** button on the MB board, press and release **RST** on the ESP32-CAM, release IO0, and click Upload again.
5. When it says *"Hard resetting"*, press **RST** once.

### Wire it (ESP32-CAM in the breadboard)

The MB board covers the pins, so for wiring, move the ESP32-CAM into the breadboard **across the middle gap**, and power it from the MB with four jumper wires:

| From | To (ESP32-CAM pin) |
|---|---|
| MB socket **5V** | **5V** |
| MB socket **GND** | **GND** |
| MB socket **U0T** | **U0T** (only for messages in the Serial Monitor) |
| MB socket **U0R** | **U0R** (same) |
| OLED **VCC** | **3V3** |
| OLED **GND** | **GND** |
| OLED **SDA** | **IO14** |
| OLED **SCL** | **IO15** |
| Touch pad **VCC** | **3V3** |
| Touch pad **GND** | **GND** |
| Touch pad **I/O** | **IO13** |

- Feed the ESP32-CAM **5V** on its 5V pin. Its 3V3 pin then powers the OLED and touch pad.
- The camera and Bluetooth together draw a lot of current. If it keeps restarting (*"Brownout detector was triggered"* in the Serial Monitor), plug the MB straight into the Mac, not into a hub.
- To upload new code later, move the ESP32-CAM back onto the MB board.

The bright white flash LED stays off: the code turns it off at start-up.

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

# Stage 1b: voice, speaker and battery

Do this once Stage 1 works: the camera feeds your iPhone and text appears on the OLED.

**What you get**
- **Hold the touch pad and talk** (up to 8 seconds). The XIAO's built-in mic sends your voice to the iPhone, which turns it into text **on the phone** and asks Claude. Your voice isn't uploaded; only the text of your question goes to Claude.
- **Tap** still asks "What am I looking at?"
- **Answers are spoken** through the bone-conduction speaker. The volume is capped in code, and you can switch it off in Settings.
- **Battery power**, so there's no USB cable.

**Board code:** [`firmware/halo_stage1b/halo_stage1b.ino`](firmware/halo_stage1b/halo_stage1b.ino)

## 7. Install two more libraries

1. In Arduino IDE → **Tools → Manage Libraries**, install **ESP8266Audio** by Earle F. Philhower, III.
2. **ESP8266SAM** isn't in the Library Manager, so install it from GitHub:
   1. Go to https://github.com/earlephilhower/ESP8266SAM and click **Code → Download ZIP**.
   2. In Arduino IDE: **Sketch → Include Library → Add .ZIP Library...** and pick the downloaded ZIP.

Both libraries work on the ESP32, despite their names.

**Keep `build_opt.h` next to the sketch.** The `halo_stage1b` folder contains a small file called `build_opt.h`. It tells the compiler to use an older C standard, which ESP8266SAM needs to compile. Don't delete it or move the `.ino` file out of that folder. SAM is a small speech synthesizer that runs on the board itself. It sounds robotic, like an old computer voice. A natural voice comes later with the iPhone app.

## 8. Wire the amp and speaker

| From (MAX98357A) | To |
|---|---|
| **VIN** | XIAO **3V3** |
| **GND** | XIAO **GND** |
| **BCLK** | XIAO **D2** |
| **LRC** | XIAO **D3** |
| **DIN** | XIAO **D6** |
| **GAIN** | the amp's own **VIN** pin (6 dB instead of the default 9 dB: quieter, better for privacy) |
| **SD** | leave unconnected |
| Speaker **+** / **−** | the bone-conduction transducer's two wires |

```
   XIAO                MAX98357A              transducer
   3V3 ─────────────── VIN ──┐
   GND ─────────────── GND   │
   D2  ─────────────── BCLK  │
   D3  ─────────────── LRC   │
   D6  ─────────────── DIN   │
                       GAIN ─┘ (to VIN = quieter)
                       +  ───────────────── wire 1
                       −  ───────────────── wire 2
```

- The mic is already built into the XIAO Sense camera board, so there's nothing to wire for it.
- Running the amp from **3V3** instead of 5V also keeps it quieter, which is what you want for privacy.
- To change the volume in code, edit `SPEAKER_VOLUME` (0.0–1.0, default 0.35) near the top of the file.

## 9. Add the battery

**Be careful with LiPo cells:**
- Never short the wires together.
- Never puncture or bend the cell.
- Don't charge it unattended.
- Stop using it if it swells.

The XIAO ESP32S3 charges a single-cell LiPo through USB-C and switches to it when you unplug.

1. Find the **BAT+** and **BAT−** pads on the **underside** of the XIAO (marked + and −).
2. Cut the battery's plug off **one wire at a time**, so the two wires never touch. Strip about 2 mm of each.
3. Tin each pad with a little solder. Solder **red to +** and **black to −**.
   - **Double-check the polarity before you solder.** Many cheap batteries use red for + but not all; check the label.
4. Cover any bare metal with heat-shrink or tape.
5. Plug in USB-C to charge. The XIAO's small charge light comes on while it's charging.

## 10. Upload and test

1. Open `firmware/halo_stage1b/halo_stage1b.ino`, pick your screen at the top, and upload with the same Tools settings as before (**PSRAM: OPI PSRAM**).
2. On the iPhone, open the page in Bluefy.
   - The first time, go to **Settings → Download voice model** (about 40 MB, downloaded once). Do it on Wi-Fi.
3. Tap **Connect glasses**.
4. **Hold** the touch pad, say "What time is it?", then let go. The OLED shows "Listening...", then "Thinking...", then the answer, and the speaker says it.
5. **Tap** the pad to ask what it sees.

**No board yet?** Use the page's **Hold to talk (phone mic)** button to try voice with your iPhone's own mic.

| Problem | Fix |
|---|---|
| Upload error about `AudioOutput.h` or `ESP8266SAM.h` | Install both libraries from step 7. |
| Error `conflicting types for 'SAMMain'` | `build_opt.h` is missing from the `halo_stage1b` folder. Put it back (it holds one line: `-std=gnu17`). |
| No sound | Check BCLK→D2, LRC→D3, DIN→D6, and the transducer wires on + and −. Raise `SPEAKER_VOLUME` a little. |
| "Didn't catch that" every time | Speak close to the XIAO. Raise `MIC_GAIN` from 4 to 6 in the code. |
| Voice model won't download | Use Wi-Fi, keep the page open until it says "Voice ready", then try again. |
| Board resets when it speaks | The battery is low or the USB cable is weak. Charge it, or try another cable. |

## 11. Add the two arm buttons and the sun shade

On the finished glasses there is a small button on the top edge of each arm:

- **Right button: HUD + AI off.** The display, camera and mic switch off and HALO is a normal pair of glasses. Press again to turn everything back on. The phone app shows **Plain glasses mode**.
- **Left button: sun shade.** Darkens the lenses. Press again to clear them. It works in both modes.

For the prototype you need three extra small parts:

| Part | What to search for | Notes |
|---|---|---|
| 2× push buttons | "6x6 mm tactile push button" on Amazon | Any small 2- or 4-pin button works. |
| Liquid-crystal light valve | "Small Liquid Crystal Light Valve" on adafruit.com, or "LC shutter glass" | Clear with no power, dark with power. It's about 3 cm wide, so in the prototype it covers one eye. The finished glasses use a dimming film laminated into both lenses. |

**Wiring**

| From | To |
|---|---|
| Right button, one leg | XIAO **D0** |
| Right button, other leg | XIAO **GND** |
| Left button, one leg | XIAO **D7** |
| Left button, other leg | XIAO **GND** |
| Light valve, wire 1 | XIAO **D8** |
| Light valve, wire 2 | XIAO **D9** |

```
   XIAO
   D0  ──── [right button] ──── GND
   D7  ──── [left button]  ──── GND
   D8  ──── light valve wire 1
   D9  ──── light valve wire 2
```

- No resistors are needed: the board's built-in pull-ups are turned on in the code.
- The light valve is driven with AC from D8 and D9 taking turns (100 times a second). Liquid crystal is slowly damaged by plain DC, so don't wire it to 3V3 and GND directly.
- **Leave the microSD slot on the camera board empty.** It shares D8 and D9.
- With 4-pin buttons, use two pins on **opposite corners**, so the button actually switches.

**Test it**

1. Upload `halo_stage1b` again (the buttons are built into it).
2. Press the **left** button: the light valve goes dark. Press again: clear.
3. Connect the phone, then press the **right** button. The OLED says "HUD off" and goes dark, and the app shows **Plain glasses mode**. Press again: "HALO on" and the camera feed comes back.

## 12. iPhone notifications on the glasses

No extra parts. The latest firmware (both `halo_stage1` and `halo_stage1b`) can show your iPhone's notifications on the display.

1. Upload the latest firmware (section 4 or 10). The sketch folder now has a second file, `halo_ancs.h`. Keep it next to the `.ino`.
2. Connect from the HALO app (or HALO Link). After a couple of seconds the iPhone asks **"Bluetooth Pairing Request: HALO"**. Tap **Pair**.
3. It then asks **"Allow HALO to receive your notifications?"**. Tap **Allow**.
4. Send yourself a message. It shows on the glasses for 6 seconds, as `Messages: Sam` with the text below it.

- Pick which apps can notify in iPhone **Settings → Notifications**, as usual.
- Turn it off in the HALO app's **Settings → iPhone notifications**, or stop sharing in iPhone **Settings → Bluetooth → ⓘ next to HALO → Share System Notifications**.
- If the pairing pop-up never appears: iPhone **Settings → Bluetooth → ⓘ next to HALO → Forget This Device**, then connect again.
- Emoji and other special characters are left out, because the display font only has plain letters.
## 13. Add the motion sensor (fall detection and auto sleep)

One small, cheap part: an **MPU-6050 motion sensor board ("GY-521")**, about £3 / $4. Search Amazon for "GY-521 MPU-6050".

It shares the display's two data wires, so it needs no new pins:

| GY-521 pin | Connect to |
|---|---|
| VCC | 3V3 |
| GND | GND |
| SDA | D4 (same wire as the display's SDA) |
| SCL | D5 (same wire as the display's SCL) |
| AD0, INT, XDA, XCL | leave unconnected |

```
 XIAO D4 ──┬── OLED SDA        XIAO D5 ──┬── OLED SCL
           └── GY-521 SDA                └── GY-521 SCL
```

1. Solder the four wires. Where two wires meet one pin, twist them together first, or run a short wire from the display's pad to the sensor.
2. Upload the latest firmware. The sketch folder has a file called `halo_motion.h`. Keep it next to the `.ino`.
3. Open **Tools → Serial Monitor** at 115200. It should say **"Fall detection on"**. If it says "No motion sensor", check the four wires.
4. Test: hold the glasses over a bed or sofa cushion and drop them onto it. After about 3 seconds the display shows **"FALL?"** and the phone starts its countdown. Tap the touch pad to cancel.

- Taking the glasses off and dropping them on a table looks like a fall too. That's why there's a 30-second window to tap "I'm OK".
- Fall detection keeps working in plain-glasses mode (right arm button), and it shows even when the HUD is off.
- **Auto sleep** uses the same sensor. Put the glasses down on a table: after 45 seconds the display shows "zz sleeping" and goes dark, and the camera turns off. Pick them up and they wake within a second. On your head they never fall asleep, because a head is never perfectly still.
- In the finished product, the motion sensor is a tiny chip on the main board instead of a separate board.
## Using an ESP32-S3 camera board instead of the XIAO

Stage 1 (`halo_stage1`) also runs on the generic ESP32-S3 camera board: 16 MB flash, 8 MB PSRAM, a **GC2145** camera, and a CH340 USB chip. Stage 1b needs the XIAO's built-in mic, so it is XIAO-only for now.

1. Open `firmware/halo_stage1/halo_stage1.ino`. There's nothing to edit: the code picks this board's pins when you choose the board below.
2. In **Tools**, set **Board:** ESP32S3 Dev Module, **PSRAM:** OPI PSRAM, **Flash Size:** 16MB, and **Partition Scheme:** 16M Flash (3MB APP/9.9MB FATFS). Then upload.
3. Wire the display and touch pad:

| From | To |
|---|---|
| OLED **SDA** | the pin printed **IO1** |
| OLED **SCL** | the pin printed **IO2** (on this board it is really GPIO20; the firmware knows) |
| Touch pad **I/O** | **GPIO4** |
| VCC / GND | **3V3** / **GND** |

The motion sensor (section 13) goes on the same two pins as the display.

If the display stays blank, the firmware searches the board's other free pins for it at startup and every 10 seconds, and uses the pins where it finds it. This board's printed labels don't always match the chip: the pin printed IO2 is really GPIO20.

- Don't use GPIO 5, 14, 15, 17, 18, 21, 38–42, 45, 47 or 48. The camera uses them.
- Don't use GPIO 10–13 either. They're held high on the board, probably by the microSD slot.
- The GC2145 can't make JPEGs, so the board compresses each frame itself. The firmware detects this automatically.
- The live picture is the camera's full view shrunk to 400×300, at about 6 frames a second. The camera driver crops smaller sizes to the middle of the view, so the firmware always captures 800×600 and shrinks it itself.
- A sharp 800×600 frame takes about 1 second.
- This board's camera pinout isn't published anywhere. It was worked out by probing; the map is in the code comments.

**If the picture looks blurry or foggy** (this is the lens, not the code):

1. Check for a clear **protective film on the lens**. Many camera modules ship with one. Peel it off with a fingernail.
2. Many of these lenses **screw in to focus**. With the live view running, turn the lens barrel gently, a few degrees at a time, until edges look sharp at the distance you care about (about 1–2 m for glasses). If it won't turn, there may be a drop of glue holding it; leave it.
3. Wipe the lens with a clean microfibre cloth.

Dark, rounded corners in the picture are normal for this module: its lens is slightly too small for the sensor.

## Live picture: fast or detailed

In the iPhone page (Bluefy) go to **Settings → Vision → Detailed live picture**:

| Setting | ESP32-S3 camera board | XIAO / ESP32-CAM | Frames per second over Bluetooth |
|---|---|---|---|
| Off (fast) | 400×300 | 320×240 | about 6 |
| On (detailed) | 800×600 | 480×320 | about 2 |

Sharp frames for reading text are always 800×600, whichever you pick.

## Live video over Wi-Fi

Bluetooth carries a few small frames a second at most. Over Wi-Fi the glasses stream continuously; Bluetooth stays on for everything else.

1. Plug the glasses into a computer by USB and run `pip install pyserial`, then `python tools/halo_wifi.py`.
2. Type your Wi-Fi name and password. The password isn't shown or stored on the computer; it's saved on the glasses.
   - The ESP32 only uses **2.4 GHz** Wi-Fi. For an iPhone Personal Hotspot, turn on **Maximize Compatibility**.
3. The tool prints an address like `http://halo.local/?key=...`. Open it on your phone, on the same Wi-Fi. It shows the live video with **Fast** / **Detailed** buttons.

- The key in the address keeps other people on the same Wi-Fi from watching. Keep it private. `python tools/halo_wifi.py --new-key` makes a new one.
- `--status` shows the address again; `--forget` takes HALO off Wi-Fi.
- Video is never recorded or stored.
- With the GC2145 camera, Wi-Fi gives about 6–7 frames a second: the board has to compress every frame itself. A camera with built-in JPEG (OV2640, OV5640) is much faster.

## Test from a computer (no phone needed)

`tools/halo_test.py` talks to the board over Bluetooth the same way the phone does. It works on any board and any computer with Bluetooth (Windows, Mac or Linux).

1. Install Python, then run `pip install bleak` once.
2. Close Bluefy or the HALO app. The board talks to one device at a time.
3. From the repo folder, run:

| Command | What it tests |
|---|---|
| `python tools/halo_test.py` | Camera and Bluetooth: grabs 3 live frames into `halo-frames/` |
| `python tools/halo_test.py --sharp` | Also grabs one sharp 800×600 frame |
| `python tools/halo_test.py --text "Hello"` | The display: the text appears on the OLED |
| `python tools/halo_test.py --listen 20` | The touch pad: prints each tap or hold for 20 seconds (and falls or sleep, with the motion sensor) |
| `python tools/halo_test.py --stream 10` | Video speed: frames per second for 10 seconds. Add `--size 2` for the detailed live picture |

It prints **PASS** when every frame arrives complete. Open the JPEGs in `halo-frames/` to check the picture. A few seconds after connecting, the board asks the computer to pair, because it's looking for iPhone notifications. You can ignore that.

## Next: Stage 2

- **Ready:** the native **iPhone app** with Apple's on-device AI, a natural voice and auto-reconnect. Setup steps: [ios/README.md](ios/README.md)
- Then Stage 3: the display optics test rig.
