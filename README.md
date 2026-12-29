# CineAI Director — 100% Offline Inbuilt AI Cinema Camera (Android First, iPhone Ready)

A single Flutter codebase that runs **100% Offline Inbuilt AI** by default, with an optional **Hybrid ON/OFF toggle** (Gemini 2.5 Flash free tier) whenever you want deeper cloud-vision scene coaching.

## What's Inside
- `lib/engine/offline_cine_ai.dart` — **100% Offline Inbuilt Computer Vision AI**:
  - Pixel-level Luminance, Contrast, Highlight & Shadow clipping analyzer
  - Color Temperature (Kelvin) estimator for locked skin-tone White Balance
  - Left/Right/Top directional light mapper (tells you which side to shoot from)
  - Sobel edge-density background clutter detector
  - 50Hz India anti-flicker 180° shutter calculator (`1/50s` / `1/100s`)
  - Generates exact **Where to Shoot**, **Framing**, **Camera Movement**, and **Lighting Hacks**
- `lib/engine/hybrid_ai_service.dart` — **Hybrid AI ON/OFF Toggle** (optional free Gemini Vision key, auto-falls back offline)
- `lib/main.dart` — Blackmagic-style dark cinema UI, **4-Angle Pre-Shot Surroundings Scout**, Rule-of-Thirds grid, live Horizon Spirit Level, and Video Recorder
- `android/app/src/main/kotlin/com/cineai/director/MainActivity.kt` — Android Camera2 Pro bridge
- `ios/Runner/ProCameraBridge.swift` — Phase 2 iPhone AVFoundation Pro bridge (manual ISO, Shutter, Kelvin WB)

## Fastest Way to Build Your Android `.apk` (No 10GB Android Studio Needed)
1. Push the `cineai_director` folder to a free GitHub repository.
2. Open the **Actions** tab on GitHub -> click **Build CineAI Director (Android APK + iOS Ready)** -> **Run workflow**.
3. In ~4 minutes, download `CineAI-Director-Android-APK` and install `app-release.apk` on your Android phone/tablet!

## Or Build Locally on Windows
1. Install Flutter SDK + Android SDK Command-Line Tools.
2. Run inside `cineai_director/`:
   ```bash
   flutter create . --org com.cineai --project-name cineai_director --platforms=android
   flutter pub get
   flutter build apk --release
   ```

## Phase 2: Moving to iPhone
Because the entire AI engine, 4-angle scout wizard, and UI are written in Flutter Dart (and `ios/Runner/ProCameraBridge.swift` is already prepared), moving to your iPhone only requires adding an iOS `macos-latest` build job in GitHub Actions and sideloading via AltStore/Sideloadly (or Xcode).
