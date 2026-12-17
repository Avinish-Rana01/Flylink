# Flylink Studio Validation · 17 December 2026

## Changes Made in Continuation Pass

- **`packaging/build.ps1`**: Added WinGet package fallback discovery (`$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Genymobile.scrcpy*\*\scrcpy.exe`) when `scrcpy.exe` is not yet on the current shell's `PATH`, matching existing `Gyan.FFmpeg.Shared` discovery.
- **`engine/src/engine.cpp`**:
  - Enabled TCP keepalive (`SIO_KEEPALIVE_VALS`: 2 s idle, 500 ms interval) in `Socket::dial()`.
  - Fixed a live-capture watchdog defect where idle/static screens (or quiet audio menus) tripped the 2.5 s `recv()` timeout even when the sibling track was actively streaming. `Engine::lastPkt` now updates on any decoded video or audio frame, and header reads stay alive while the sibling track is active; a true full-stream stall (no video or audio packets for > 2.5 s) still triggers disconnect/recovery.
- **`studio/FlylinkStudio/Services/AdbManager.cs` & `studio/FlylinkStudio.Tests/StudioTests.cs`**:
  - Added `video_codec_options=repeat-previous-frame-after:long=500000,i-frame-interval=1` for video sessions (500 ms static-frame hint and 1 s keyframes for faster recording/replay arming), omitted for audio-only sessions, with unit test assertions.
- **`studio/FlylinkStudio/App.xaml.cs` & `studio/FlylinkStudio/FlylinkStudio.csproj`**:
  - Configured `PerMonitorV2` DPI awareness cleanly via `SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)` + `<ApplicationHighDpiMode>PerMonitorV2</ApplicationHighDpiMode>` with zero compiler warnings.
- **`studio/FlylinkStudio/Shell.cs` & `studio/FlylinkStudio/MainWindow.xaml.cs`**:
  - Added `WM_GETMINMAXINFO` clamping to `MONITORINFO.rcWork` so maximizing the frameless `WindowStyle="None"` window never overlaps the Windows taskbar.
  - Clamped initial non-preview window dimensions and centered position within `SystemParameters.WorkArea` so high-DPI displays (e.g., 1280×800 logical work area at 150% DPI) never push the title bar above `Top = 0`.
  - Preserved maximized state across minimize-to-tray / restore (`wasMaximized`), added `SetForegroundWindow` before opening the tray context menu for reliable click-away dismissal, refreshed theme-bound `Dashboard.Heat` immediately on theme toggle, and marked `Escape` handled when dismissing the Activity drawer.
- **`studio/FlylinkStudio/Controls.xaml`**:
  - Added `1px` `Edge` border stroke to `ComboBox` dropdown popups and `ContextMenu` popups so they remain clearly separated from white cards in Light mode.

---

## Automated & Local Windows Verification

- **Full build & test (`packaging/build.ps1 All`)**:
  - Native CMake Release (`flylink_engine.dll`, `engine_tests.exe`) + `ctest`: **1/1 passed** (`18.78 s`, covering H.264 + stereo PCM synthetic stream, 3.1 s startup delay, D3D11VA decode, PNG screenshot, deliberate stall detection, Opus audio-only reconnect, multi-part recording & replay MKV verification, and 10%-truncated MKV recovery via `ffprobe`).
  - Managed xUnit suite (`studio/FlylinkStudio.Tests`): **13/13 passed** with **0 compiler warnings**.
  - Published self-contained win-x64 app (`out/studio/FlylinkStudio.exe`) and Inno Setup installer (`dist/Studio/Flylink-Setup.exe`).
- **Redesigned UI & Window Interaction Verification**:
  - `out/studio/FlylinkStudio.exe --preview out`: exited `0` (no `error.log`), verified all 6 renders (`out/page0.png` Studio dark, `out/page1.png` Clips, `out/page2.png` Setup including the new **Companion app (Phone)** card, `out/page3.png` narrow Audio-only + animated switch, `out/page4.png` collapsed sidebar + activity drawer, `out/page5.png` Light mode).
- **Android Companion APK (`companion/` → `dist/Studio/FlylinkCompanion.apk`, `148 KB`)**:
  - Built native Kotlin APK (`dev.flylink.companion`, R8-minified, zero Flutter overhead) supporting UDP LAN PC auto-discovery (`27191`), 6-digit authenticated control/telemetry/Remote Stream Deck (`Record`, `Save Clip`, `Screenshot`, `OBS Window`, 5 GPU color filter presets), zero-ADB Wi-Fi H.264 + 48 kHz stereo PCM streaming bridged directly into `flylink_engine.dll`, battery-optimization exemption shortcut, and Wireless Debugging shortcut.
  - Verified APK Signature Scheme v2 (`CN=Flylink, O=Flylink, C=US`) via `apksigner verify`.
  - Managed `CompanionTests` (`14/14` total tests passing) verified invalid-code rejection, valid control handshake, health telemetry parsing, remote action dispatch, and `CompanionStreamBridge` `scrcpy` preamble + raw stream passthrough.
  - Installed and cold-launched `dist/Studio/FlylinkCompanion.apk` on Android 17 emulator (`PID 7573`, zero app crashes in `logcat`, UI screenshot verified at `out/companion_phone.png`).
  - Bundled into `out/studio/tools/FlylinkCompanion.apk` and `dist/Studio/Flylink-Setup.exe` (`153.1 MB`) with 1-click **Install APK via USB** in Setup.
  - Live Win32 interaction check on `1280×800` logical work area (high-DPI host):
    - `DPI_AWARENESS`: `2` (`PerMonitorV2`)
    - Startup bounds: `12,12 -> 1256×776` (`TITLEBAR_ONSCREEN: True`)
    - Drag/Resize bounds: `120,90 -> 1100×740`
    - Maximized bounds: `0,0 -> 1280×800` matching `WORK_AREA: 0,0 -> 1280×800` (`RESPECTS_TASKBAR: True`)
    - Restored bounds: `120,90 -> 1100×740`
    - Clean `WM_CLOSE` exit: `True` (`ExitCode = 0`)

---

## Live Android Emulator Validation & Measured Results

Tested against local disposable AVD **`Medium_Phone_API_37.0`** (`emulator-5554`, Android 17 / SDK 37, `x86_64`) via `studio/EmulatorCheck` (`out/emulator/20261217-181332`):

- **Video + Audio Live Mirroring:** Connected to `Live`, decoded `576×1280` H.264 with **`GPU=1` (D3D11VA hardware decode)** and **`Audio=1` (Opus)**, `Error=0`.
- **Device Health Telemetry:** Reported `Health { Level = 100, Temperature = 25, Charging = True, Thermal = 0 }`.
- **Live Recording, Screenshot & Automatic Recovery:**
  - Captured HLSL-filtered `screen.png` (`310,372` bytes) and `match.mkv` (`31,674` bytes; `h264 576×1280 + opus`).
  - Killed the owned Android `scrcpy-server` process (`kill -TERM`); supervisor detected signal loss and automatically recovered to `Live` in **`7,366 ms`** (emulator baseline).
  - Saved two-part keyframe-aligned replay (`replay.mkv` `81,531` bytes + `replay-part2.mkv` `31,660` bytes; both verified `h264 + opus` via `ffprobe`).
- **Audio-Only Streaming:** Reconnected in audio-only mode (`Width=0`, `Audio=1`), saved `sound.mkv` (`1,570` bytes; `opus` verified via `ffprobe`).
- **Clip Export Pipeline:** Lossless remux `remux.mp4` (`82,827` bytes; `h264 + opus`) and vertical 9:16 blurred+color-boosted `short.mp4` (`14,601` bytes; `h264 1080×1920 + aac`) verified via `ffprobe`.
- **Cleanup Verification:** `0` orphaned `scrcpy-server` processes on device, `0` leftover `adb forward` entries.
- **Measured PC Host Footprint (during 37.1 s `EmulatorCheck` run on 12-logical-core host):**
  - Process CPU (normalized to total system CPU): **avg `1.11%`**, **peak `3.85%`**
  - Peak Working Set RAM: **`106.4 MB`**

---

## Third-Party Licensing & Release Audit

Audited `out/studio/` and `THIRD_PARTY_NOTICES.txt`:
- **Bundled & Present:**
  - `THIRD_PARTY_NOTICES.txt` (root)
  - `LICENSE` (GPLv3 from Gyan FFmpeg Shared 9.1)
  - `tools/LICENSE.txt` (Apache License 2.0 for unmodified `scrcpy-server 5.0.1`)
  - `Assets/Fonts/Inter-OFL.txt`, `JetBrainsMono-OFL.txt`, `PlusJakartaSans-OFL.txt` (SIL OFL 1.1)
  - `licenses/microsoft.netcore.app/LICENSE.TXT` + `THIRD-PARTY-NOTICES.TXT` and `licenses/microsoft.windowsdesktop.app/LICENSE`
- **Action Items Before Public Distribution:**
  1. **FFmpeg GPLv3 Compliance:** The current build dynamically links `Gyan.FFmpeg.Shared` (GPLv3). Public distribution of this binary requires either releasing Flylink Studio under a GPLv3-compatible license with full corresponding source/build scripts, **or** rebuilding against an **LGPL** FFmpeg shared build (excluding GPL codecs/filters such as `libx264` if choosing LGPL).
  2. **ADB Platform-Tools Redistribution:** Verify Google Android SDK Platform-Tools licensing/redistribution terms before publishing bundled `adb.exe` / `AdbWinApi.dll` / `AdbWinUsbApi.dll`.
  3. **Code Signing:** Both `FlylinkStudio.exe` and `dist/Studio/Flylink-Setup.exe` are currently **unsigned** (SmartScreen warnings expected on other Windows PCs until Authenticode-signed).
  4. **Project License File:** Add a top-level `LICENSE` file stating Flylink Studio's own license before public release.

---

## Still Open (Requires Physical Android Hardware & External Test Setup)

No physical Android phone was connected on this machine (`adb devices -l` returned no hardware devices). The following release gates remain unmeasured and **must not be claimed as verified** until tested on real hardware:

1. **Physical USB & Wi-Fi LAN Capture (Android 11–16 across OEMs):** Test Xiaomi/HyperOS, Samsung, iQOO/Vivo, Realme/OPPO, OnePlus, and Pixel — including USB debugging consent, physical cable unplug/replug reconnect time (target ≤ 5 s), Android Wireless debugging 6-digit pairing + changing ports, and portrait ↔ landscape rotation.
2. **Live Gaming Audio & Squad Mic:** Validate `PC monitoring`, Android 13+ `--audio-dup` dual playback, and in-game squad microphone behavior in BGMI / PUBG Mobile / Free Fire / CODM, plus Bluetooth fallback behavior.
3. **Live OBS Studio Capture:** Verify `Flylink Studio • Gameplay` Window Capture (cursor disabled) and `FlylinkStudio.exe` Application Audio Capture in real OBS Studio across disconnects, reconnects, and rotation, plus mouse control and phone camera modes.
4. **Physical Performance Benchmarks:** Measure true glass-to-glass latency (external audio impulse + visual flash; targets ≤ 60 ms median / ≤ 100 ms p95 USB, ≤ 120 ms Wi-Fi), 60 s replay save time under 20 Mbps load (target ≤ 2 s), 3-hour progressive audio drift (target ≤ 20 ms), 4-hour recording endurance, GPU % utilization under 1080p60/120, real thermal throttling (> 43 °C step-down & < 40 °C recovery), and 100-cycle reconnect leak check.
5. **Clean-Machine Installer Test:** Run `dist/Studio/Flylink-Setup.exe` install and uninstall on a clean Windows 10/11 x64 PC and verify icons, shortcuts, global hotkey conflicts, and tray restore.
