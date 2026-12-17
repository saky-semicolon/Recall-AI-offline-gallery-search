# Building for Android

Needs Flutter (Dart 3.14.3 or later), the Android SDK, and **JDK 21**. With JDK 17,
Android's lint step crashes (`NoSuchMethodError ... List.removeLast`).

## Model files (do this first)

The model is not in the repository because of its licence. Without it, the app and some
tests do not work. With Python 3.11:

```sh
python3 -m venv .venv && .venv/bin/pip install -r tools/requirements.txt
.venv/bin/python tools/prepare_assets.py --model-only
```

This downloads Apple's PyTorch weights, checks their digest, converts them and compares the
result with the original. PyTorch makes the install large. Without `--model-only`, the
script also refreshes the place data, which is already in the repository.

A changed model gets a new version in `manifest.json`, and the app then analyses all
photos again by itself.

## App

```sh
flutter config --jdk-dir /path/to/jdk-21
flutter pub get
flutter analyze && flutter test
flutter build apk --release --split-per-abi
```

APKs are written to `build/app/outputs/flutter-apk/`. The first build downloads
dependencies; the app itself never does.

## Signing

Without `android/key.properties`, release builds are signed with your debug key, which is
fine for trying the app. To use your own key, create `android/key.properties`:

```properties
storeFile=recall-release.jks
storePassword=...
keyAlias=...
keyPassword=...
```

`storeFile` is relative to `android/`. Git ignores both files. **Back them up:** an update
signed with another key cannot be installed over the app.

## Release-only pitfall

Always test text search in a *release* build. ML Kit creates its components by
reflection, and without the `ComponentRegistrar` rule in
`android/app/proguard-rules.pro` OCR fails on every photo while debug builds work.
