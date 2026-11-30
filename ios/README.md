# HALO for iPhone (Stage 2)

A native iPhone app for the HALO glasses. It replaces the HALO Link web page and Bluefy.

- **Answers with Apple's on-device AI** (Apple Intelligence): free, private, no API key and no download inside the app.
- **Instant built-in answers** for everyday questions (time, what's in view, counting, what you saw earlier, maths). These work on any iPhone.
- **Sees with Apple's Vision framework**: people, cats and dogs get boxes; everything else gets a label.
- **Speech to text on the phone**, using the glasses mic or the iPhone mic.
- **Natural voice** through the iPhone or earbuds, or the robot voice on the glasses speaker.
- **Reads text, translates it, names colours, and gives calories and macros for food**, with no download.
- **Hand signs:** 👍 read text, ✌️ translate, 👉 "what's that?", ✋ stop.
- **Plants, landmarks and dog breeds** with free optional recognition packs (downloaded once inside the app, then offline).
- **Traffic warnings:** buzzes, flashes and speaks when a car or bike is coming towards you.
- **Turn-by-turn directions** from Apple Maps on the glasses (free).
- **iPhone notifications** (messages, calls, alerts) on the glasses display.
- **Teleprompter:** your notes scroll on the glasses at your speaking speed.
- **Fall detection** (with a small motion sensor on the glasses): countdown, alarm and one-tap call to your emergency contact.
- **Allergy alert:** reads an ingredients label and warns you about your allergens.
- **Meeting notes:** a summary of key points, decisions and action items. Nothing is recorded.
- **Quick capture:** "Note: ...", "Remind me to ..." and "Add ... to my shopping list" go straight into Apple Reminders.
- **Watch list alerts** with a buzz, **memory** of what you've seen, a **glasses display mirror**, and **auto-reconnect**.
- The same futuristic HUD look as HALO Link.

It works with both glasses firmwares: `halo_stage1` (camera, display, touch) and `halo_stage1b` (adds voice and speaker).

---

## What you need

| | |
|---|---|
| Mac | **Xcode 26** or newer (free, Mac App Store) |
| iPhone | **iOS 26** or newer |
| For AI answers | An iPhone that supports **Apple Intelligence** (iPhone 15 Pro / Pro Max, iPhone 16 or newer), with Apple Intelligence turned on. On other iPhones the app still works, with built-in answers only. |
| Apple ID | A free one works. Apps installed with a free ID stop opening after 7 days; just press Run in Xcode again. A paid developer account ($99/year) removes that limit. |

---

## 1. Get the code and open it

1. Go to https://github.com/hamzahkhalid1/halo-glasses
2. Click **Code → Download ZIP** and unzip it.
3. Open the `ios` folder and double-click **`HALO.xcodeproj`**. Xcode opens with everything already set up: all the files, iOS 26, the privacy messages and the background modes.

## 2. Pick your Apple ID (one click)

1. Click the blue **HALO** at the top of the left sidebar, then the **HALO** target, then **Signing & Capabilities**.
2. Next to **Team**, choose your Apple ID. If it isn't listed, add it in Xcode → Settings → Accounts.

That's all the setup. The project is checked by a build on GitHub's Macs every time the code changes, so it should compile with no errors.

## 3. Run it on your iPhone

1. Plug your iPhone into the Mac and unlock it. Tap **Trust** if asked.
2. On the iPhone, turn on **Settings → Privacy & Security → Developer Mode**. The iPhone restarts. The option appears after the first time you connect it to Xcode.
3. At the top of Xcode, pick your iPhone as the run destination and press **Run ▶**.
4. The first time, the iPhone may block the app. Go to **Settings → General → VPN & Device Management**, tap your Apple ID, and choose **Trust**. Then press Run again.
5. Allow Bluetooth, the microphone and speech recognition when the app asks.

## 4. Turn on Apple Intelligence

On the iPhone: **Settings → Apple Intelligence & Siri** → turn it on. It downloads its model in the background, which can take a while. The app's **Settings** tab shows when it's ready; tap **Check again** to refresh.

## 5. Optional: recognition packs and translation

In the app's **Settings** tab:

- **Recognition packs:** tap **Get** next to the ones you want. Use Wi-Fi and keep the app open while they download. They come from Hugging Face (CrossPrism, Apache-2.0) and Apple, and run fully on the iPhone afterwards.

  | Pack | Size | |
  |---|---|---|
  | Traffic & objects | 34 MB | boxes for cars, bikes, buses and 80 everyday things; needed for traffic warnings |
  | Dog breeds | 25 MB | 120 breeds, and extra foods for calories |
  | Vision base | 211 MB | needed by plants and landmarks, downloads with them |
  | Plants & flowers | 22 MB | 16,800 species |
  | Landmarks (Europe, North America, Asia, South America, Africa, Oceania) | 2–76 MB each | get the regions you visit |

- **Translation:** pick the language to translate into, then download the languages you expect to read. Without a download, Apple Intelligence translates instead.
- **Calories** are typical values for one normal serving, so treat them as estimates.
- For sharper text reading, upload the latest glasses firmware (it adds the 800x600 snapshot). Older firmware still works, just less sharp.

## 6. Use it

- **Live tab:** tap **Connect glasses**. The ring spins while it links, the camera feed appears, and a scan line sweeps once.
- **Glasses touch pad:**
  - **Tap:** "What am I looking at?"
  - **Hold and talk:** ask anything (Stage 1b firmware).
- **Arm buttons** (see BUILD_STAGE1.md section 11):
  - **Right:** HUD + AI off, so HALO is plain glasses. The app shows **Plain glasses mode**. Press again to turn it back on.
  - **Left:** sun shade on/off. The Live tab shows it under **Shade**.
- **Ask about what's in front of you:** say or tap things like **Read this**, **Translate this**, **What colour is this?**, **Calories in this?**, **What plant is this?**, **What landmark is this?** or **What dog breed is that?**. Reading text uses one sharper camera frame, so hold still for a second.
- **Hand signs** (hold your hand in front of the glasses for a moment): 👍 read text · ✌️ translate · 👉 what's that? · ✋ stop talking. Turn them off in Settings.
- **Traffic warnings** (needs the Traffic & objects pack): when a car, bike, motorbike, bus or truck is coming towards you, the phone buzzes, the glasses flash it and HALO says it. It only sees what's in front of you and can't always tell a parked car you walk right up to from a moving one, so treat it as an extra pair of eyes, not a safety device. Turn it off in Settings.
- **Go tab (directions):** search a place, pick Walk or Drive, and tap it. The glasses show the next turn (for example `-> 80 m  Right: High St`) and HALO speaks it before each turn. Or just say **"Take me to the station"**, and **"Stop directions"** to end.
- **iPhone notifications:** the first time the glasses connect, the iPhone asks to **pair** with HALO, then **"Allow HALO to receive your notifications?"**. Tap Pair and Allow. Notifications then show on the glasses for 6 seconds. Turn them off in the app's Settings, or stop sharing in iPhone Settings → Bluetooth → ⓘ next to HALO.
- **Teleprompter** (Live tab): paste your notes, set the speed, tap **Start on the glasses**. Tap the glasses touch pad to pause and resume (or, in manual mode, for the next part). You can also say "Start teleprompter".
- **Fall detection** (needs the motion sensor, see BUILD_STAGE1.md section 13): in **Settings → Fall detection**, add an emergency contact and tap **Test the alert**. After a fall, the glasses ask "Did you fall?" and the phone counts down 30 seconds. Tap the glasses if you're OK. Otherwise the phone sounds an alarm and shows one-tap buttons to **call** your contact or **text them your location**. iPhones don't let apps call by themselves, so for automatic emergency calls use the iPhone's Emergency SOS or an Apple Watch.
- **Auto sleep** (same motion sensor): take the glasses off and put them down, and after 45 seconds lying still the display and camera switch off to save battery. The Live tab shows **Glasses asleep**. Pick them up and they wake in a moment. Turn it off in **Settings → Auto sleep**.
- **Allergy alert:** pick your allergies in **Settings → Allergies**. Then look at an ingredients list and say **"Is this safe for me?"**. HALO warns about each allergen and its other names (milk: whey, casein...), and about "may contain" traces. Small print can be missed: always check the label too.
- **Meeting notes** (Ask tab): tap **Start meeting notes** after telling everyone, or say "Start meeting notes". Tap **Stop and summarise** at the end. You get key points, decisions and action items; share them to Notes, Mail or Messages. The word-for-word text is deleted after the summary.
- **Quick capture:** say **"Note: call the plumber"** (saved in a Reminders list called HALO Notes), **"Remind me to call Mum at 6pm"** or **"Remind me in 20 minutes to check the oven"** (a reminder with an alert), or **"Add milk to my shopping list"**.
- **Ask tab:** hold the glowing orb and talk with the iPhone mic, tap a quick question, or type one.
- **Watch tab:** pick things to be alerted about, and see what you've seen this session.
- **Settings tab:** choose where answers are spoken: the robot voice on the glasses, or a natural voice on the phone or earbuds.

---

## If something goes wrong

| Problem | Fix |
|---|---|
| Red build errors in Xcode | The code builds cleanly on GitHub with Xcode 26.6. If you see errors, update Xcode, then copy the red error text and send it to Claude. |
| "Signing requires a development team" | Pick your Apple ID under Signing & Capabilities → Team (step 2). |
| "Cannot find 'LanguageModelSession' in scope" | Minimum Deployments must be **iOS 26.0**, and you need Xcode 26 or newer. |
| App crashes when connecting or talking | Make sure you opened `HALO.xcodeproj` from the download, not a project you made yourself (it has the privacy messages built in). |
| Status stays "Searching" | Make sure the glasses are powered and their OLED says "waiting for phone". Close HALO Link in Bluefy, because only one app can connect at a time. |
| No pairing pop-up, so no notifications | Upload the latest glasses firmware. Then on the iPhone: Settings → Bluetooth → ⓘ next to HALO → Forget This Device, and connect again from the app. |
| "Apple Intelligence not available" | Check the iPhone model and that Apple Intelligence is on and finished downloading. Built-in answers still work. |
| App won't open after a week | Free Apple ID limit. Plug in and press Run again. |
