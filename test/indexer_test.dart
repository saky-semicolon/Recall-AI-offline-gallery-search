import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:recall_ai/data/index_database.dart';
import 'package:recall_ai/data/place_lookup.dart';
import 'package:recall_ai/gallery/gallery.dart';
import 'package:recall_ai/gallery/photo_analyzer.dart';
import 'package:recall_ai/indexing/indexer.dart';
import 'package:recall_ai/ml/clip_encoder.dart';
import 'package:recall_ai/ml/document_classifier.dart';
import 'package:recall_ai/search/search_query.dart';

import 'support.dart';

class FakeGallery implements Gallery {
  var level = GalleryAccess.full;
  final items = <String, int>{};
  final screenshots = <String>{};
  final locations = <String, ({double latitude, double longitude})>{};

  @override
  Future<GalleryAccess> access() async => level;

  @override
  Future<List<GalleryPhoto>> photos() async => [
    for (final MapEntry(key: id, value: modifiedAt) in items.entries)
      GalleryPhoto(
        id: id,
        modifiedAt: modifiedAt,
        takenAt: DateTime(2026),
        width: 10,
        height: 10,
        name: id,
        album: 'Camera',
        isScreenshot: screenshots.contains(id),
      ),
  ];

  @override
  Future<bool> exists(String id) async => items.containsKey(id);

  @override
  Future<({double latitude, double longitude})?> location(String id) async => locations[id];
}

class FakeAnalyzer implements PhotoAnalyzer {
  final analyzed = <String>[];
  final broken = <String>{};
  final gone = <String>{};
  var ocrWorks = true;
  void Function(String id)? onAnalyze;

  @override
  Future<PhotoContent> analyzeAsset(String id) async {
    analyzed.add(id);
    onAnalyze?.call(id);
    if (broken.contains(id)) throw const PhotoUnreadable('broken');
    if (gone.contains(id)) throw const PhotoUnreadable('gone', gone: true);
    return PhotoContent(rgb: Uint8List(3), text: ocrWorks ? 'text of $id' : '', textError: ocrWorks ? null : 'ocr');
  }

  @override
  Future<Uint8List> readFile(String path) => throw UnimplementedError();
  @override
  Future<void> release() async {}
}

class FakeEncoder implements ImageEncoder {
  Object? failure;
  var released = 0;

  @override
  Future<List<double>> encode(Uint8List rgb) async {
    if (failure case final failure?) throw failure;
    return direction(2);
  }

  @override
  Future<void> release() async => released++;
}

void main() {
  late TestIndex index;
  late FakeGallery gallery;
  late FakeAnalyzer analyzer;
  late FakeEncoder encoder;
  PauseReason? power;

  setUp(() {
    index = TestIndex();
    gallery = FakeGallery();
    analyzer = FakeAnalyzer();
    encoder = FakeEncoder();
    power = null;
  });
  tearDown(() => index.dispose());

  final classifier = DocumentClassifier.parse(
    File('assets/model/document_prototypes.json').readAsStringSync(),
  );
  final places = PlaceLookup.parse('48.85\t2.35\t2000000\tParis\tÎle-de-France\tFrance');

  Indexer indexer([String owner = 'app', IndexDatabase? database]) => Indexer(
    owner: owner,
    database: database ?? index.database,
    gallery: gallery,
    analyzer: analyzer,
    encoder: encoder,
    classifier: () async => classifier,
    places: () async => places,
    mayContinue: () async => power,
  );

  test('indexes everything, then nothing', () async {
    gallery.items.addAll({'a': 1, 'b': 1, 'c': 1});
    gallery.screenshots.add('b');
    gallery.locations['a'] = (latitude: 48.86, longitude: 2.3);
    final subject = indexer();
    await subject.sync();
    expect(index.database.photoCount, 3);
    expect(index.database.details('a')!.place, 'Paris, Île-de-France, France');
    expect(index.database.details('b')!.kind, PhotoKind.screenshot);
    expect(subject.progress.value.remaining, 0);
    await subject.sync();
    expect(analyzer.analyzed, ['a', 'b', 'c']);
    expect(encoder.released, 2);
  });

  test('only touches what changed', () async {
    gallery.items.addAll({'a': 1, 'b': 1, 'c': 1});
    await indexer().sync();
    analyzer.analyzed.clear();
    gallery.items
      ..['a'] = 2
      ..['d'] = 1
      ..remove('b');
    await indexer().sync();
    expect(analyzer.analyzed, unorderedEquals(['a', 'd']));
    expect(index.database.indexedVersions(), {'a': 2, 'c': 1, 'd': 1});
  });

  test('one bad photo does not stop the rest, and is given up on', () async {
    gallery.items.addAll({'a': 1, 'bad': 1, 'c': 1});
    analyzer.broken.add('bad');
    for (var i = 0; i < 5; i++) {
      await indexer().sync();
    }
    expect(index.database.photoCount, 2);
    expect(index.database.failureCount, 1);
    expect(analyzer.analyzed.where((id) => id == 'bad'), hasLength(3));
    analyzer.broken.clear();
    gallery.items['bad'] = 2; // Edited: worth another look.
    await indexer().sync();
    expect(index.database.photoCount, 3);
    expect(index.database.failureCount, 0);
  });

  test('failed OCR keeps the photo searchable and is retried', () async {
    gallery.items['a'] = 1;
    analyzer.ocrWorks = false;
    await indexer().sync();
    expect(index.database.photoCount, 1);
    expect(index.database.failureCount, 0);
    analyzer.ocrWorks = true;
    await indexer().sync();
    expect(index.database.details('a')!.text, 'text of a');
    await indexer().sync();
    expect(analyzer.analyzed, hasLength(2));

    gallery.items['b'] = 1;
    analyzer.ocrWorks = false;
    for (var i = 0; i < 5; i++) {
      await indexer().sync();
    }
    expect(analyzer.analyzed.where((id) => id == 'b'), hasLength(3));
  });

  test('a photo deleted mid-run is not a failure', () async {
    gallery.items.addAll({'a': 1, 'b': 1});
    analyzer.gone.add('a');
    await indexer().sync();
    expect(index.database.indexedVersions().keys, ['b']);
    expect(index.database.failureCount, 0);
  });

  test('a broken model is reported, not blamed on photos', () async {
    gallery.items['a'] = 1;
    encoder.failure = StateError('no model');
    final subject = indexer();
    await subject.sync();
    expect(subject.progress.value.error, contains('no model'));
    expect(index.database.failureCount, 0);
    encoder.failure = null;
    await subject.sync();
    expect(subject.progress.value.error, isNull);
    expect(index.database.photoCount, 1);
  });

  test('pauses and resumes', () async {
    gallery.items.addAll({'a': 1, 'b': 1});
    power = PauseReason.lowBattery;
    final subject = indexer();
    await subject.sync();
    expect(subject.progress.value.pause, PauseReason.lowBattery);
    expect(subject.progress.value.remaining, 2);
    power = null;
    await subject.sync();
    expect(index.database.photoCount, 2);
  });

  test('stops after the current photo and carries on later', () async {
    gallery.items.addAll({for (var i = 0; i < 10; i++) '$i': 1});
    final subject = indexer();
    analyzer.onAnalyze = (id) {
      if (id == '3') unawaited(subject.stop());
    };
    await subject.sync();
    expect(index.database.photoCount, 4);
    expect(subject.progress.value.remaining, 6);
    analyzer.onAnalyze = null;
    await subject.sync();
    expect(index.database.photoCount, 10);
    expect(analyzer.analyzed, hasLength(10));
  });

  test('restarting while a run is stopping starts again', () async {
    gallery.items.addAll({for (var i = 0; i < 5; i++) '$i': 1});
    final subject = indexer();
    Future<void>? restarted;
    analyzer.onAnalyze = (id) {
      if (id != '1') return;
      unawaited(subject.stop());
      restarted = subject.sync();
    };
    await subject.sync();
    await restarted;
    expect(index.database.photoCount, 5);
    expect(analyzer.analyzed, hasLength(5));
  });

  test('changes during a run are picked up', () async {
    gallery.items['a'] = 1;
    final subject = indexer();
    analyzer.onAnalyze = (id) {
      if (id != 'a') return;
      gallery.items['new'] = 1;
      unawaited(subject.sync());
    };
    await subject.sync();
    expect(index.database.photoCount, 2);
  });

  test('losing access keeps the index', () async {
    gallery.items['a'] = 1;
    await indexer().sync();
    gallery
      ..level = GalleryAccess.none
      ..items.clear();
    final subject = indexer();
    await subject.sync();
    expect(subject.progress.value.pause, PauseReason.noAccess);
    expect(index.database.photoCount, 1);
  });

  test('the app takes over from the background worker', () async {
    gallery.items.addAll({for (var i = 0; i < 10; i++) '$i': 1});
    final other = IndexDatabase.open(index.path, testKey);
    final background = indexer('background', other);
    final app = indexer();
    Future<void>? takeover;
    analyzer.onAnalyze = (id) {
      if (id == '2') takeover ??= app.sync(preempt: true);
    };
    await background.sync();
    await takeover;
    expect(index.database.photoCount, 10);
    expect(background.progress.value.remaining, greaterThan(0));
    other.close();
  });
}
