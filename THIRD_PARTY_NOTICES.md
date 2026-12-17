# Third-party notices

The [MIT licence](LICENSE) covers the Recall AI source code only. The parts below belong to
others and keep their own terms. The app lists the full licence texts of its Flutter
packages under Settings > Licences.

## AI model (not in this repository)

**MobileCLIP2-S2, by Apple.** Apple Machine Learning Research Model is licensed under the
Apple Machine Learning Research Model License Agreement
([full text](assets/model/LICENSE.txt)). It allows **non-commercial research only**.

`tools/prepare_assets.py` downloads the weights and modifies them: they are converted to
ONNX and stored as 16-bit floats (images) and 8-bit integers (text). An APK you build
contains this modified model, so the agreement applies to the APK too, and a copy of it
must go with the APK.

The script also downloads the CLIP tokenizer vocabulary, originally from
[OpenAI CLIP](https://github.com/openai/CLIP) (MIT).

## Place data

`assets/places/cities.tsv` is from [GeoNames](https://www.geonames.org), licensed under
[Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/).
Changes: reduced to cities with more than 15,000 inhabitants, with districts removed.

## Text recognition

**Google ML Kit** (`com.google.mlkit:text-recognition`) is a proprietary library under the
[ML Kit terms](https://developers.google.com/ml-kit/terms). It is downloaded by the build
and included in the APK.

## Main packages

| Package | Licence |
|---|---|
| Flutter, `material_ui`, `path`, `path_provider` | BSD 3-Clause |
| `battery_plus`, `flutter_secure_storage`, `share_plus` | BSD 3-Clause |
| `image_picker`, `photo_manager`, `photo_manager_image_provider` | Apache 2.0 |
| `flutter_onnxruntime`, ONNX Runtime | MIT |
| `google_mlkit_text_recognition` (wrapper only), `image`, `sqlite3`, `workmanager` | MIT |
| SQLite3 Multiple Ciphers | MIT |
