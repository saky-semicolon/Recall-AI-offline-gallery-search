<p align="center"><img src="docs/images/logo.png" width="112" alt="Recall AI logo"></p>
<h1 align="center">Recall AI</h1>

![Search your photos in plain words. Two phones show the welcome screen and a search for mountain.](docs/images/banner.png)

Find photos on your phone by describing them. Everything runs on the device: the
Android app has no network permission, so the system itself prevents uploads.

- **Describe a photo:** "a dog running in the grass"
- **Find words in a photo:** screenshots, receipts, documents (on-device OCR)
- **Filter in plain words:** "receipts from last month", "photos taken in Paris"
- **Search with an image**, or "Find similar" on any photo
- **Indexes by itself**, including while the app is closed and after a restart

> **Not for commercial use.** The source code is MIT licensed, but the AI model the app
> needs (Apple's MobileCLIP2-S2) allows non-commercial research only. The model is not in
> this repository; a script downloads it.


## Project Demo

<div align="center">

<a href="https://github.com/saky-semicolon/Recall-AI-offline-gallery-search/blob/main/Recall%20AI-Intro.mp4">
<img src="https://img.shields.io/badge/Watch%20Recall%20AI%20Demo-2563EB?style=for-the-badge&logo=youtube&logoColor=white" alt="Watch Recall AI Demo"/>
</a>

</div>


## Screenshots

| Welcome | Learning your photos | Searching "mountain" | Settings |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/welcome.png" width="200" alt="Welcome screen with example searches and privacy promises"> | <img src="docs/screenshots/indexing.png" width="200" alt="Home screen while photos are being analysed, two of three done"> | <img src="docs/screenshots/search.png" width="200" alt="Search for mountain, with two landscape photos under Best matches"> | <img src="docs/screenshots/settings.png" width="200" alt="Settings screen with index, privacy and about sections"> |

## Status

Version 1.1.1, Android 7.0 or later. Tested on an Android 15 emulator, **not yet on a
physical phone**.

- Queries work in English, and text recognition reads Latin script only.
- Search makes mistakes: in testing, about 90% of "Best matches" were correct.
- There is no app lock, and a shared photo may still contain its location.

See [test results and limits](docs/TEST_RESULTS.md).

## Download for testing

**[Download the test APK from GitHub Releases](https://github.com/saky-semicolon/recall-ai-offline-gallery-search/releases)**,
or from [Google Drive](https://drive.google.com/drive/folders/1LNmc8Ls52u4SneuJoO6WOyRAgG_CbnxM?usp=sharing).
The file is `recall-ai-1.1.1-arm64.apk`, 188 MB, for almost every recent Android phone.

- **For non-commercial research testing only.** The APK contains a modified copy of Apple's
  model. Apple Machine Learning Research Model is licensed under the Apple Machine Learning
  Research Model License Agreement ([full text](assets/model/LICENSE.txt),
  [changes made](THIRD_PARTY_NOTICES.md)).
- Android will warn about an unknown app, because it does not come from the Play Store.
- Found a problem? Open an issue with your phone model, Android version and what happened.
  Please do not post private photos.

## Build it yourself

You need Flutter (Dart 3.14.3 or later), the Android SDK,
JDK 21 and Python 3.11.

```sh
# 1. Download and convert the AI model (once)
python3 -m venv .venv
.venv/bin/pip install -r tools/requirements.txt
.venv/bin/python tools/prepare_assets.py --model-only

# 2. Build the app
flutter pub get
flutter build apk --release --split-per-abi
```

Install `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`, which suits almost every
recent phone. More detail: [docs/BUILD.md](docs/BUILD.md).

## How it works

![A photo goes through the image AI and the text reader into an encrypted index. A search is understood, compared with every photo, and returns the best matches.](docs/images/how-it-works.png)

The image AI is MobileCLIP2-S2, which gives photos and sentences comparable 512-number
vectors. The text reader is ML Kit, and its words go into an SQLite full-text index (FTS5).
A result's score combines vector similarity with matching words.

| Folder | Contents |
|---|---|
| `lib/gallery` | Photo access and analysis |
| `lib/ml` | Tokenizer, encoders, document classifier |
| `lib/indexing` | Incremental indexer, background work |
| `lib/data` | Encrypted index, key storage, place lookup |
| `lib/search` | Query parser, ranking, search isolate |
| `lib/ui` | Screens |
| `packages/recall_media` | Kotlin: decoding, OCR, photo access, gallery watcher |
| `tools` | Rebuilds the model and place data |

The index is encrypted with a random 256-bit key protected by Android Keystore, and is
excluded from backups. Photos are never modified. Thumbnails are cached in the
app's private storage.

More: [build](docs/BUILD.md), [model evaluation](docs/MODEL_EVALUATION.md),
[test results and limits](docs/TEST_RESULTS.md).

## Licence

The source code is under the [MIT licence](LICENSE). The AI model, place data and libraries
have their own terms: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Made with love & coffee by Saky ☕
