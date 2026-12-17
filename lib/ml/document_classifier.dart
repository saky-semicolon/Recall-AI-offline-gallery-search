import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'embedding.dart';

/// Tells photos of paper (receipts, passports, letters) from other photos.
///
/// It compares a photo's embedding with embeddings of descriptions of
/// documents and of everyday scenes, computed by tools/prepare_assets.py with
/// the bundled text encoder.
class DocumentClassifier {
  DocumentClassifier(this._documents, this._others);

  factory DocumentClassifier.parse(String source) {
    final data = jsonDecode(source) as Map<String, dynamic>;
    List<List<double>> read(String key) => [
      for (final row in data[key] as List)
        [for (final v in row as List) (v as num).toDouble()],
    ];
    return DocumentClassifier(read('document'), read('other'));
  }

  static Future<DocumentClassifier> load() async => DocumentClassifier.parse(
    await rootBundle.loadString('assets/model/document_prototypes.json', cache: false),
  );

  /// On 100 receipts and 1,000 everyday photos this margin finds every receipt
  /// and mislabels 0.5% of the photos.
  static const _margin = 0.03;

  /// Paper without any legible text is not worth calling a document.
  static const _minTextLength = 8;

  final List<List<double>> _documents;
  final List<List<double>> _others;

  bool isDocument(PackedEmbedding photo, String text) =>
      text.length >= _minTextLength &&
      _best(photo, _documents) - _best(photo, _others) > _margin;

  static double _best(PackedEmbedding photo, List<List<double>> prototypes) {
    var best = -1.0;
    for (final prototype in prototypes) {
      var dot = 0.0;
      for (var i = 0; i < prototype.length; i++) {
        dot += photo.bytes[i] * prototype[i];
      }
      best = math.max(best, dot * photo.scale);
    }
    return best;
  }
}
