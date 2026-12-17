# Flylink

Flutter companion for one Android phone and one Windows PC. This is a development build. The desktop application, live capture and public internet hosting need validation on real systems before distribution.

## Try it

1. Open Flylink on both devices. On Windows select **Show QR code**. On the phone choose **Pair device** and select the nearby PC or scan the QR. The local QR contains a private IPv4 address and port. Choose the right adapter on a multi-network PC. The PC must accept incoming connections on its private network.
2. Compare the six verification digits on both devices. If they differ, cancel. Approve on both. Subsequent connections can recognize the saved device. Use Settings → Forget to remove trust. Discovery uses mDNS and connecting requires a route between the two devices.
3. Paste text or drop files on Home. On Android you can also choose Flylink in the system Share menu. Review the selection in Transfer and send. Accept files on the receiver. To resume after disconnection, pair again and retry the same unchanged file. Partial data is identified by SHA-256. Text stays in memory during the app session. The history database contains metadata, including filenames and device names.
4. Files land in Downloads/Flylink on Windows or private app documents on Android. Open Android files from History before clearing it. Use Ctrl+O to select files, Ctrl+Enter to send the current draft, Esc to cancel pairing. Right-click the Windows tray icon for Show, Hide or Quit.
5. For different networks, configure the same secure pairing service in Settings. One device creates an internet code and the other enters or scans it. Codes expire after five minutes. Internet sessions only support notes and files.

## Gaming and OBS

- **USB** requires a current [official scrcpy installation](https://github.com/Genymobile/scrcpy/blob/master/doc/windows.md) and its bundled dependencies. Put scrcpy.exe on PATH or under tools beside flylink.exe. Authorize one USB debugging device, open Stream on Windows, select the mode and start USB. This delegates capture and playback to scrcpy with remote input disabled. Its audio requires Android 11 or later. Revoke USB debugging authorization when done. Only authorize a computer you trust.
- **Wi-Fi** starts from Stream on the paired phone. Confirm Android's projection prompt and audio permission. Android 10+ allows playback capture for eligible apps. Some games, calls and protected content may produce silence or blank video. Audio Only creates no virtual display or video encoder and never opens a microphone source. The phone may keep playing sound. Use the persistent Stop action to end sharing.
- Wi-Fi audio is 48 kHz stereo 16-bit PCM delivered over an encrypted WebRTC data channel to a shared WASAPI stream on the default Windows output. The presets set the initial playback buffer. They do not measure latency. Phone and PC use the same connection for files and streaming, with a smaller outstanding file window during streaming.
- Wi-Fi video uses MediaCodec AVC. Put [ffplay.exe](https://ffmpeg.org/download.html) on PATH or under tools beside flylink.exe. Select orientation before starting. Restart sharing to reconfigure the capture dimensions. The viewer is external. This path currently has no dedicated A/V clock correction, automatic quality adaptation or guarantee of hardware decoding.
- Follow the [OBS application audio guide](https://obsproject.com/kb/application-audio-capture-guide). Capture Flylink for Wi-Fi audio and scrcpy for USB. Avoid duplicate Desktop Audio. Use Window Capture for the picture and add your microphone separately. Check the game meter and a local test recording before going live. The app does not access a YouTube account.

## Build and check

Flutter 3.47.7, Android SDK 36 with NDK 28.2.13676358, JDK 17, Node 24. Windows requires Visual Studio Desktop development with C++, x64 MSVC, CMake tools, a Windows SDK and plugin symlinks enabled. For a checkout containing an ampersand use a temporary free drive letter, as some batch scripts split paths at that character.

From the repository root run `./packaging/build.ps1 -Target Check`. The other targets are `Android` for the debug APK, `Windows` for a release folder and `Installer` for an Inno Setup package. The helper temporarily maps an unused drive when required.

For individual commands in PowerShell, using an unused F drive:

```powershell
subst.exe F: (Get-Location).Path
Set-Location F:\app
flutter doctor -v
flutter pub get
flutter analyze
flutter test --dart-define=PREVIEWS=true
flutter build apk --debug
flutter build windows --release
Set-Location F:\
npm ci --prefix backend
npm run check --prefix backend
npm test --prefix backend
iscc packaging/Flylink.iss
Set-Location C:\
subst.exe F: /D
```

The widget tests can render Home previews in app/build/previews. These are test renders with desktop fonts. The Android output is app/build/app/outputs/flutter-apk/app-debug.apk. Run the Windows app from the entire app/build/windows/x64/runner/Release folder. The optional Inno Setup 6 script creates dist/Flylink-Setup.exe. Windows distribution requires the VC++ runtime. The installer does not install scrcpy or FFplay.

For a production Android build provide FLYLINK_KEYSTORE, FLYLINK_STORE_PASSWORD, FLYLINK_KEY_ALIAS and FLYLINK_KEY_PASSWORD as private environment variables. Build with flutter build appbundle --release. Without them the release is unsigned. Do not publish a debug APK. Configure Windows signing using your own certificate before distribution.

## Self-host internet pairing

Use an isolated Linux host with a public IPv4 address, Docker Compose and DNS. In infrastructure, create an untracked .env with DOMAIN and a random high-entropy TURN_SECRET. Start with docker compose up -d. Allow HTTPS and ACME on TCP 80/443, TURN on 3478 TCP/UDP and UDP 49160–49359 for relays. Restrict relay egress to public networks, blocking private, local, link-local, metadata and internal services at the firewall. Keep port 8787 loopback-only. The proxy overwrites X-Real-IP. Do not enable TRUST_PROXY for a directly exposed Node listener.

Use wss://your-domain/pair in Settings or set SIGNAL_URL with --dart-define at build time. Check /health, expiry, wrong codes and a forced TURN connection before launch. The server keeps rooms in process memory, limits connection attempts and issues short-lived TURN credentials. It stores no files. Relays incur bandwidth costs. Monitor quotas, rate limits, usage and uptime. Do not log pairing codes, media or clipboard data.

## Release gates

- Verify Android 10, 11, 14+ and at least two manufacturers with a physical Windows PC. Check notification and capture revocation, rotation, unsupported games, Wi-Fi reconnect, USB removal and more than one adapter.
- Test multiple files, empty files, cancellation, disk full, interruptions and retry of a 10 GB file. Verify SHA-256 on both devices. History clearing does not delete downloads. Uninstalling the phone app deletes its private files.
- Measure median and 95th percentile end-to-end delay with an external clocked audio impulse and visual flash over USB and Wi-Fi. The goals are 40/70 ms audio and 70/100 ms video respectively. Test 720p30, 1080p60, thermal throttling and two hours of OBS recording. Inspect drift, dropouts and memory. No latency figures have been measured yet.
- Run an independent security review of pairing, file handling and the relay deployment before opening it to the public. No live service or release credentials are included.
