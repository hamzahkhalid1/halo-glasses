# HALO Smart Glasses: Hardware Build Plan

A DIY pair of AR glasses with **object detection** and a **voice assistant**. They run the same software as `hud.html`.

---

## 1. How it works

```
 [Camera] ──┐                         ┌──> [Micro-display + prism] ──> your eye
 [Mic]    ──┼──> [Compute on frame] ──┤
 [IMU]    ──┘      (Pi Zero 2 W)      └──> [Bone-conduction / tiny speaker]
                        │
                   Wi-Fi to phone hotspot ──> Claude API (voice answers)
```

The glasses capture video and audio, detect objects on the device, send voice questions to an AI, and draw the results on a tiny transparent display in front of one eye.

---

## 2. Two build paths

| | **Path A: Tethered (start here)** | **Path B: Standalone** |
|---|---|---|
| Idea | Glasses carry only the display, camera and mic. A phone or laptop in your pocket does the compute. | Everything is on the frame. |
| Compute | Phone/laptop running `hud.html` | Raspberry Pi Zero 2 W or Radxa Zero 3W |
| Difficulty | ★★☆ | ★★★★ |
| Cost | ~$60–120 | ~$120–200 |
| Weight on face | Light | Heavier, needs balancing |

**Recommendation:** build Path A first, then move the compute onto the frame.

---

## 3. Parts list (Path B, full standalone)

| Part | Suggested item | Approx. cost |
|---|---|---|
| Compute | Raspberry Pi Zero 2 W (or Radxa Zero 3W for more AI speed) | $15–30 |
| Display | 0.39"–0.49" micro-OLED (SSD1306 128×64 for the easy option, or a Sony ECX micro-OLED for high-res) | $8–60 |
| Optics | 25×25 mm 50/50 beam-splitter prism or acrylic combiner + a short-focus lens (~25–30 mm FL) | $10–20 |
| Camera | Raspberry Pi Camera Module 3 (wide) or Zero spy cam | $15–35 |
| Mic | I2S MEMS mic (INMP441) | $3–5 |
| Audio out | Bone-conduction transducer + PAM8302 amp, or a tiny 8Ω speaker | $5–12 |
| IMU (head tracking) | MPU-6050 / BNO085 | $3–20 |
| Battery | 3.7 V 1000–2000 mAh LiPo (on the back of the head strap or temple) | $8–12 |
| Power | LiPo charger + 5 V boost (e.g. Adafruit PowerBoost 1000C) | $10–20 |
| Frame | 3D-printed frame (design in Fusion 360 / Onshape) or modified safety glasses | $5–15 |
| Misc | Thin silicone wire, button, heat-shrink, M2 screws | $10 |

**Total:** about $120–200

---

## 4. Optics: the hard part

You can't focus on a screen 2 cm from your eye. The fix:

1. Point the **micro-display** sideways, mounted along the temple.
2. Put a **lens** in front of it so the image looks like it's about 1–2 m away (place the display at the lens's focal length).
3. Put a **50/50 beam-splitter** at 45° in front of the eye. You see the world through it and the display reflected in it.

Tips:
- Mirror the image in software, because the beam-splitter flips it.
- Use black backgrounds. On OLED, black pixels are transparent, so only the cyan HUD elements show up.
- Make the display mount adjustable at first and dial in the focus by hand.

---

## 5. Wiring (Pi Zero 2 W)

| Device | Pi pins |
|---|---|
| SSD1306 OLED (I2C) | SDA→GPIO2, SCL→GPIO3, 3V3, GND |
| INMP441 mic (I2S) | SCK→GPIO18, WS→GPIO19, SD→GPIO20, L/R→GND, 3V3, GND |
| MPU-6050 (I2C, shared bus) | SDA→GPIO2, SCL→GPIO3 |
| Amp (PAM8302) | Audio PWM on GPIO12/13 or a USB audio dongle |
| Push-to-talk button | GPIO17 → GND (internal pull-up) |
| Camera | CSI ribbon (Zero-size cable) |

For a high-res micro-OLED, use an HDMI/MIPI driver board instead of I2C.

---

## 6. Software stack on the glasses

| Feature | Tool |
|---|---|
| OS | Raspberry Pi OS Lite (64-bit) |
| Object detection | TensorFlow Lite + an SSD MobileNet / YOLO-nano model (same COCO classes as the demo), ~5–10 fps on a Zero 2 W |
| Wake word | openWakeWord or Porcupine ("Halo") |
| Speech-to-text | Vosk (offline) or whisper.cpp `tiny` |
| AI brain | Claude API over Wi-Fi (same prompt as `hud.html`) |
| Text-to-speech | Piper TTS (offline, fast) |
| HUD rendering | Pillow → SSD1306 via `luma.oled`, or reuse `hud.html` in a kiosk browser on a high-res display |

The simplest route: run `hud.html` in Chromium kiosk mode on the Pi with a high-res micro-display. The code you have now becomes the glasses' software.

---

## 7. Using them outside

The 3D model (`glasses-model.html`) is designed for outdoor use. Here's what changes once you leave the house:

| Problem outside | Fix |
|---|---|
| **No Wi-Fi** | The glasses join your **phone's hotspot**. Use about 1–5 MB per hour of AI questions; the video never leaves the glasses. |
| **AI needs a key, not a login** | The glasses run unattended, so they use an **Anthropic API key** stored on the Pi. A claude.ai login only works in a browser you're signed in to. |
| **No signal at all** | Detection (TFLite), wake word, speech-to-text (Vosk) and voice output (Piper) all run **offline**. Only the AI answers need data; HALO says "offline" and still tells you what it sees. |
| **Sunlight washes out the HUD** | 1) Use a **high-brightness micro-OLED**, not a basic SSD1306. 2) Use **photochromic lenses** that darken in sun. 3) Add the **clip-on smoked shade**. 4) Put a small black hood over the prism. 5) In the software, switch to a bold "outdoor mode" with thicker text and only a few elements. |
| **Wind and traffic noise** | Use **2 mics** with noise suppression (e.g. the RNNoise filter), and a **push-to-talk button** instead of relying on the wake word. |
| **You need to hear traffic** | Use **bone-conduction** audio so your ears stay open. |
| **Battery life** | Two ~600 mAh cells give an estimated 1.5–2.5 h of mixed use. Carry a small USB-C power bank with a cable to the temple for long days. Pause detection when you're not looking at the HUD. |
| **Rain and sweat** | Coat the boards with conformal coating, seal the pods, and put a gasket on the USB-C port. Splash-resistant only, not waterproof. |
| **Heat in the sun** | The compute pod sits on the outside of the temple, away from your skin. Lower the detection fps when it gets hot (check `vcgencmd measure_temp`). |
| **Privacy in public** | A hardware **privacy LED** lights whenever the camera is on. Don't record people, and don't add face recognition. |

### Keeping the display and speaker private

**So people can't see your display**

| Fix | How |
|---|---|
| Stop light escaping forward | Put a **linear polarizing film** on the outside of the combiner, rotated 90° to the display's polarization. Your eye still sees the reflected image, but light passing straight through toward the front is blocked. Most micro-OLEDs aren't polarized, so add a polarizer over the display too. |
| Tinted outer lens | The photochromic / smoked front lens cuts what little light still leaks out. |
| Brightness | Keep brightness only as high as you need. Auto-brightness from a light sensor (e.g. BH1750) lowers it in the shade, which is where a glow is most visible. |
| Small, high HUD | Draw the HUD in the top part of the combiner only, so any leak is a small spot, not a lens-sized glow. |
| Hood | A thin black shroud around the projector and the edge of the combiner stops side glare. |

**So people can't hear HALO's replies**

| Fix | How |
|---|---|
| Bone conduction | It sends sound through your skull, not the air. Use small, **low-leak** transducers with a soft pad pressed against the head in front of the ear. Most leakage comes from the transducer buzzing in open air. |
| Volume limit | Cap the amp gain (resistor on the PAM8302, or a software limit). Leakage only becomes noticeable at high volume. |
| Auto-volume | Measure background noise with the mics and raise the volume only on loud streets, where nobody can hear the leak anyway. |
| Silent mode | In quiet places, replies are **text only** on the HUD, with a short vibration from a tiny coin vibration motor (~$1) to tell you a reply arrived. |
| Earbud option | For full privacy, pair Bluetooth earbuds and send audio there instead. |

**Testing it now on your phone:** turn on **Privacy mode** in the HUD's ⚙ settings. It gives silent replies (vibration instead of speech), a dimmed screen, and replies that clear after 8 seconds. A privacy screen protector also stops people beside you from reading your phone.

### Testing outdoors before the hardware exists
Run the demo on your **phone** (Path A). The phone's back camera stands in for the glasses' camera:
1. Host `hud.html` over **HTTPS**, because phones only allow camera access on secure pages. GitHub Pages or Netlify (both free) work, or publish it as a Claude artifact.
2. Open it on your phone, add your API key under ⚙, and walk around.

### Safety outside
Never use the HUD while **driving or cycling**. Keep the display small and toward the top of your view so it never blocks the path in front of you. Look away from it when crossing roads.

---

## 8. Build milestones

1. **Now:** run `hud.html` on your laptop with the webcam. ✅
2. **Week 1:** get the Pi Zero 2 W working with the camera, run TFLite detection, and print labels to the terminal.
3. **Week 2:** drive the OLED and draw text and boxes on it.
4. **Week 3:** build the optics test rig on a breadboard (display + lens + beam-splitter) and get a readable floating image.
5. **Week 4:** add voice: mic → STT → Claude → TTS on a push-to-talk button.
6. **Week 5+:** design and 3D-print the frame, sort out battery placement, balance the weight, and handle heat.

---

## 9. Safety

- Use LiPo cells with a protection circuit, keep them off your skin, and never charge them unattended.
- The Pi Zero runs warm, so keep it off your temple and add a small heatsink.
- Keep display brightness low and take breaks, because a monocular display causes eye strain.
- Don't wear them while driving.
- Don't record or identify people without their consent. The demo detects objects only, on purpose.
