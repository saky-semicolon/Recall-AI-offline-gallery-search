import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:recall_ai/data/index_database.dart';
import 'package:recall_ai/data/photo_record.dart';
import 'package:recall_ai/search/search_index.dart';
import 'package:recall_ai/search/search_query.dart';
import 'package:recall_ai/search/search_service.dart';

import 'support.dart';

void main() {
  late TestIndex index;
  setUp(() => index = TestIndex());
  tearDown(() => index.dispose());
  IndexDatabase db() => index.database;

  group('encryption', () {
    test('nothing readable reaches the disk', () {
      db().save(photo('a', text: 'SECRETPASSPORTNUMBER'));
      db().rememberQuery('SECRETQUERY', DateTime(2026));
      for (final file in index.folder.listSync().whereType<File>()) {
        final raw = latin1.decode(file.readAsBytesSync());
        expect(raw, isNot(contains('SECRET')), reason: file.path);
        expect(raw, isNot(contains('CREATE TABLE')), reason: file.path);
        expect(raw, isNot(startsWith('SQLite format 3')), reason: file.path);
      }
    });
    test('another key does not open it', () {
      db().save(photo('a'));
      db().checkpoint();
      expect(
        () => IndexDatabase.open(index.path, testKey.replaceFirst('0', 'f')),
        throwsA(isA<IndexUnreadable>()),
      );
    });
    test('malformed keys are refused', () {
      expect(() => IndexDatabase.open(index.path, "x'; DROP"), throwsArgumentError);
    });
  });

  test('saving a photo again replaces it', () {
    db().save(photo('a', text: 'first words'));
    db().save(photo('a', modifiedAt: 2, text: 'second words'));
    expect(db().photoCount, 1);
    expect(db().indexedVersions(), {'a': 2});
    expect(db().textMatches('"first"'), isEmpty);
    expect(db().textMatches('"second"'), hasLength(1));
    expect(db().details('a')!.text, 'second words');
  });

  test('failures are counted per version', () {
    db().recordFailure('a', 1, 'bad');
    db().recordFailure('a', 1, 'bad');
    expect(db().failures()['a'], (modifiedAt: 1, attempts: 2));
    db().recordFailure('a', 2, 'bad');
    expect(db().failures()['a'], (modifiedAt: 2, attempts: 1));
    db().save(photo('a', modifiedAt: 3));
    expect(db().failureCount, 0);
  });

  test('a new model starts the photos over and keeps the rest', () {
    db().useModel('one');
    db().save(photo('a', text: 'hello'));
    db().recordFailure('b', 1, 'unreadable');
    db().rememberQuery('dog', DateTime(2026));
    db().useModel('one');
    expect(db().photoCount, 1);
    db().useModel('two');
    expect(db().photoCount, 0);
    expect(db().failures(), isEmpty);
    expect(db().textMatches('hello'), isEmpty);
    expect(db().recentQueries(), ['dog']);
  });

  test('one indexer at a time', () {
    final now = DateTime(2026);
    expect(db().acquireLease('background', now), isTrue);
    expect(db().acquireLease('app', now), isFalse);
    expect(db().acquireLease('app', now, preempt: true), isTrue);
    expect(db().renewLease('background', now), isFalse);
    db().releaseLease('background'); // Not its lease any more.
    expect(db().acquireLease('background', now), isFalse);
    expect(db().acquireLease('background', now.add(const Duration(minutes: 3))), isTrue);
  });

  test('history keeps the latest use of each query', () {
    for (var i = 0; i < 60; i++) {
      db().rememberQuery('q$i', DateTime(2026, 1, 1, 0, i));
    }
    db().rememberQuery('q20', DateTime(2027));
    expect(db().recentQueries(limit: 100), hasLength(50));
    expect(db().recentQueries(limit: 2), ['q20', 'q59']);
  });

  group('search', () {
    SearchResults search(SearchQuery query, [Float32List? embedding]) =>
        (SearchIndex(db())..refresh()).search(query, embedding);
    List<String> ids(SearchResults r) => [for (final h in r.hits) h.assetId];

    /// A vector whose cosine with direction(511) is [c].
    Float32List cos(double c) => direction(1, lean: c);
    final query = direction(511);

    test('ranks by similarity and marks the best', () {
      db().save(photo('far', embedding: cos(0.05)));
      db().save(photo('best', embedding: cos(0.30)));
      db().save(photo('near', embedding: cos(0.28)));
      db().save(photo('weak', embedding: cos(0.16)));
      final r = search(const SearchQuery(text: 'x'), query);
      expect(ids(r), ['best', 'near', 'weak']);
      expect([for (final h in r.hits) h.isStrong], [true, true, false]);
    });

    test('says so when nothing is close', () {
      db().save(photo('a', embedding: cos(0.15)));
      final r = search(const SearchQuery(text: 'x'), query);
      expect(r.hits.single.isStrong, isFalse);
    });

    test('admits when the best match is doubtful', () {
      db().save(photo('a', embedding: cos(0.23)));
      var r = search(const SearchQuery(text: 'x'), query);
      expect((r.hits.single.isStrong, r.certain), (true, false));
      db().save(photo('b', embedding: cos(0.30)));
      r = search(const SearchQuery(text: 'x'), query);
      expect((r.hits.first.assetId, r.certain), ('b', true));
    });

    test('a doubtful photo is never a best match beside a text match', () {
      db().save(photo('text', embedding: cos(0), text: 'boarding pass'));
      db().save(photo('looks', embedding: cos(0.20)));
      final r = search(const SearchQuery(text: 'x', terms: ['boarding', 'pass']), query);
      expect([for (final h in r.hits) h.isStrong], [true, false]);
    });

    test('a text match does not push down good visual matches', () {
      db().save(photo('both', embedding: cos(0.30), text: 'restaurant receipt'));
      db().save(photo('looks', embedding: cos(0.28)));
      db().save(photo('doubtful', embedding: cos(0.235)));
      final r = search(const SearchQuery(text: 'x', terms: ['restaurant', 'receipt']), query);
      expect(ids(r), ['both', 'looks', 'doubtful']);
      expect([for (final h in r.hits) h.isStrong], [true, true, false]);
    });

    test('one word means what is visible, if anything is', () {
      db().save(photo('dog', embedding: cos(0.29)));
      db().save(photo('receipt', embedding: cos(0.12), text: '1 HOT DOG 4.50'));
      const word = SearchQuery(text: 'dog', terms: ['dog']);
      db().save(photo('wolf', embedding: cos(0.24)));
      var r = search(word, query);
      expect(ids(r), ['dog', 'wolf', 'receipt']);
      expect([for (final h in r.hits) h.isStrong], [true, false, false]);
      // Without a dog in sight, the text is the best lead.
      db().remove(['dog', 'wolf']);
      r = search(word, query);
      expect((r.hits.single.isStrong, r.certain), (true, true));
    });

    test('finds text however the photo looks', () {
      db().save(photo('slide', embedding: cos(0), text: 'Intro to Machine-Learning models'));
      db().save(photo('half', embedding: cos(0), text: 'washing machine manual'));
      db().save(photo('looks', embedding: cos(0.17)));
      final r = search(const SearchQuery(text: 'machine learning', terms: ['machine', 'learning']), query);
      expect(r.hits.first.assetId, 'slide');
      expect(r.hits.first.matchesText, isTrue);
      expect(r.hits.where((h) => h.isStrong).map((h) => h.assetId), ['slide']);
    });

    test('text matching ignores case, accents and endings', () {
      db().save(photo('a', embedding: cos(0), text: 'CAFÉ RECEIPT'));
      expect(ids(search(const SearchQuery(text: 'x', terms: ['cafe']), query)), ['a']);
      expect(ids(search(const SearchQuery(text: 'x', terms: ['receipts']), query)), ['a']);
    });

    test('full-text syntax in a query is harmless', () {
      db().save(photo('a', text: 'x'));
      for (final term in ['NOT', 'OR', 'a*b', 'NEAR', 'content:']) {
        search(SearchQuery(text: 'x', terms: [term.replaceAll('"', '')]), query);
      }
    });

    test('applies every filter', () {
      const paris = Place(city: 'Paris', region: 'Île-de-France', country: 'France');
      final may = DateTime(2025, 5, 10);
      db().save(photo('match', takenAt: may, kind: PhotoKind.screenshot, place: paris));
      db().save(photo('when', takenAt: DateTime(2025, 6), kind: PhotoKind.screenshot, place: paris));
      db().save(photo('kind', takenAt: may, place: paris));
      db().save(photo('where', takenAt: may, kind: PhotoKind.screenshot));
      final dates = DateRange(DateTime(2025, 5), DateTime(2025, 6), 'May');
      for (final place in ['Paris', 'Île-de-France', 'France']) {
        final r = search(
          SearchQuery(text: '', dates: dates, kind: PhotoKind.screenshot, place: place),
        );
        expect(ids(r), ['match']);
        expect(r.ranked, isFalse);
      }
    });

    test('no description lists the newest first', () {
      db().save(photo('old', takenAt: DateTime(2020)));
      db().save(photo('new', takenAt: DateTime(2024)));
      expect(ids(search(const SearchQuery(text: ''))), ['new', 'old']);
    });

    test('similar photos leave out the reference', () {
      db().save(photo('self', embedding: direction(3)));
      db().save(photo('twin', embedding: direction(3, lean: 0.2)));
      db().save(photo('other', embedding: direction(9)));
      final r = (SearchIndex(db())..refresh()).similar(direction(3), exclude: 'self');
      expect(ids(r), ['twin']);
    });

    test('refresh follows edits and deletions', () {
      for (var i = 0; i < 50; i++) {
        db().save(photo('p$i', embedding: cos(0.2 + i / 1000)));
      }
      final live = SearchIndex(db())..refresh();
      expect(live.length, 50);
      // Deleting the newest row and adding another must not hide the new one.
      db().remove(['p49', 'p0', 'p25']);
      db().save(photo('fresh', embedding: cos(0.4)));
      db().save(photo('p10', modifiedAt: 2, embedding: cos(0.35)));
      live.refresh();
      expect(live.length, 48);
      final r = live.search(const SearchQuery(text: 'x'), query);
      expect(ids(r).take(3), ['fresh', 'p10', 'p48']);
      expect(ids(r).toSet(), hasLength(48));
    });

    test('runs in an isolate beside a writing connection', () async {
      db().save(photo('a', embedding: cos(0.3)));
      final service = await SearchService.start(index.path, testKey);
      expect(ids(await service.search(const SearchQuery(text: 'x'), query)), ['a']);
      db().save(photo('b', embedding: cos(0.35)));
      expect(ids(await service.search(const SearchQuery(text: 'x'), query)), ['b', 'a']);
      await service.close();
    });

    test('a wrong key surfaces as an error', () async {
      db().checkpoint();
      await expectLater(
        SearchService.start(index.path, testKey.replaceFirst('0', 'f')),
        throwsStateError,
      );
    });
  });

  test('50,000 photos stay fast', () {
    final random = Random(7);
    db().transaction(() {}); // Warm up.
    final watch = Stopwatch()..start();
    final vectors = [
      for (var v = 0; v < 64; v++)
        [for (var i = 0; i < 512; i++) random.nextDouble() - 0.5],
    ];
    const count = 50000;
    db().saveAll([
      for (var i = 0; i < count; i++) photo('p$i', embedding: vectors[i % 64], text: 'word${i % 97}'),
    ]);
    final written = watch.elapsedMilliseconds;
    watch.reset();
    final live = SearchIndex(db())..refresh();
    final loaded = watch.elapsedMilliseconds;
    final query = direction(5);
    live.search(const SearchQuery(text: 'x', terms: ['word5']), query);
    watch.reset();
    for (var i = 0; i < 10; i++) {
      live
        ..refresh()
        ..search(const SearchQuery(text: 'x', terms: ['word5']), query);
    }
    final each = watch.elapsedMilliseconds / 10;
    db().checkpoint();
    final size = File(index.path).lengthSync() / 1e6;
    // ignore: avoid_print
    print('50k photos: write $written ms, load $loaded ms, search $each ms, $size MB');
    expect(each, lessThan(1000));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
