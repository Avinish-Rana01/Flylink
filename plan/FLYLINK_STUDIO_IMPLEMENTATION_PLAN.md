# Flylink Studio — Dedicated Mobile Gaming Streaming, Mirroring & Recording Plan

## 0. Complete Change of Direction (Pivot Away from Legacy v1)

> [!IMPORTANT]
> **Notice to Anyone / Any AI Reading This Repo:**
> The initial commit (`43a360b`, built previously with ChatGPT) was a general-purpose **PC ↔ Mobile file transfer and text/clipboard copy-paste utility** (`app/`, `backend/`, `infrastructure/`). **We have completely changed our mind about the product we are building.**

### What We Are NOT Building Anymore (Explicitly Out of Scope)
- ❌ **No file sharing** (no local Wi-Fi or across-the-world file transfers, no drag-and-drop file queue, no SHA-256 chunking, no transfer history database).
- ❌ **No text / clipboard copy-paste sharing** between devices.
- ❌ **No internet relay / remote pairing server** (`backend/` Node WebSocket signaling, Caddy, coturn TURN).

### What We ARE Building Instead
- ✅ **Flylink Studio** — a dedicated, free, watermark-free, offline-capable **Android-to-Windows PC Mobile Gaming Screen Sharing, Low-Latency Audio, GPU Visual Filter, and PC-Side Recording / Instant Replay Studio** designed to beat DouWan and raw scrcpy on connection stability, gaming audio, visual polish, and OBS creator workflow.
- Legacy v1 (`43a360b`) will be preserved safely under Git tag `v1-legacy-transfer`, while active development on `main` pivots 100% to **Flylink Studio**.

---

## 1. Goal Description & Strategic Pivot

Transform **Flylink** from a general-purpose file/text/screen-transfer utility into **Flylink Studio** — a free, watermark-free, offline-capable **Android (11–16) → Windows 10/11 Mobile Gaming Production System** built specifically for competitive mobile gamers (BGMI, PUBG Mobile, CODM, Free Fire) and OBS/YouTube streamers.

This plan eliminates the bloat of generic file/text transfer and targets every verified pain point documented across **DouWan**, **raw scrcpy**, **Let'sView**, **XRecorder**, and budget capture cards:
- **Zero-lag, lowest-possible latency pipeline:** Native **C++20 Media Engine (`flylink_engine.dll`)** communicating directly with a pinned **`scrcpy-server`** over ADB (USB & Wireless Debugging), with **FFmpeg D3D11VA** hardware decoding, a **Direct3D 11** persistent capture surface, **0 ms GPU HLSL color filters**, and **WASAPI** audio with adaptive clock-drift compensation.
- **Zero phone APK updates needed for v1.0:** Because `scrcpy-server` is pushed automatically over ADB on demand, **every update installs only on Windows** — eliminating tedious mobile APK reinstalls while gaining ADB-shell audio capture (bypassing Android `AudioPlaybackCapture` game blocks), up to 120 FPS H.264/H.265/AV1, and Android 13+ audio duplication (`--audio-dup`).
- **Self-healing reliability:** Persistent borderless OBS capture window + segmented crash-resistant **MKV** passthrough recording + compressed-packet **Instant Replay ("Mobile ShadowPlay")** that survive USB/Wi-Fi drops without breaking OBS layouts or losing match footage.
- **Windows Branding Fix:** Generate a crisp multi-resolution **Flylink `.ico`** (`16×16` through `256×256`) matching the blue paper-plane APK icon (`app/android/app/src/main/res/drawable/flylink.xml`) and embed it into `FlylinkStudio.exe`, taskbar, system tray, the capture window, and `Flylink-Setup.exe`.

### Why C++20 Media Engine + C# (.NET 10 WPF) UI?
All toolchains are already installed on this machine (`.NET 10.0.401`, `Visual Studio 2022 C++20 / CMake / Windows 10 SDK 10.0.26100`, `Inno Setup 6.7.3`, `scrcpy-server 5.0.1`, `adb.exe`):
- **Real-time media path (`engine/flylink_engine.dll`, pure C++20):** Zero garbage-collection pauses, direct socket reads from `scrcpy-server`, hardware **D3D11VA** decoding directly into `ID3D11Texture2D` GPU surfaces, **HLSL** pixel-shader color filters at 0 ms CPU overhead, event-driven **WASAPI** audio, and zero-re-encode packet fan-out to MKV recording and Instant Replay.
- **Desktop Production Console (`studio/FlylinkStudio.exe`, C# .NET 10 WPF MVVM):** Instant native Windows startup, dark-first gaming dashboard, native Win32 global hotkeys (`RegisterHotKey`), managed ADB/device state machine, telemetry HUD, and clean P/Invoke bindings into `flylink_engine.dll` — **never** copying decoded video frames through managed UI memory.

---

## 2. User Review & Platform Boundaries

> [!IMPORTANT]
> **Clean Repository Pivot (Removing Legacy File/Text Transfer & Mobile App):**
> Before removing `app/` (Flutter mobile/desktop), `backend/` (Node signaling server), and `infrastructure/` (Caddy/coturn) from the working tree, tag the current commit (`43a360b`) as `v1-legacy-transfer` and push it to GitHub so none of the earlier work is lost while `main` becomes cleanly focused on **Flylink Studio**.

> [!WARNING]
> **Android Audio & Platform Boundaries (Honest Guarantees):**
> - Stock Android **cannot** bypass initial USB/Wireless Debugging consent; true plug-and-play starts immediately after the one-time "Allow USB debugging" tap.
> - Forwarding a Windows PC microphone *into* an Android game's in-game squad voice chat is not universally supported on stock Android; Flylink Studio provides a **Gaming Audio Test Wizard** with multiple capture routes (`output`, `playback --audio-dup` on Android 13+, squad-safe mode, and Bluetooth/PC-Discord guidance) rather than making broken promises.
> - Device temperature telemetry explicitly reports **Battery Temperature (°C)** and Android **OS Thermal Status** — never fabricated CPU temperatures.

> [!NOTE]
> **Third-Party Licensing (If Distributing Publicly):**
> - `scrcpy-server` is **Apache 2.0** (requires preserving license notice).
> - `Gyan.FFmpeg.Shared` is **GPLv3** (requires GPL compliance if redistributed publicly). For proprietary or permissive public releases later, swap to an **LGPL** shared FFmpeg build (`libavcodec`/`libavformat`/`libswresample` without `--enable-gpl` components) without changing C++ engine code.

---

## 3. System Architecture

```mermaid
flowchart LR
    Phone["Android 11–16 Phone\n(Pinned scrcpy-server via ADB)"]
    ADB["ADB Transport\n(USB / Wireless Debugging TCP)"]
    Demux["C++20 Demuxer\n(H.264 / H.265 / AV1 + Opus / AAC / RAW)"]

    subgraph Engine["flylink_engine.dll (Native C++20)"]
        Demux -->|"Video Packets"| HWDec["FFmpeg D3D11VA\nHardware Decoder"]
        HWDec -->|"Zero-copy NV12 Texture"| HLSL["Direct3D 11 + HLSL Shaders\n(Vibrance / Shadows / Sharpen)"]
        HLSL -->|"Persistent Window"| OBSWin["Borderless OBS Capture Window\n(Fixed Canvas · Survives Reconnect)"]
        HLSL -->|"Staging Texture"| Snap["1-Click PNG Screenshot"]

        Demux -->|"Audio Packets"| ADec["FFmpeg Audio Decode +\nlibswresample Clock-Drift Sync"]
        ADec -->|"48 kHz Float32"| WASAPI["WASAPI Render +\nPeak Meter & Silence Watchdog"]

        Demux -->|"Raw Encoded Packets\n(Zero Re-Encode)"| MKV["Crash-Resistant MKV\nSegmented Recorder"]
        Demux -->|"Raw Encoded Packets\n(~150 MB / 60s)"| Replay["Compressed Packet Ring Buffer\n(30s / 60s / 120s ShadowPlay)"]
    end

    subgraph UI["FlylinkStudio.exe (C# .NET 10 WPF)"]
        Sup["Self-Healing Session Supervisor\n(USB/Wi-Fi Auto-Reconnect + Cleanup)"]
        Dash["Production Console Dashboard\n(Presets · Filters · Audio Mixer · HUD)"]
        Wiz["Plug-and-Play & Audio Test Wizards"]
        Clips["Clips Gallery + Fast 9:16 Shorts Exporter"]
    end

    Phone --> ADB --> Demux
    Sup <-->|"ADB Control & Telemetry\n(Battery Temp / Thermal)"| Phone
    UI <-->|"C ABI (P/Invoke)"| Engine
    OBSWin -.->|"Stable Window Capture"| OBS["OBS Studio / TikTok Live"]
    WASAPI -.->|"App Audio Capture"| OBS
```

---

## 4. Target Repository Layout

```text
Flylink/
├── .github/workflows/build.yml        # Windows C++20 + .NET 10 + Inno Setup CI
├── README.md                          # Flylink Studio guide & release gates
├── THIRD_PARTY_NOTICES.txt            # Apache 2.0 (scrcpy) + FFmpeg + ADB attributions
├── plan/                              # Architecture & implementation plans
├── engine/                            # Native C++20 Media Engine (CMake -> flylink_engine.dll)
│   ├── CMakeLists.txt
│   ├── include/flylink_engine.h       # Clean extern "C" ABI for WPF P/Invoke
│   ├── src/
│   │   ├── engine_api.cpp             # Lifecycle, callbacks, live parameter updates
│   │   ├── scrcpy_protocol.cpp        # Pinned scrcpy-server v5.x socket & packet parser
│   │   ├── video_decoder.cpp          # FFmpeg D3D11VA hardware decoder (+ SW fallback)
│   │   ├── d3d11_renderer.cpp         # Persistent borderless D3D11 OBS window + Fit/Fill/Native
│   │   ├── filter_shader.hlsl         # GPU NV12->RGB + Vibrance/Shadows/Sharpen/Contrast/Warmth
│   │   ├── audio_engine.cpp           # Opus/AAC/RAW decode, libswresample drift sync, WASAPI
│   │   ├── mkv_recorder.cpp           # Crash-resistant segmented MKV passthrough muxer
│   │   ├── replay_buffer.cpp          # Keyframe-aligned compressed packet ring buffer
│   │   └── screenshot.cpp             # GPU staging texture -> async PNG capture
│   └── tests/                         # CTest native C++ unit tests
├── studio/                            # C# .NET 10 WPF Desktop Application
│   ├── FlylinkStudio.sln
│   ├── FlylinkStudio/
│   │   ├── FlylinkStudio.csproj       # <ApplicationIcon>Assets\flylink.ico</ApplicationIcon>
│   │   ├── Assets/flylink.ico         # Multi-res 16–256px Flylink logo
│   │   ├── Native/EngineInterop.cs    # Safe P/Invoke wrappers + stats struct
│   │   ├── Services/
│   │   │   ├── AdbManager.cs          # Managed ADB, USB/Wi-Fi mDNS, cable/driver diagnostics
│   │   │   ├── SessionSupervisor.cs   # Self-healing reconnect loop + orphan server cleanup
│   │   │   ├── TelemetryService.cs    # Battery %, Battery Temp °C, OS thermal status polling
│   │   │   ├── AudioProfileStore.cs   # Per-device/game audio compatibility profiles (JSON)
│   │   │   ├── HotkeyService.cs       # Global Win32 hotkeys (Record / Replay / Screenshot)
│   │   │   ├── ClipExportService.cs   # Lossless MKV->MP4 remux + fast 9:16 Shorts exporter
│   │   │   └── TrayService.cs         # System tray icon (Show / Hide / OBS Window / Quit)
│   │   ├── ViewModels/                # MVVM ViewModels
│   │   └── Views/                     # Dark-first Production Console XAML views
│   └── FlylinkStudio.Tests/           # xUnit automated tests
└── packaging/
    ├── generate_icon.ps1              # Renders multi-res flylink.ico from Flylink vector spec
    ├── build.ps1                      # Unified Icon / Engine / Studio / Check / Installer script
    └── Flylink.iss                    # Inno Setup 6 installer with SetupIconFile = flylink.ico
```

---

## 5. Staged Engineering Plan

### Stage 0 — Git Preservation, Dev Libraries & Windows Brand Icon
1. Tag current commit `43a360b` as `v1-legacy-transfer` and push tag so v1 is safely archived.
2. Install `Gyan.FFmpeg.Shared` (via `winget`) for C++ `libavcodec` / `libavformat` / `libswresample` / `libavutil` headers, `.lib`, and `.dll`s alongside `.NET 10.0.401`, `VS 2022 C++20 / CMake / Win10 SDK`, `scrcpy-server 5.0.1`, `adb.exe`, and `Inno Setup 6.7.3`.
3. Create `packaging/generate_icon.ps1` to render the blue rounded-square Flylink paper-plane logo at `16, 24, 32, 48, 64, 128, 256 px` into `studio/FlylinkStudio/Assets/flylink.ico` and bind it to `FlylinkStudio.exe`, system tray, D3D11 OBS window, and `Flylink-Setup.exe`.

### Stage 1 — Native C++20 Media Engine (`engine/flylink_engine.dll`)
- **C ABI (`engine/include/flylink_engine.h`):**
  - `flylink_create()` / `flylink_destroy()`
  - `flylink_open_capture_window(title, width, height, borderless)` / `flylink_show_capture_window(visible)`
  - `flylink_start_stream(video_port, audio_port, control_port, config)` / `flylink_stop_stream()`
  - `flylink_set_canvas_mode(mode)` (`FIT_16_9`, `FILL_16_9`, `NATIVE_FOLLOW`)
  - `flylink_set_color_filter(FilterParams)`
  - `flylink_set_audio_params(gain, muted, sync_offset_ms)`
  - `flylink_start_recording(output_path_mkv)` / `flylink_stop_recording()`
  - `flylink_enable_replay_buffer(seconds)` / `flylink_save_replay(output_path_mkv)`
  - `flylink_take_screenshot(output_path_png, apply_filter)`
  - `flylink_get_stats(EngineStats*)`
- **Pinned `scrcpy-server` Protocol Client (`scrcpy_protocol.cpp`):**
  - Connects over ADB-forwarded TCP sockets, parses device & codec metadata (`H.264`/`H.265`/`AV1` + `Opus`/`AAC`/`FLAC`/`RAW`) and 12-byte packet framing (`pts`, config, keyframe flags), caches SPS/PPS/VPS config packets, and runs a 2.5 s frame-stall watchdog.
- **Zero-Copy Hardware Decode + Persistent OBS Window (`video_decoder.cpp`, `d3d11_renderer.cpp`):**
  - FFmpeg `AV_HWDEVICE_TYPE_D3D11VA` decoding directly into GPU NV12/P010 textures with bounded 2-frame preview queue (drops stale frames for lowest latency without dropping recorder/replay packets) + automatic CPU fallback if needed.
  - Persistent borderless Direct3D 11 window (`Flylink Studio • Gameplay`) that **stays alive during disconnects** (shows clean *Reconnecting…* frame so OBS Window Capture never breaks), cursor-free, with fixed 16:9 canvas (**Fit / Fill / Native**) that handles portrait ↔ landscape rotation purely via GPU viewport transforms.
- **0 ms GPU HLSL Color Filters (`filter_shader.hlsl`):**
  - Single-pass pixel shader: NV12→RGB + **Digital Vibrance**, **Shadow Visibility Lift**, **Contrast-Adaptive Sharpening**, **Contrast**, **Brightness**, **Gamma**, and **Color Temperature**.
  - Built-in gaming presets (**Original**, **Esports Vivid**, **Vibrant HDR**, **Night Visibility**, **Cinematic Warm**, **Custom**) applied live to the OBS capture window at zero CPU cost.
- **WASAPI Audio Engine + Adaptive Clock-Drift Sync (`audio_engine.cpp`):**
  - Decodes to canonical **48 kHz stereo float32**, maps audio & video PTS to a shared monotonic `QueryPerformanceCounter` timeline, and applies micro-resampling (`swr_set_compensation`) to keep 3-hour streams within **≤ 20 ms drift**.
  - Event-driven WASAPI render (`AUDCLNT_STREAMFLAGS_EVENTCALLBACK`), manual **A/V Sync Offset** (`-250..+250 ms`), volume gain/mute, live stereo peak metering, and silence-duration watchdog.
- **Crash-Resistant MKV Recorder & Instant Replay (`mkv_recorder.cpp`, `replay_buffer.cpp`, `screenshot.cpp`):**
  - Direct raw-packet muxing to **Matroska (`.mkv`)** with periodic flush and automatic segmentation on reconnect/resolution change — zero extra phone encoding and crash-safe.
  - Compressed packet ring buffer (**30 s / 60 s / 120 s**, ~150 MB RAM for 60 s @ 20 Mbps) that locates the earliest IDR keyframe, prepends cached codec config, and saves a decodable clip in **≤ 2 seconds**.
  - Async full-resolution **PNG Screenshot** directly from a GPU staging texture (with optional filter toggle).

### Stage 2 — Self-Healing Connection, Audio Diagnostics & Telemetry (`studio/FlylinkStudio/Services/`)
- **Managed ADB & Plug-and-Play Diagnostics (`AdbManager.cs`, `SessionSupervisor.cs`):**
  - Uses bundled `tools/adb.exe` without killing existing developer ADB servers on port 5037.
  - Detects USB plug/unplug, unauthorized state, charge-only cables, missing drivers, and OEM-specific hints (Xiaomi/HyperOS, Samsung, iQOO/Vivo, Realme/OPPO) **only when relevant**.
  - Supports **USB**, **1-click USB → Wi-Fi (`adb tcpip 5555`)**, and **Android 11+ Wireless Debugging (`adb pair` + mDNS `_adb-tls-connect._tcp` auto-discovery)**.
  - Cleans up any orphaned `scrcpy-server` process on the phone before relaunching (preventing Android DMA-BUF leaks across repeated reconnects) and auto-recovers within **≤ 5 seconds** while keeping the OBS window open.
- **Gaming Audio Compatibility Engine (`AudioProfileStore.cs`):**
  - 5 user-friendly modes: **PC Monitoring (`output`)**, **Phone + PC Dual Audio (`playback --audio-dup`, Android 13+)**, **Squad Mic Safe Mode**, **Bluetooth Fallback Guide**, and **Video Only**.
  - Interactive **4-step Pre-Stream Audio Test Wizard** (Game Audio → PC Mic → Squad Mic Test → OBS Double-Audio check) saved per `Phone Model + Android Build + Audio Mode`.
- **Honest Device Health Telemetry (`TelemetryService.cs`):**
  - Polls `dumpsys battery` & `dumpsys thermalservice` every 2 s for **Battery %**, charging state, **Battery Temperature (°C)** (amber > 40°C, red > 43°C), and **OS Thermal Status**, with optional hysteresis-based thermal quality step-down.
- **Global Hotkeys & Fast Shorts Exporter (`HotkeyService.cs`, `ClipExportService.cs`):**
  - Global hotkeys: `Ctrl+Shift+R` (Record), `Ctrl+Shift+S` (Save Replay Clip), `Ctrl+Shift+P` (Screenshot).
  - 1-click lossless **MKV → MP4 remux** and **Fast 9:16 Vertical Shorts/Reels Exporter** (trim + crop + optional blurred background + optional color filter via hardware-accelerated `ffmpeg`).

### Stage 3 — Dark-First Production Console UI (`studio/FlylinkStudio/Views/`)
- **Studio Tab:** Device connection bar, **Record / Save Clip / Screenshot / OBS Window** controls, 6 quality presets (**Battery Saver 720p30** through **Extreme 1080p120** + H.264/H.265/AV1), **Color Filters** panel, **Audio Mixer** + sync offset + meter, **Performance & Device Health HUD** (Capture/Decode/Render FPS, Latency, Bitrate, Battery Temp, Replay Buffer MB, `OBS Ready`), plus optional toggles for **PC Control** (off by default with anti-cheat caution), **Turn Screen Off**, and **Phone as HD Webcam** (`--video-source=camera`).
- **Clips & Recordings Tab:** Browse recordings, Instant Replays, and screenshots; 1-click remux, trim & 9:16 Shorts export, or open folder.
- **Setup & Settings Tab:** Guided USB & Wireless Debugging wizard, Audio Compatibility Wizard, OBS Setup Guide, hotkey editor, storage/disk-space guard, and system tray controls.

### Stage 4 — Packaging, Licensing & CI
- Update `packaging/build.ps1` (`Icon`, `Engine`, `Studio`, `Check`, `Installer`, `All`, keeping `&`-safe `subst.exe` mapping).
- Update `packaging/Flylink.iss` to bundle `FlylinkStudio.exe`, `flylink_engine.dll`, FFmpeg DLLs, `tools\adb.exe`, `tools\scrcpy-server`, `tools\ffmpeg.exe`, `THIRD_PARTY_NOTICES.txt`, and `SetupIconFile=..\studio\FlylinkStudio\Assets\flylink.ico`.
- Update `.github/workflows/build.yml` for C++20 + .NET 10 + Inno Setup CI.

---

## 6. Verification Plan & Release Gates

### Automated Tests
- **C++ (`ctest --output-on-failure`):** `scrcpy` header/packet parser, replay ring-buffer keyframe alignment & flush, crash-interrupted MKV playability check via `ffprobe`, audio drift-compensation math, and HLSL shader compilation (`D3DCompile`).
- **C# (`dotnet test`):** ADB state/error parser, `SessionSupervisor` reconnect & orphan-server cleanup logic, `TelemetryService` battery/thermal parsers, `AudioProfileStore` persistence, and `ClipExportService` FFmpeg command builder.

### Physical-Device & Release Gates
1. **Branding:** Verify crisp blue Flylink logo appears on `FlylinkStudio.exe`, Windows Taskbar, System Tray, OBS Capture Window, and `Flylink-Setup.exe`.
2. **Reconnect & OBS Survival:** Unplug/replug USB mid-match → OBS Capture Window stays alive (`100%` survival), stream recovers in **≤ 5 s**, phone portrait ↔ landscape rotation keeps 16:9 canvas stable.
3. **GPU Color Filters:** Toggle presets and live sliders during gameplay → instant visual update in OBS with **< 10% PC CPU**.
4. **Recording & Instant Replay:** Force-disconnect mid-recording → saved `.mkv` segment remains playable; trigger `Ctrl+Shift+S` → 60 s clip saves in **≤ 2 s** starting cleanly on a keyframe; export 9:16 Short cleanly.
5. **Audio & Endurance:** Run Audio Compatibility Wizard on BGMI/Free Fire (solo + squad mic); validate **≤ 20 ms progressive A/V drift** over 3 hours and zero orphaned `scrcpy-server` processes across repeated reconnect cycles.

---

## 7. Future Roadmap (Post-v1.0)
- **v1.1:** OBS WebSocket auto-scene/recording sync, Stream Deck plugin, local-network mobile web remote for Save Clip / Record, validated 90/120 FPS OEM profiles.
- **v2.0:** Native OBS Studio C/C++ shared-texture source plugin, optional lightweight Kotlin companion app (for non-ADB fallback or phone-side clip triggers), virtual camera output for TikTok Live Studio, and PC-side automatic highlight detection.

---

## 8. Open Questions Before Starting Implementation
1. **Legacy v1 preservation:** Confirm tagging commit `43a360b` as `v1-legacy-transfer` and removing the old file/text/Flutter/backend folders from `main`.
2. **FFmpeg licensing:** Start with `Gyan.FFmpeg.Shared` (GPLv3, instant `winget` install) for development, or build/use LGPL-only FFmpeg from day one.
3. **Any UI or feature tweaks** before starting Stage 0 & Stage 1.
