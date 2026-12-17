import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:recall_media/recall_media.dart';

/// Width and height of the vision model's input.
const modelSide = 256;

/// A photo reduced to what the index needs.
class PhotoContent {
  const PhotoContent({required this.rgb, required this.text, this.textError});

  /// `modelSide * modelSide * 3` bytes.
  final Uint8List rgb;
  final String text;

  /// Why [text] is missing, if recognition failed. Worth another try later.
  final String? textError;
}

/// Why a photo could not be read.
class PhotoUnreadable implements Exception {
  const PhotoUnreadable(this.reason, {this.gone = false});
  final String reason;

  /// The photo was deleted or access to it was withdrawn.
  final bool gone;

  @override
  String toString() => 'PhotoUnreadable: $reason';
}

/// Decodes photos and reads their text.
abstract interface class PhotoAnalyzer {
  factory PhotoAnalyzer.forPlatform() =>
      Platform.isAndroid ? const _AndroidAnalyzer() : _AppleAnalyzer();

  Future<PhotoContent> analyzeAsset(String assetId);

  /// Decodes an image file for use as a visual query, without OCR.
  Future<Uint8List> readFile(String path);

  /// Frees native resources until the next call.
  Future<void> release();
}

class _AndroidAnalyzer implements PhotoAnalyzer {
  const _AndroidAnalyzer();

  @override
  Future<PhotoContent> analyzeAsset(String assetId) async {
    final photo = await _analyze(
      'content://media/external/images/media/$assetId',
      ocr: true,
    );
    return PhotoContent(
      rgb: photo.rgb,
      text: photo.text,
      textError: photo.textError,
    );
  }

  @override
  Future<Uint8List> readFile(String path) async =>
      (await _analyze(Uri.file(path).toString(), ocr: false)).rgb;

  Future<AnalyzedPhoto> _analyze(String uri, {required bool ocr}) async {
    try {
      return await RecallMedia.analyze(uri, side: modelSide, ocr: ocr);
    } on PlatformException catch (e) {
      throw PhotoUnreadable(
        e.message ?? e.code,
        gone: e.code == 'not_found' || e.code == 'no_access',
      );
    }
  }

  @override
  Future<void> release() => RecallMedia.release();
}

/// PhotoKit renders the photo; ML Kit needs it as a file to read its text.
class _AppleAnalyzer implements PhotoAnalyzer {
  TextRecognizer? _recognizer;

  @override
  Future<PhotoContent> analyzeAsset(String assetId) async {
    final asset = await AssetEntity.fromId(assetId);
    if (asset == null) throw const PhotoUnreadable('not found', gone: true);
    final longSide = math.max(asset.width, asset.height);
    final shortSide = math.max(1, math.min(asset.width, asset.height));
    final scale = math.min(1.0, math.max(1600 / longSide, 720 / shortSide));
    final jpeg = await asset.thumbnailDataWithSize(
      ThumbnailSize(
        math.max(1, (asset.width * scale).round()),
        math.max(1, (asset.height * scale).round()),
      ),
      quality: 92,
    );
    if (jpeg == null) throw const PhotoUnreadable('no image data');

    final folder = await getTemporaryDirectory();
    final file = File(p.join(folder.path, 'recall_ocr.jpg'));
    try {
      await file.writeAsBytes(jpeg, flush: true);
      var text = '';
      String? textError;
      try {
        final recognizer = _recognizer ??= TextRecognizer();
        text = (await recognizer.processImage(InputImage.fromFile(file))).text;
      } on PlatformException catch (e) {
        textError = e.toString();
      }
      return PhotoContent(
        rgb: await _squareInBackground(jpeg),
        text: text,
        textError: textError,
      );
    } finally {
      if (file.existsSync()) file.deleteSync();
    }
  }

  @override
  Future<Uint8List> readFile(String path) async =>
      _squareInBackground(await File(path).readAsBytes());

  static Future<Uint8List> _squareInBackground(Uint8List bytes) async {
    final command = img.Command()
      ..decodeImage(bytes)
      ..bakeOrientation()
      ..copyResize(
        width: modelSide,
        height: modelSide,
        interpolation: img.Interpolation.average,
      )
      ..convert(numChannels: 3);
    final image = await command.getImageThread();
    if (image == null) throw const PhotoUnreadable('unsupported format');
    return image.getBytes(order: img.ChannelOrder.rgb);
  }

  @override
  Future<void> release() async {
    await _recognizer?.close();
    _recognizer = null;
  }
}
