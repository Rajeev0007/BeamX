# Roadmap

## v0.1: App foundation ✅
- [x] Modern responsive UI for phone, tablet and desktop
- [x] Light/dark themes and accent colours
- [x] Every setting adjustable, searchable, with export/import
- [x] Profiles: Battery Saver, Balanced, High Quality, Gaming, Movies
- [x] Nearby device discovery on the same Wi-Fi
- [x] Automatic builds for all 5 platforms, checksums, attestations

## v0.2: Streaming over Wi-Fi ✅
- [x] Pairing handshake: one-time 6-digit code, HMAC proof, approval prompt
- [x] Screen capture on Android (MediaProjection), Windows, macOS and Linux
- [x] WebRTC video with end-to-end encryption (DTLS-SRTP)
- [x] Quality control from the viewing device: resolution, FPS, bitrate, codec
- [x] Automatic quality adaptation to the network
- [x] Live stats overlay: resolution, FPS, bitrate, codec, ping
- [x] iPhone/iPad can view other screens
- [ ] iPhone/iPad screen sharing (needs native work: a ReplayKit broadcast
      extension with an App Group, which needs Apple signing)
- [x] Choose which monitor to share (asks when there are several)

## v0.3: Transfers and trust ✅
- [x] File transfer in both directions, with accept/decline, over the encrypted channel
- [x] Shared clipboard (text), with direction control in Settings
- [x] Trusted devices: reconnect without a code, remove any time in Settings
- [x] QR code pairing (scan on Android, iPhone/iPad and Mac)

## v0.4: Remote control ✅
- [x] Mouse and keyboard control of Windows, macOS and Linux (X11)
- [x] Touch control of Android: tap, long press, swipe, typing, Back/Home/Recents
- [x] Control from a phone or tablet: touch as mouse, on-screen keyboard
- [x] Consent: off by default, switchable any time on the shared device
- [x] Smaller Android APKs per phone type
- [x] Custom gesture shortcuts (three-finger swipes, in v1.1)
- [x] Control of a second monitor (follows the monitor you chose to share)

## v0.5: Sound ✅
- [x] Stream the system sound of Windows (WASAPI loopback) and Linux (PulseAudio / PipeWire)
- [x] Mute button on the viewing device
- [x] Turn sound off in Settings → Audio
- [ ] System sound from Android and macOS (needs native work: audio capture
      fed into the WebRTC plugin)
- [x] Microphone sharing (added in v0.10)

## v0.6: Extras ✅
- [x] Screenshots of the stream on every platform
- [x] Recording the stream to MP4 on Android, iPhone/iPad and Mac
- [x] Windows installer with Start menu entry and firewall rule
- [x] Linux .deb package
- [x] Phone hotspot and USB tethering connections, with discovery on every network

## v0.7: Connect anywhere ✅
- [x] Self-hostable internet server: relay + TURN + automatic HTTPS (server/)
- [x] 9-digit Internet ID, connect from anywhere with ID + pairing code
- [x] One-tap internet connect to trusted devices
- [x] Server tests in CI
- [x] Stronger password login (SRP) against devices pretending to be the host
- [x] Pairing codes over SRP too (v1.1)

## v0.8: ID + password access ✅
- [x] Permanent 9-digit ID on the main screen, with a Connect to ID box
- [x] Owner-set access password (PBKDF2, never stored or sent), lock after 5 wrong tries
- [x] Password connections start without the Allow prompt (optional)
- [x] Hidden devices: not listed anywhere, but reachable by exact ID
- [x] "Connect from anywhere" switch

## v0.9: Zero-setup internet ✅
- [x] "Connect from anywhere" works with no setup, through the free public PeerJS server
- [x] Your own server stays available for reliability and mobile networks (TURN)
- [x] Internet connections check that the answering device really owns the dialed ID

## v0.9.1: Every setting works
- [x] Keep stream window on top (computers)
- [x] Full screen button on the viewer (all platforms)
- [x] Scroll speed applies when controlling
- [x] Removed settings that couldn't work yet: encoder choice (the video
      library picks the hardware encoder), phone screen off while mirroring
      (Android doesn't allow apps to do this), connection type (BeamX always
      picks the best connection automatically)

## v0.10: Feature batch ✅
- [x] Media remote: play/pause, next, previous, volume, slides
      (Windows, Linux, Android; volume and Music/Spotify on Mac)
- [x] Touch gestures when controlling a computer from a phone: tap, hold-drag,
      two-finger scroll, two-finger tap = right-click, three-finger swipes
- [x] On-screen gamepad that presses keys (Arrows or WASD layout)
- [x] Microphone sharing from the viewing device, with mute
- [x] Save your own profiles
- [x] Drag and drop files to send (computers), choose the save folder
- [x] Screen rotation lock (phones)

## v1.0: First stable release ✅
- [x] Sharp quality: fixed phone resolution scaling, higher bitrate limits,
      fast start, smooth-frame-rate mode for 60+ FPS
- [x] Faster response: live touch on Android, separate input channel
- [x] Nearby devices appear reliably on Android (multicast lock)
- [x] Two Android editions: BeamX installs everywhere; BeamX Control can be
      controlled remotely (merged back into one APK in v1.1.2)
- [x] © Rajeev Development; About screen, NOTICE, publisher info in installers

## v1.0.1: Connection fixes ✅
- [x] Windows firewall rule covers Public networks (Windows 11 default)
- [x] Automatic two-device tests in CI: local network on Linux and Windows,
      and ID + password over the internet, streaming for a minute each
- [x] Version check between devices, clearer failure help with the log
- [x] Network path details in the diagnostics log

## v1.0.2: Quality checks, legal, credits ✅
- [x] Automatic quality test with a moving picture: resolution, bitrate,
      frame rate and live quality changes are checked on every build
- [x] Toolbar keeps full-size buttons and moves extras to a More menu
- [x] Terms of Service and Privacy Policy in the repo and the app, with a
      first-launch agreement and a footer on every main screen
- [x] Credit protection: GPL section 7 attribution terms, official-build
      check on Android

## v1.1: Safer logins, more of everything ✅
- [x] Password and pairing-code logins with SRP: a device pretending to be
      the host learns nothing it could guess them from
- [x] Remote control follows the monitor you share
- [x] Three-finger swipe shortcuts you can choose
- [x] Hindi and Spanish, with a language setting
- [x] Battery of the phone shown on the other device
- [x] Drawing on the shared screen, seen on both devices
- [x] Recording on Windows and Linux (with FFmpeg installed)
- [x] Linux AppImage, and a Flatpak manifest with every release for Flathub
- [x] Nothing is announced on the network before the Terms are accepted
- [x] Unit tests for the protocol, security, transfers and translations

## v1.1.2: Launch (current)
- [x] New glass look, liquid navigation, layouts for every screen size
- [x] Game controllers detected automatically and used for remote control
- [x] Sessions can't hang on "Connecting…"; tall phones and ultrawide
      monitors stream at sizes every encoder accepts
- [x] Connecting by ID through the BeamX server (with relay), built into
      official releases; relay settings for everyone else

## Later (needs native work)
- [ ] Phone notifications and messages on the PC (Android notification
      listener; Play Protect restricts it like the accessibility service)
- [ ] Calls through the PC (Bluetooth calling profiles)
- [ ] Phone as webcam, microphone or second monitor (virtual camera and
      display drivers on each computer system)
- [ ] iPhone screen sharing; Android and Mac system sound
- [ ] Drawing over the real screen outside the BeamX window (a see-through,
      always-on-top window on each system)
- [ ] Sound in Windows and Linux recordings
- [ ] More languages (add a column to app/tool/l10n/strings.tsv)
- [ ] Publish on Flathub (submit the manifest attached to a release)
