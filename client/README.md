# Codly Flutter Client

Mobile Flutter client (Android & iOS) for tracking competitive programming profiles, contest schedules, rivals, streaks, and AI contest analysis via the CpTracker FastAPI backend.

## Supported platforms
- **Profiles, Activity Hub & Contests:** Codeforces, LeetCode, CodeChef, AtCoder
- **Contest Analysis:** Codeforces, AtCoder, LeetCode (direct past-contest selection or Custom ID, with `#round` lookup on Codeforces)

## Run locally

From `client/` (the directory containing `pubspec.yaml`):

```sh
flutter pub get
flutter run
```

The app points to `https://cptracker-api.onrender.com` by default. To test against a local backend from the Android emulator (debug builds permit cleartext HTTP to `10.0.2.2`):

```sh
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

On a physical device, pass your host machine's reachable address via `API_BASE_URL`.

## Android toolchain
Configured for Gradle `9.3.1`, Android Gradle Plugin `9.1.1`, and Kotlin `2.4.10`.

## Firebase configuration

For Android builds, place your project's `google-services.json` in `android/app/`. For iOS builds, place `GoogleService-Info.plist` in `ios/Runner/`. Keep Firebase configuration, environment files, and signing keys local and untracked.

## Verification

```sh
flutter test
flutter analyze --no-fatal-infos
```
