# Flylink Studio

Windows desktop console for Android game capture, monitoring, recording and OBS. Runs locally with USB debugging or Android Wireless debugging. No Flylink phone app, account, relay or watermark is required. This is a development build.

## Start a session

1. On Windows 10/11 x64, open `dist/Studio/Flylink-Setup.exe` or launch `out/studio/FlylinkStudio.exe` from the full published folder. The installer and build folder are local outputs.
2. On Android 11 or later, enable Developer options and USB debugging. Use a data cable, unlock the phone and approve only a computer you trust. If no device appears, check the cable, USB mode and manufacturer driver. The bundled ADB client shares the local ADB server with other developer tools.
3. Choose the device, quality and codec in **Studio**. Start with H.264 and 720p60 on slower devices. Choose **Audio only** for sound without a picture. Click **Start session**. A pinned scrcpy server runs temporarily on the selected device. Quality labels are targets. The actual stream follows the device aspect ratio and encoder capabilities.
4. In OBS, add Window Capture for **Flylink Studio • Gameplay**, disable cursor capture and use Application Audio Capture for FlylinkStudio.exe. Avoid capturing the same sound through Desktop Audio. Test a local recording before going live. OBS handles your YouTube stream.
5. Minimize the console to the tray during a match. Double-click its icon to return. **End session** stops automatic retries. Revoke debugging authorizations when you no longer trust the computer.

## Wireless capture

Prefer Android Wireless debugging on a trusted LAN. In **Setup**, enter the address and six-digit code from **Pair device with pairing code**. After pairing, use **Scan** or enter the separate connection address from the main Wireless debugging page and click **Connect**. Manual entry accepts IPv4 and port. If the address or port changes, end the old session and select the new device.

**USB to Wi-Fi** is an optional legacy ADB TCP mode. It restarts the selected phone's ADB daemon on port 5555. Only enable it on a private network you control. Return to USB mode with `adb -s ADDRESS:5555 usb` or restart the phone. Disable Wireless debugging when finished.

## Controls and media

The top-left buttons collapse the sidebar and open Studio utilities. The sun or moon switches themes and saves the choice on this computer. The bell and the bottom **Activity** button show recent session events. Press Escape to close the drawer. It keeps up to 100 entries in memory and clears them when Studio closes.

The console starts in dark mode. It bundles Inter, Plus Jakarta Sans and JetBrains Mono for offline use. Theme colors are in `studio/FlylinkStudio/Dark.xaml` and `Light.xaml`, and reusable control styles are in `Controls.xaml`.

- **Audio** defaults to PC monitoring. Android 13+ dual and squad modes request playback duplication. Squad mode leaves voice input on the phone and provides a compatibility checklist. Bluetooth guidance uses PC monitoring through the default Windows audio endpoint. Support depends on Android, game capture policy, headset routing and device firmware. A Windows microphone is not injected into a game. The checklist stores your own test results per model, build and mode under Local AppData.
- **Monitor** gain, mute, sync and color presets affect live output. Positive sync values delay sound. Negative values delay video. Queue measures decoded frame wait on the PC. It excludes phone encoding, transport and display scanout. OBS sees the shader output. Original MKVs and replay files keep source packets, independent of the live mixer and filters.
- **Fit** preserves the whole frame on a 16:9 surface. **Fill** crops it. **Native** follows the source dimensions. Drag the gameplay window to reposition it with PC control off. Mouse control is opt-in. Check your game's input policies. Phone camera mode requires Android 12+ and serves as a capture window for OBS.
- **Record** (Ctrl+Shift+R) arms an MKV at the next video keyframe. Reconnects and resolution changes create separate segments. **Save clip** (Ctrl+Shift+S) writes a keyframe-aligned replay, which can be shorter than the configured duration. A source change can produce two files. The buffer is bounded and cleared at session end. **Screenshot** (Ctrl+Shift+P) requests a source-resolution PNG. Customize these keys in Setup.
- **Clips** lists files in the Windows Videos folder under Flylink Studio. Refresh after taking a screenshot. Use **Save as MP4** on a finished compatible MKV. **Export 9:16 video** tries NVENC, Quick Sync and AMF before software H.264. It can crop or fit over blur, adjust color and trim in seconds. A 512 MiB free-space guard applies to new captures and exports. Allow additional room for long recordings.
- **Thermal guard** steps down to 720p60 after three battery readings above 43 °C and restores the selected preset after 15 readings below 40 °C. Readings normally arrive every two seconds. Each change restarts capture. Battery temperature and OS thermal severity are separate. Unavailable data stays blank.

## Build on Windows

Install Git, .NET SDK 10, VS 2022 with Desktop development with C++, CMake and a Windows SDK, plus Inno Setup 6. Use PowerShell from the project root.

```powershell
winget install --id Genymobile.scrcpy --version 5.0.1 --exact
winget install --id Gyan.FFmpeg.Shared --version 9.1 --exact
.\packaging\build.ps1 All
```

Restart the shell if new tools are missing from PATH. Alternatively set `FLYLINK_FFMPEG` to the shared build root containing bin, lib and include. The build checks the server version and SHA-256. It uses a temporary drive mapping when the checkout path contains an ampersand.

| Target | Output |
| --- | --- |
| Icon | Seven-size Windows icon |
| Engine | Native DLL and test executable |
| Studio | Self-contained Windows x64 app in `out/studio` |
| Check | Native and managed tests, then Studio |
| Installer | Studio and local installer |
| All | Tests, Studio and installer |

`engine/` contains the C ABI, socket protocol, FFmpeg decoder and muxer, D3D11 renderer and WASAPI monitor. `studio/FlylinkStudio/` contains the WPF console, ADB supervisor, clip tools and settings. Launch from the published directory so the native DLL, shader, FFmpeg and tools are present.

## Verification and release status

The native fixture streams synthetic H.264 and stereo PCM over loopback, delays the first frame, tests a stall and reconnects with Opus audio only. It compiles the shader, renders frames, saves a PNG, records and replays MKV, verifies decoding and probes a truncated file. Managed tests cover discovery, options, device health, retry timing, process ownership, preferences, ABI sizes and export arguments.

For optional end-to-end checks, start a dedicated disposable Android emulator. After building Studio run `dotnet run --project studio/EmulatorCheck -c Release -- emulator-5582` with its actual serial. This captures the emulator display and audio, terminates the test's own Android server to test recovery, then saves local files under `out/emulator`. Never run this against private content.

Before release, verify USB and Wi-Fi on physical Android 11–16 phones, orientation, camera, OEM audio restrictions, game/squad mic behavior, OBS survival, disk errors, repeated reconnects and cleanup. Measure end-to-end latency, CPU, 60-second clip save time, reconnect time and three-hour drift. Performance targets in the [plan](plan/FLYLINK_STUDIO_IMPLEMENTATION_PLAN.md) are acceptance criteria pending device measurements.

This local build is unsigned. Review [third-party notices](THIRD_PARTY_NOTICES.txt), the GPL-enabled FFmpeg build, corresponding-source requirements, platform tool redistribution and the project license before publishing. CI builds and checks locally on the runner and does not publish binaries.

The older transfer project is preserved at local tag `v1-legacy-transfer` (43a360b). Its app, backend and infrastructure directories are excluded from Studio builds.
