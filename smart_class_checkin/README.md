# Smart Class Check-in & Learning Reflection App

Flutter MVP for classroom attendance validation and learning reflection.

The app validates participation using:
- GPS location verification
- Classroom QR scan
- Pre-class and post-class reflection forms

## Current Feature Set

- Login gate restricted to `@lamduan.mfu.ac.th`
- Home, Check-in, Finish Class, and Reflection Engine pages
- Check-in flow: GPS + timestamp -> QR scan -> pre-class survey
- Finish flow: QR scan -> GPS + timestamp -> post-class summary
- Classroom location pinning:
	- use current GPS location
	- or manually enter latitude/longitude
- Fixed GPS validation radius: `120m`
- QR fallback:
	- manual text input
	- generated QR preview from entered text
- Local MVP persistence:
	- SQLite (mobile/desktop)
	- SharedPreferences (web)

## Tech Stack

- Flutter
- Firebase Core (bootstrap-ready)
- Cloud Firestore (optional/future cloud usage)
- Geolocator
- Mobile Scanner
- QR Flutter
- SQFlite + SharedPreferences

## Installation

1. From project root:

	 flutter pub get

2. Validate toolchain:

	 flutter doctor

## Run

### Web server

flutter run -d web-server --web-hostname 127.0.0.1 --web-port 8084

Open:

http://127.0.0.1:8084

### Other targets

flutter devices
flutter run -d <device-id>

### Quality checks

flutter analyze
flutter test

## Firebase Setup Notes

This MVP stores records locally by default. Firebase is initialized for compatibility and future cloud sync.

To enable full Firebase integration:

1. Create a Firebase project.
2. Add Android/iOS/Web apps in Firebase Console.
3. Run:

	 flutterfire configure

4. Ensure these config files exist:
	 - `android/app/google-services.json`
	 - `ios/Runner/GoogleService-Info.plist`
5. Enable Firestore in Firebase Console.

For web initialization via environment values, use `--dart-define` keys:
- `FIREBASE_API_KEY`
- `FIREBASE_APP_ID`
- `FIREBASE_MESSAGING_SENDER_ID`
- `FIREBASE_PROJECT_ID`
- optional: `FIREBASE_AUTH_DOMAIN`, `FIREBASE_STORAGE_BUCKET`, `FIREBASE_MEASUREMENT_ID`

## QR Payload Format

JSON example:

{"sessionId":"WEEK5-SEC1","room":"SCI-402","issuedAt":"2026-03-13T06:40:00Z"}

If non-JSON text is scanned, it is treated as a plain `sessionId`.
