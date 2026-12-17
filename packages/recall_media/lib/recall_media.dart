import 'package:flutter/services.dart';

/// The result of decoding one photo.
class AnalyzedPhoto {
  const AnalyzedPhoto({required this.rgb, required this.text, this.textError});

  /// `side * side * 3` bytes, row-major RGB, centre-cropped.
  final Uint8List rgb;

  /// Text recognised in the photo. Empty when there is none, or when OCR was
  /// not requested.
  final String text;

  /// Why the text could not be read, if recognition failed.
  final String? textError;
}

/// Decodes a photo once, natively, for both the vision model and OCR.
///
/// Calls run one at a time on a background queue, never on the UI thread, and
/// nothing is written to disk.
class RecallMedia {
  static const _channel = MethodChannel(
    'recall_media',
    StandardMethodCodec(),
  );

  /// [uri] is a `content://` or `file://` URI.
  static Future<AnalyzedPhoto> analyze(
    String uri, {
    required int side,
    required bool ocr,
  }) async {
    final result = await _channel.invokeMapMethod<String, Object?>('analyze', {
      'uri': uri,
      'side': side,
      'ocr': ocr,
    });
    return AnalyzedPhoto(
      rgb: result!['rgb']! as Uint8List,
      text: result['text']! as String,
      textError: result['textError'] as String?,
    );
  }

  /// "full", "selected" or "none". Never prompts, and works in a background
  /// worker, where there is no activity.
  static Future<String> access() async => (await _channel.invokeMethod<String>('access'))!;

  /// Runs the Workmanager task [task] after every change to the gallery, also
  /// when the app is closed and after a restart of the phone.
  static Future<void> watchGallery({required String task, required bool chargingOnly}) =>
      _channel.invokeMethod<void>('watchGallery', {
        'task': task,
        'chargingOnly': chargingOnly,
      });

  static Future<void> unwatchGallery() => _channel.invokeMethod<void>('unwatchGallery');

  /// Frees the text recogniser until it is needed again.
  static Future<void> release() => _channel.invokeMethod<void>('release');
}
