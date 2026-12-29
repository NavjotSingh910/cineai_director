# CineAI Director — Complete Project Backup & Antigravity Handoff

> **Quick Start for Antigravity / Next AI Agent:**
> Read this entire file first. Do NOT ask the user to re-explain the app idea, platform plan, or repo setup. Everything is documented below, including an honest breakdown of why v1 is basic and the exact v2 upgrades needed to make this feel like a real pro cinema camera app.

---

## 1. User's Exact Vision & Requirements
- **App Name:** CineAI Director
- **Core Goal:** A fast, pro-grade mobile cinematic videography camera app with **100% Offline Inbuilt AI** by default, plus a **Hybrid ON/OFF toggle** so the user can optionally turn on free cloud vision AI (e.g., Gemini 2.5 Flash) whenever they want deeper scene coaching.
- **Pre-Shot Surroundings Scout:** Before starting a shot, the app asks for **all views of the surroundings** (guided pan/scan or multi-angle views) so the AI understands the full environment—lighting sources, shadows, background, clutter, depth—and then:
  1. **Automatically adjusts real camera hardware settings** like a pro cinematographer (FPS: 24/30/60, 180° shutter rule with 50Hz India indoor anti-flicker `1/50s`/`1/100s`, ISO, Kelvin White Balance, EV, Focus, Lens).
  2. **Coaches the user on every trick:** exact spot to stand, where to place the subject, camera angle & height, framing, camera movement (push-in, parallax, orbit, lock-off), and lighting/foreground hacks.
- **Platform Roadmap:**
  - **Phase 1 (Current):** Android APK (built cleanly via GitHub Actions).
  - **Phase 2 (Next):** Move the same Flutter codebase to **iPhone 13 (iOS)** with native `AVFoundation` manual camera control.
- **User Preferences & Environment:**
  - Location: Punjab, India (50Hz indoor LED/tubelight grid—anti-flicker matters).
  - Languages: English, Punjabi, Hindi.
  - PC: Windows 11 laptop (`E:\Coding Projects\aPP\cineai_director`), Java 24, Python 3.14, Git installed; Flutter & Android SDK are **not** installed locally yet (currently building APK via GitHub Actions in ~5 min).
  - GitHub Repo: `https://github.com/NavjotSingh910/cineai_director.git` (branch `main`, first build already verified green).

---

## 2. Current Project Structure (v1 Baseline — Working APK)
Root folder: `E:\Coding Projects\aPP\cineai_director`

| File | Current Role in v1 |
|---|---|
| `pubspec.yaml` | Flutter 3.24+ config (`camera`, `image`, `http`, `shared_preferences`, `sensors_plus`, `path_provider`, `permission_handler`). |
| `lib/main.dart` | Dark cinema HUD, Hybrid ON/OFF toggle, 4-angle scout wizard, Rule-of-Thirds grid, live accelerometer horizon level, basic video recording, Director Tricks bottom sheet. |
| `lib/models/cine_models.dart` | Models: `ScoutAngle`, `ShootStyle`, `ScoutFrame`, `ProCameraSettings`, `DirectorTrick`, `FrameMetrics`, `ScenePlan`. |
| `lib/engine/offline_cine_ai.dart` | v1 offline pixel-math analyzer (luminance, contrast, highlight/shadow clip %, Kelvin estimate, left/right/top light direction, Sobel edge clutter, 50Hz shutter math, rule-based tricks). |
| `lib/engine/hybrid_ai_service.dart` | Optional Gemini 2.5 Flash REST client when Hybrid toggle is ON, with automatic fallback to offline engine. |
| `lib/services/camera_hardware_bridge.dart` | MethodChannel (`com.cineai.director/pro_camera`) + Flutter `CameraController` EV/AF/AE lock. |
| `android/app/src/main/kotlin/com/cineai/cineai_director/MainActivity.kt` | Android Camera2 capability inspector & MethodChannel handler. |
| `android/app/src/main/AndroidManifest.xml` | Camera, Mic, Internet permissions + Flutter embedding v2 config. |
| `ios/Runner/ProCameraBridge.swift` | Phase 2 iOS `AVFoundation` stub (custom ISO, exposure duration, locked Kelvin WB). |
| `.github/workflows/build_app.yml` | Verified GitHub Actions workflow that runs `flutter create` scaffolding, `flutter pub get`, `flutter build apk --release`, and uploads `CineAI-Director-Android-APK`. |
| `../cineai_live_tester.html` | Standalone browser tester for the offline AI engine + Hybrid toggle. |

---

## 3. Honest Audit: Why v1 Feels Basic (Priority v2 Fixes for Antigravity)
The user tested v1 and rightly felt it is too basic compared to a real pro cinema app. Focus on these 5 high-impact upgrades in order:

### Priority 1 — Real Native Android Camera2 Pro Pipeline (True Hardware Manual Control)
- **v1 Limitation:** Flutter's default `camera` plugin does **not** expose real manual ISO, manual shutter speed, manual Kelvin WB, or real 24/60fps locking. `MainActivity.kt` currently only *reads* capabilities and returns a text string; only EV/AF/AE lock is actually applied.
- **v2 Fix:** Build a dedicated Android native `PlatformView` (`TextureView` + `Camera2` `CameraCaptureSession` + `MediaRecorder` / `CameraX Camera2Interop`) that **actually sets**:
  - `CaptureRequest.CONTROL_AE_MODE_OFF`
  - `CaptureRequest.SENSOR_SENSITIVITY` (real manual ISO)
  - `CaptureRequest.SENSOR_EXPOSURE_TIME` (real 180° shutter in nanoseconds, e.g. `1/50s` = `20_000_000` ns)
  - `CaptureRequest.COLOR_CORRECTION_MODE_TRANSFORM_MATRIX` + `COLOR_CORRECTION_GAINS` (real Kelvin WB)
  - `CaptureRequest.LENS_FOCUS_DISTANCE` (manual focus + focus peaking)
  - `CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE` (true 24 / 30 / 60 fps)
  - Lens switching (`0.5x` ultrawide, `1x` main, `2x` tele) by enumerating physical back camera IDs.

### Priority 2 — Real On-Device ML / Offline AI (Beyond Simple Pixel Math)
- **v1 Limitation:** `offline_cine_ai.dart` only uses simple RGB averages and Sobel edge counts, so its advice feels generic.
- **v2 Fix:** Upgrade the 100% offline engine with real on-device ML models:
  - **Live Video Scout (360° Pan Scan):** Instead of tapping 4 separate photos, let the user slowly pan their phone for 5 seconds while the app auto-samples frames + gyroscope angles to build a real 360° light & clutter map.
  - **On-Device ML (`google_mlkit_face_detection`, `google_mlkit_selfie_segmentation`, `tflite_flutter` / MediaPipe):** Detect actual faces, subjects, sky/windows, horizon tilt, headroom, and eye-line placement in real time.
  - **Optional On-Device Small VLM / LLM (`mediapipe_genai` / Gemma 2B/3n or SmolVLM):** True offline natural-language director coaching with zero internet when the phone has enough RAM, while keeping Hybrid Gemini Vision ON/OFF toggle for instant deep cloud coaching.

### Priority 3 — Pro Cinema Viewfinder & UI/UX (Blackmagic Camera / Kino Level)
- **v1 Limitation:** Basic Flutter buttons and a static bottom sheet.
- **v2 Fix:**
  - True **live RGB / Luma Histogram** + **Zebra Stripes** (highlight clipping overlay) + **Focus Peaking** overlay.
  - **Tap-to-Focus & Exposure Split Reticle** + smooth tactile **pro wheel sliders** for ISO, Shutter, Kelvin WB, EV, and Manual Focus.
  - **Live On-Screen AR Director Cues:** Real-time arrows/guides on the viewfinder ("Move 2 steps left", "Lower camera to chest height", "Hold steady — push in slowly", "Watch headroom") instead of hiding tips inside a popup sheet.
  - **Cinematic LUT / Color Grade Previews** (Teal & Orange, Warm Film, Moody Natural, Rec.709) + clean gallery playback & export.

### Priority 4 — Spoken Voice Director (Hands-Free Shooting)
- Add optional offline TTS (`flutter_tts`) coaching in English / Hindi / Punjabi so the app *speaks* positioning and movement cues while the user holds the phone.

### Priority 5 — Phase 2: iPhone 13 (iOS) Native Build
- Wire `ios/Runner/ProCameraBridge.swift` into a full `AVCaptureSession` `PlatformView` with real manual ISO, shutter, Kelvin WB, and lens switching.
- Add a `macos-latest` job in `.github/workflows/build_app.yml` to build an unsigned `.ipa` for sideloading on iPhone 13 via AltStore / Sideloadly.

---

## 4. Build & Git Notes
- **GitHub Actions CI:** `.github/workflows/build_app.yml` currently builds on `ubuntu-latest` with Java 17 + Flutter `3.24.5` (`flutter build apk --release`).
- **Known Warning to Clean Up in v2:** `flutter_plugin_android_lifecycle` requested `compileSdk = 35` (the build still succeeded in 5m 7s, but explicitly setting `compileSdk = 35` and `minSdk = 24` in `android/app/build.gradle` will keep Gradle clean as new plugins like ML Kit / Camera2Interop are added).
- **Local Git:** Already initialized on branch `main` at `E:\Coding Projects\aPP\cineai_director` with remote `origin` pointing to `https://github.com/NavjotSingh910/cineai_director.git`.

---

## 5. Latest CI Fix Log
- **Commit `8028115` (Fixed CI `flutter analyze` failure on v2):** `flutter create .` had generated a default `test/widget_test.dart` referencing `MyApp` instead of `CineAIDirectorApp`. Added a valid `test/widget_test.dart` referencing `CineAIDirectorApp`—`Analyze Dart code` now passes cleanly. Keep `test/widget_test.dart` in sync if the root widget name ever changes.
- **CI Kotlin Upgrade (Fixed `:flutter_tts:compileReleaseKotlin`):** Upgraded `.github/workflows/build_app.yml` from Flutter `3.24.5` (Kotlin `1.8.22`) to Flutter `3.29.3` and enforced Kotlin Gradle plugin `2.1.0` in `android/settings.gradle(.kts)` so `flutter_tts` compiles cleanly.

---

## 6. v2.1 Universal Fix Log (Samsung Galaxy Tab S9 FE+ Real-Device Test)
Real test clip (`sample test/video_2026-12-29_22-21-42.mp4`) confirmed exact `24.00 FPS` lock, `48kHz / 192kbps` AAC audio, clean `16:9` orientation, and zero 50Hz indoor flicker—and exposed 3 real-world issues now fixed in v2.1:
- **Greenish-yellow WB/CCM shift eliminated:** `ColorScience.kt` + `ProCameraView.kt` now default to **Factory-Safe Cinema WB** (calibrated `CONTROL_AWB_MODE` presets + `CONTROL_AWB_LOCK` + sensor's native Color Correction Matrix intact). Raw `RGGB` manual gains are strictly opt-in for verified `LEVEL_3` devices only.
- **Highlight-Priority Metering (`p95Lum` / `p99Lum` / `brightBlob`):** Prevents bright laptop screens, windows, and skies from clipping white even in dark rooms.
- **Universal Device Tiering & Beginner-Simple UX:** Auto-adapts analysis throttle (`PRO` / `STANDARD` / `LITE`) and `MediaRecorder` resolution cascade (`4K -> 1080p -> 720p`) so budget phones and tablets run smoothly. Added one-tap **`AUTO CINEMA`**, one-tap **`LOCK` (`AE/AF/AWB`)**, collapsible **`PRO`** wheels, automated `flutter test` CI suite (`test/offline_cine_ai_test.dart`), and standalone Chrome simulator (`virtual_cine_lab.html`).

---

## 7. v3.0 Smart & Practical Upgrade (Post 3-Way Tab S9 FE+ Benchmark)
3-way controlled benchmark (`phone normal cam.mp4` vs `360 off.mp4` vs `360 on.mp4`) confirmed v2.1 eliminated the greenish-yellow tint, locked exact `24fps` cinema cadence, stayed flicker-free indoors, and delivered sharper focus/highlights than stock Samsung camera. Only tuning issue: `360 on.mp4` was ~0.5 stops slightly dark indoors (`-1.0 EV`).
- **9-Scene Smart Offline AI Classifier (`CinemaSceneType`):** Talking Head, Backlit Portrait, Desk/Screen/Tech, Golden Hour, Harsh Daylight, Night/Low-Light, Warm Cozy Indoor, Moving Action, Clean B-Roll.
- **Calibrated Indoor Sweet-Spot Exposure:** `-0.5 EV` max for indoor glowing screens/lamps (saves highlights while keeping rooms bright & clean).
- **One-Tap Shot Intent Strip (`AUTO` / `PERSON` / `DESK` / `B-ROLL` / `NIGHT`):** Instantly adapts FPS, shutter, EV, LUT, AR cues & Hybrid Gemini prompt.
- **Instant Post-Recording Take Scorer ("Dailies" `TakeReportBanner`):** Scores stability, sharpness, highlight clip %, tilt error, and gives a 1-tap `APPLY FIX` button.
- **Practical Creator Tools:** Solo **Countdown Timer (`0s / 3s / 5s`)**, live **Stability Indicator (`STEADY / MOVING / SHAKE!`)**, and live **EV Meter Bar**.
- **Multilingual Hybrid AI:** Passes `ShotIntent` + `DirectorLanguage` (EN / HI / PA) straight to Gemini 2.5 Flash when Hybrid toggle is ON.

---

## 8. v3.5 Critical Real-Device Fixes (Tab S9 FE+ Light-Switch, Green Chroma & Landscape Level)
Fixed 3 real-world bugs reported directly by user testing on Samsung Galaxy Tab S9 FE+:
1. **Post-recording neon-green chroma corruption (`video save krn to baad normal aap ch green dikhna lagg gaya.mp4`):**
   - `ProCameraView.kt` now explicitly closes the old `CameraCaptureSession` before creating a new preview/record session, drains `MediaRecorder` cleanly with a 140ms cooldown, and resets stale frozen `aeLocked`/`awbLocked`/`rawSensorWb` locks back to clean `CONTROL_AWB_MODE_AUTO` on stop.
2. **Blown-out white when turning a room light ON during locked recording (`chldi 360 on video ch light on krn te haal.mp4`):**
   - Added **Smart Light-Change Auto-Rebalance** (`detectLightChangeRebalance` + native `rebalanceExposure`): detects sudden ±46 lum or >=22% clipping jumps mid-take and smoothly releases lock + re-meters in <1s without restarting the recording session!
3. **Landscape horizon level stuck at ±45°:**
   - Replaced `atan2(x, y)` with universal 3-axis `computeHorizonRollDeg(ax, ay, az)` + smooth low-pass filter (works in Portrait, Inverted, Landscape Left, Landscape Right) plus automatic **Flat-Lay crosshair** for overhead desk shots!
4. **Pro Cinema Polish (Blackmagic Camera parity):**
   - Full-screen red **REC Tally Border**, **Double-Tap Reset** (`resetToAuto`), and 11 automated CI unit tests.

---

## 9. v4.0 Master Cinematography AI, Neural Voice & Pro Audio Upgrade
- **Smart Voice Director (`voice_director_service.dart`):** Auto-discovers installed Google/neural TTS voices, eliminates silent Punjabi failure with automatic `pa-IN -> pa -> hi-IN -> en-IN` fallback, adds **Test Voice** + **Install Punjabi/Hindi** (Android TTS Settings) buttons.
- **Headphone Live Earpiece Director:** Native `AudioManager` wired/Bluetooth/USB headset detection (`HP` / `BT` badge). Silently whispers calm cinematography cues **into connected headphones even while recording** (strictly silent over speaker during `REC` so mic audio stays spotless!).
- **10-Rule Cinematography AI (`cinema_rules_engine.dart`):** Live checklist & coaching for 180°/50Hz Shutter, Highlight Protection, Horizon Level, Rembrandt Key Light, Clean Background, Clean Audio Peak, Headroom, Eye-Line, Lead/Looking Room (ML Kit `yawY`), and `0.5x` Portrait Lens Distortion.
- **Continuous Auto-Adapt Lighting (`ADAPT` rail toggle):** Smoothly re-balances EV/WB on both sudden jumps and gradual light drift (`±32 lum` or `>=14%` clip).
- **Pro Studio Audio (`ProCameraView.kt`):** Selectable `Studio Stereo` (`48kHz 256kbps` with automatic `192kbps/128kbps` mono fallback), `Voice / Vlog` (`VOICE_RECOGNITION`), `Raw Mic` (`UNPROCESSED`), `Muted`, plus live perceptual **dB Audio VU Meter** & mic label (`BT MIC` / `EXT MIC` / `INT MIC`).
