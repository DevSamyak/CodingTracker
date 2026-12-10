# Krono Flutter client

Krono tracks competitive programming profiles, contest history, and coach reports using the CodingTracker API.

## Run locally

Install Flutter and run these commands from the directory containing `pubspec.yaml`:

```sh
flutter pub get
flutter run
```

The app uses the hosted API by default. To use a local backend from the Android emulator, run `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000`. On a physical device, use your backend’s reachable address.

## Firebase configuration

For Android builds, place your project’s `google-services.json` in `android/app/`. For iOS builds, place `GoogleService-Info.plist` in `ios/Runner/`. For web push, supply your project’s `web/firebase-messaging-sw.js` locally. Keep Firebase configuration, environment files, and signing keys on your machine.

Run `flutter test` to execute the client tests.
