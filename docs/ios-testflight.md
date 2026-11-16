# MMDB Vision: iPhone and TestFlight deployment

This guide covers physical-iPhone development and TestFlight distribution. A signed iOS app cannot be compiled on Windows. Use a physical Mac, a reputable cloud macOS machine, or a GitHub Actions macOS runner.

The repository's `.github/workflows/ios-build.yml` already performs an unsigned release build on macOS. That build verifies iOS compilation but is not an installable, signed TestFlight IPA. Keep signing certificates, provisioning profiles, App Store Connect API keys, and access tokens out of the repository and GitHub artifacts.

## Current iOS configuration

- Display name: `MMDB Vision`
- Bundle identifier currently configured in Xcode: `com.mmdbvision.mobile`
- Deployment target: iOS 15.0
- Signing style: automatic; no Apple team is committed to the repository
- Native plugin integration: Flutter Swift Package Manager
- Scene delegate, launch storyboard, orientations, and Flutter build variables remain unchanged

The bundle identifier must be globally unique and must exactly match the App ID and App Store Connect record. Change it in Xcode only if `com.mmdbvision.mobile` is unavailable or belongs to a different Apple Developer team.

## Native dependency audit

The versions locked by `mobile/pubspec.lock` have these iOS requirements:

| Dependency | Installed version | iOS notes |
| --- | --- | --- |
| `flutter_webrtc` | `1.6.2+hotfix.4` | Native minimum iOS 13; uses `WebRTC-SDK 150.7871.01`; camera privacy text is required. The app deliberately requests video with `audio: false`. |
| `speech_to_text` | `7.5.0` | Declares iOS 12 through Swift Package Manager and iOS 13 through CocoaPods; microphone and speech-recognition privacy text are required. |
| `geolocator` / `geolocator_apple` | `14.1.2` / `2.4.3` | Native minimum iOS 11; when-in-use privacy text is required. MMDB Vision does not use background location. |
| `flutter_tts` | `4.2.5` | Native minimum iOS 8; playback uses the iOS speech synthesizer and needs no microphone permission. |
| `http` | `1.6.0` | Pure Dart networking; App Transport Security still applies on iOS. |

Flutter 3.47 supports iOS 13 and later. The existing iOS 15 target is above every installed plugin minimum, so it is compatible and has not been raised.

MMDB Vision stops speech recognition before starting text-to-speech. Its WebRTC camera stream has audio disabled, so WebRTC does not compete for microphone capture. Speech playback, route changes, Bluetooth behavior, interruptions, and recognition must still be exercised on a physical iPhone.

## Local signaling from an iPhone

The signaling URL can be supplied as the non-secret compile-time
`MMDB_SIGNALING_URL` Dart define. Authentication is a separate requirement.
The current debug-only, app-private credential bridge is implemented only for
Android; an authenticated physical-iPhone session is therefore not yet a
supported workflow. Do not put an access token in a Dart define to work around
that limitation, because compiled values are recoverable from the app.

For the current development server:

```text
http://192.168.10.177:8080/webrtc/offer
```

The iPhone and backend computer must be on the same LAN, the backend must listen on a LAN-reachable interface rather than only `127.0.0.1`, and the host firewall must allow TCP port 8080 from the local network. iOS includes a local-network privacy prompt, and the plist permits only local networking rather than arbitrary insecure internet traffic.

The app rejects plain HTTP signaling in release mode unless `MMDB_ALLOW_INSECURE_HTTP=true` is deliberately supplied. Do not use that override for TestFlight. Production signaling should use HTTPS; use WSS only if signaling is later changed from the current HTTP POST exchange to WebSockets. Use a trusted TLS certificate, authentication, rate limiting, and TURN over TLS where restrictive networks require relay connectivity.

The current media path is preserved. The client places VP8 first with `setCodecPreferences`, verifies `VP8/90000` is present in its local SDP, and sends that offer to the Go endpoint. The installed iOS WebRTC SDK advertises VP8, but final codec negotiation must be confirmed on a physical iPhone against the deployed Go/FFmpeg pipeline.

## Run on a real iPhone from a Mac

1. Install the Flutter version used by CI, Xcode, and Xcode command-line tools. Run `flutter doctor -v` and resolve all iOS issues.
2. Connect and unlock the iPhone, tap **Trust** on both devices, and enable **Settings > Privacy & Security > Developer Mode** on the iPhone.
3. From the repository root, resolve dependencies and open the workspace:

   ```bash
   cd mobile
   flutter pub get
   open ios/Runner.xcworkspace
   ```

4. In Xcode select **Runner > TARGETS Runner > Signing & Capabilities**. Keep **Automatically manage signing** enabled, choose the real Apple team, and confirm the bundle identifier. No background-location capability is needed.
5. Select the connected iPhone once in Xcode so it can finish device preparation. Then list its Flutter device ID:

   ```bash
   flutter devices
   ```

6. A physical-iPhone run remains blocked until a short-lived user/session login
   or an iOS Keychain-backed development provisioning path is implemented. The
   signaling address itself may be supplied without a credential:

   ```bash
   BYPASS_PERMISSION_LOCATION_ALWAYS=1 flutter run -d <iphone-device-id> \
     --dart-define=MMDB_SIGNALING_URL=http://192.168.10.177:8080/webrtc/offer
   ```

   This can compile and open the app, but the protected WebRTC offer will
   correctly reject it until supported iOS authentication is present.

7. Accept camera and local-network access when starting the assistant. Accept microphone and speech-recognition access only when using spoken-question input. Request location from the location control and choose **Allow While Using App**.

A free personal Apple development team is sufficient for direct testing on personally registered devices, subject to Apple's free-provisioning limits. App Store Connect, TestFlight, and public distribution require paid Apple Developer Program membership.

## Create and upload a TestFlight build

These steps require a paid Apple Developer Program membership and an App Store Connect role allowed to create or upload builds.

1. In the Apple Developer portal, register an explicit App ID for the final bundle identifier.
2. In App Store Connect select **Apps > + > New App**, choose iOS, enter **MMDB Vision**, choose the registered bundle ID, enter a unique SKU, and create the record.
3. On the Mac, open `mobile/ios/Runner.xcworkspace`. Select the paid team, confirm automatic signing, display name, bundle identifier, iOS 15 target, version, and a build number that has never been uploaded for that version.
4. Configure a production HTTPS signaling endpoint. Do not embed a long-lived privileged backend secret in a TestFlight binary: Dart defines are recoverable from a shipped app. Use a user/session authentication flow or a short-lived, narrowly scoped token.
5. After production user/session authentication exists, build the signed IPA
   with only the non-secret endpoint compiled into it:

   ```bash
   read -r MMDB_PRODUCTION_SIGNALING_URL
   BYPASS_PERMISSION_LOCATION_ALWAYS=1 flutter build ipa --release \
     --build-name 1.0.0 \
     --build-number <new-build-number> \
     --dart-define=MMDB_SIGNALING_URL="$MMDB_PRODUCTION_SIGNALING_URL"
   unset MMDB_PRODUCTION_SIGNALING_URL
   ```

   Flutter writes the archive under `build/ios/archive/` and the exported IPA under `build/ios/ipa/`.
6. Open the `.xcarchive` in Xcode Organizer, choose **Distribute App > App Store Connect > Upload**, validate, and upload. Alternatively, upload the generated IPA with Apple's Transporter app. Never commit an export options file if it contains team-specific or sensitive values.
7. Wait for App Store Connect to process the build. Complete export-compliance answers and any required TestFlight metadata.

## Enable external TestFlight testing

1. Open **App Store Connect > Apps > MMDB Vision > TestFlight**.
2. Add the required beta app description, feedback email, contact information, review notes, and sign-in instructions if the app requires authentication.
3. Create an internal testing group and add the processed build for a small smoke test.
4. Create an external testing group, add the build, and add the required test information. The first external build must pass TestFlight App Review; later builds may also be reviewed.
5. After Apple approves the build for external testing, open the external group, select **Public Link**, enable it, optionally set tester/device/OS criteria and a tester limit, then choose **Copy Link**.
6. Open the copied link in a private browser window and confirm that it displays the real MMDB Vision TestFlight invitation. That copied URL, not a guessed or placeholder URL, is the only URL to encode in the installation QR.

## Generate and verify the QR code

On a Mac with Homebrew, install the offline QR encoder once:

```bash
brew install qrencode
```

Generate the QR only after the real public invitation has been copied from App Store Connect:

```bash
read -r TESTFLIGHT_PUBLIC_URL
case "$TESTFLIGHT_PUBLIC_URL" in
  https://testflight.apple.com/join/*) ;;
  *) echo "Not a TestFlight public invitation URL" >&2; exit 1 ;;
esac
qrencode -o mmdb-vision-testflight.png -s 12 -m 3 "$TESTFLIGHT_PUBLIC_URL"
unset TESTFLIGHT_PUBLIC_URL
```

Do not run the command with a placeholder or fabricated URL. Scan the resulting image with an iPhone before sharing it and confirm Safari opens the same approved MMDB Vision invitation.

On the tester's iPhone:

1. Install Apple's **TestFlight** app from the App Store.
2. Open Camera and scan the verified QR code.
3. Tap the banner, open the invitation in TestFlight, choose **Accept** if shown, then **Install**.
4. Launch MMDB Vision from TestFlight and complete the camera, local-network, microphone, speech-recognition, and location checks appropriate to the features being tested.

TestFlight builds expire after 90 days. Disabling the public link stops new people joining; it does not replace revoking or expiring a build when testing should end.

## macOS and CI options from a Windows-first team

- **Physical Mac:** Best for signing setup, Xcode troubleshooting, USB device testing, archives, and the first upload.
- **Cloud macOS machine:** Suitable for builds and uploads. Treat it as a sensitive signing machine, restrict access, use an ephemeral keychain where possible, and remove credentials after use. A remote Mac cannot replace final camera, microphone, speech, location, and LAN testing on a physical iPhone.
- **GitHub Actions macOS runner:** The existing `ios-build.yml` resolves packages, analyzes and tests Dart, validates `Info.plist`, and builds an unsigned iOS app. It deliberately has no signing secrets. A future signed-upload job would need an encrypted distribution certificate and private key, provisioning or automatic-signing configuration, and App Store Connect credentials stored as GitHub Actions secrets. Add that only after the Apple account owner has selected the signing strategy; do not create a duplicate workflow.

## Release checklist requiring macOS or hardware

- Run `plutil -lint ios/Runner/Info.plist` on macOS.
- Run `flutter analyze`, `flutter test`, and `flutter build ios --release --no-codesign` on macOS CI.
- Confirm Swift packages resolve in Xcode and `WebRTC-SDK` links for a device archive.
- Confirm camera preview and rear-camera selection on a physical iPhone.
- Confirm the local-network prompt and connection to the LAN signaling endpoint.
- Confirm VP8 appears in the offer and the Go service returns a compatible answer.
- Confirm English and Arabic TTS, spoken-question recognition, audio interruptions, Bluetooth routing, and the silent switch behavior.
- Confirm location is requested only after user action and no background-location capability is present.
- Archive, validate, upload, process, and install the signed build through TestFlight.

## Official references

- [Flutter: set up iOS development](https://docs.flutter.dev/platform-integration/ios/setup)
- [Flutter: build and release an iOS app](https://docs.flutter.dev/deployment/ios)
- [Apple: TestFlight overview](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)
- [Apple: upload builds](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)
- [Apple: local network privacy description](https://developer.apple.com/documentation/bundleresources/information-property-list/nslocalnetworkusagedescription)
- [Apple: local networking ATS exception](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking)
