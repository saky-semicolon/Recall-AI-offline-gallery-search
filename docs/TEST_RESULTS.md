# Test results (Android, 17 December 2026)

`flutter analyze`: no issues. `flutter test`: 60 of 60 pass.

Device tests ran on release builds on an Android 15 x86_64 emulator with about 360 images:
everyday photos, 40 receipts, screenshots, and one deliberately corrupt file.

Rows marked 1.1 were tested on version 1.1. The others were tested on 1.0, in code that
1.1 did not change.

| Check | Result |
|---|---|
| Five everyday example queries | Relevant results |
| 1.1: searches for things without text (zebra, dog, cat, skateboard, people eating) | Relevant; a few wrong photos among the best matches |
| 1.1: "a submarine" (none in the gallery) | "No close match" |
| 1.1: updating from 1.0 | All 480 photos analysed again by themselves, about 0.4 s each |
| Classification | All 40 receipts filed as documents; only the corrupt file unreadable |
| Date and place filters ("last month", "in Paris") | Pass |
| Find similar, search with an image, share, details | Pass |
| Refused, limited and full photo access | Pass |
| Indexing continues after leaving the app | 279 of 279 photos finished in the background |
| New photo while the app is not running | Indexed in about 8 s |
| New photo after a restart, app never opened | Background worker ran within about 12 s |
| Leaving and returning quickly while indexing | Resumes |
| Erase data | Returns to the welcome screen; background jobs removed |
| Airplane mode, dark mode, 180% text size | Pass |
| Network permission in the APKs | None |

Performance on the emulator: about 0.45 s per photo, 490 MB peak memory while indexing.
On the desktop, searching 50,000 stored vectors took about 60 ms.

## Not verified

- **No physical phone was available.** Speed, battery use and heat are unknown.
- **The arm64 and armv7 APKs have not been run successfully.** The 1.0 arm64 APK crashed in
  this x86 emulator's arm translation, inside ONNX Runtime's CPU detection, where the
  emulator reports an AMD processor. The library is Microsoft's unmodified build, so this
  is very likely limited to the emulator, but a real phone has to confirm it.
- Android versions other than 15.

## Known limits

- The model licence allows non-commercial research only.
- Queries work in English. OCR reads Latin script only.
- The app does not recognise people: "me" is treated as "a person".
- Some phone makers stop background work aggressively. Opening the app always catches up.
