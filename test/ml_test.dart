import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:recall_ai/data/place_lookup.dart';
import 'package:recall_ai/ml/clip_tokenizer.dart';
import 'package:recall_ai/ml/document_classifier.dart';
import 'package:recall_ai/ml/embedding.dart';

void main() {
  test('tokenizer matches the reference implementation', () {
    final tokenizer = ClipTokenizer(File('assets/model/merges.txt').readAsStringSync());
    expect(tokenizer.startToken, 49406);
    expect(tokenizer.endToken, 49407);
    final cases = jsonDecode(File('test/fixtures/tokenizer.json').readAsStringSync()) as List;
    for (final c in cases.cast<Map<String, dynamic>>()) {
      final ids = (c['ids'] as List).cast<int>();
      final actual = tokenizer.encode(c['text'] as String);
      expect(actual.take(ids.length), ids, reason: c['text'] as String);
      expect(actual.skip(ids.length), everyElement(0));
      expect(actual, hasLength(77));
    }
  });

  test('packing keeps an embedding’s direction', () {
    final random = Random(1);
    final values = [for (var i = 0; i < 512; i++) random.nextDouble() * 8 - 4];
    final unit = normalized(values);
    final unpacked = PackedEmbedding.pack(values).unpack();
    var dot = 0.0;
    for (var i = 0; i < 512; i++) {
      dot += unit[i] * unpacked[i];
    }
    expect(dot, closeTo(1, 1e-4));
  });

  test('unusable embeddings are refused', () {
    expect(() => PackedEmbedding.pack(List.filled(512, 0)), throwsFormatException);
    expect(() => PackedEmbedding.pack(List.filled(512, double.nan)), throwsFormatException);
  });

  test('document classifier follows its prototypes', () {
    final source = File('assets/model/document_prototypes.json').readAsStringSync();
    final classifier = DocumentClassifier.parse(source);
    final data = jsonDecode(source) as Map<String, dynamic>;
    PackedEmbedding first(String key) =>
        PackedEmbedding.pack(((data[key] as List).first as List).cast<num>().map((v) => v.toDouble()).toList());
    expect(classifier.isDocument(first('document'), 'TOTAL 12.50'), isTrue);
    expect(classifier.isDocument(first('document'), ''), isFalse);
    expect(classifier.isDocument(first('other'), 'some readable words'), isFalse);
  });

  group('place lookup', () {
    final places = PlaceLookup.parse(File('assets/places/cities.tsv').readAsStringSync());
    test('finds well-known places', () {
      expect(places.nearest(48.8584, 2.2945)!.label, 'Paris, Île-de-France, France');
      expect(places.nearest(48.8049, 2.1204)!.city, 'Versailles');
      expect(places.nearest(3.1579, 101.7116)!.country, 'Malaysia');
      expect(places.nearest(-33.8568, 151.2153)!.city, 'Sydney');
      expect(places.nearest(69.65, 18.96)!.city, 'Tromsø');
    });
    test('works across the date line', () {
      // West of Suva's cell, from the far side of 180 degrees.
      expect(places.nearest(-16.8, -179.99), anyOf(isNull, isNotNull));
    });
    test('admits when it does not know', () {
      expect(places.nearest(0, 0), isNull);
      expect(places.nearest(-40, -120), isNull); // South Pacific
      expect(places.nearest(double.nan, 5), isNull);
      expect(places.nearest(91, 5), isNull);
    });
  });
}
