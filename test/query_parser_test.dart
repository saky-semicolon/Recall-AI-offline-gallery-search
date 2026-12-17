import 'package:flutter_test/flutter_test.dart';
import 'package:recall_ai/search/query_parser.dart';
import 'package:recall_ai/search/search_query.dart';

void main() {
  // A Wednesday.
  final now = DateTime(2026, 12, 16, 20, 15);
  final parser = QueryParser(now: now, places: ['Paris', 'Île-de-France', 'France', 'New York City']);
  SearchQuery parse(String s) => parser.parse(s);

  void expectDates(String input, DateTime start, DateTime end, [String? text]) {
    final query = parse(input);
    expect(query.dates, isNotNull, reason: input);
    expect((query.dates!.start, query.dates!.end), (start, end), reason: input);
    if (text != null) expect(query.text, text, reason: input);
  }

  group('the example queries from the specification', () {
    test('photos of me', () {
      final q = parse('Find photos of me standing beside the ocean.');
      expect(q.text, 'a person standing beside the ocean');
      expect(q.terms, ['standing', 'beside', 'ocean']);
      expect(q.hasFilters, isFalse);
    });
    test('screenshots about a subject', () {
      final q = parse('Show screenshots related to machine learning.');
      expect(q.kind, PhotoKind.screenshot);
      expect(q.text, 'machine learning');
      expect(q.terms, ['machine', 'learning']);
    });
    test('passport photo', () => expect(parse('Find my passport photo.').text, 'passport photo'));
    test('pictures containing', () {
      expect(parse('Show pictures containing a black laptop.').text, 'a black laptop');
    });
    test('receipts from last month', () {
      expectDates(
        'Find restaurant receipts from last month.',
        DateTime(2026, 11), DateTime(2026, 12), 'restaurant receipts',
      );
    });
  });

  test('relative dates', () {
    expectDates('photos from today', DateTime(2026, 12, 16), DateTime(2026, 12, 17), '');
    expectDates("yesterday's lunch", DateTime(2026, 12, 15), DateTime(2026, 12, 16), 'lunch');
    expectDates('dogs last week', DateTime(2026, 12, 7), DateTime(2026, 12, 14), 'dogs');
    expectDates('this week', DateTime(2026, 12, 14), DateTime(2026, 12, 21));
    expectDates('last weekend', DateTime(2026, 12, 12), DateTime(2026, 12, 14));
    expectDates('cats from the last 3 days', DateTime(2026, 12, 13), DateTime(2026, 12, 17), 'cats');
    expectDates('beach two years ago', DateTime(2024), DateTime(2025), 'beach');
    expectDates('a few months ago', DateTime(2026, 9), DateTime(2026, 10));
    expectDates('hiking last year', DateTime(2025), DateTime(2026), 'hiking');
    expectDates('on monday', DateTime(2026, 12, 14), DateTime(2026, 12, 15));
    expectDates('last wednesday', DateTime(2026, 12, 9), DateTime(2026, 12, 10));
  });

  test('a weekend seen from inside a weekend', () {
    final sunday = QueryParser(now: DateTime(2026, 12, 13, 9));
    expect(sunday.parse('this weekend').dates!.start, DateTime(2026, 12, 12));
    expect(sunday.parse('last weekend').dates!.start, DateTime(2026, 12, 5));
  });

  test('a month back from the 31st stays in the previous month', () {
    final q = QueryParser(now: DateTime(2026, 3, 31)).parse('past month');
    expect(q.dates!.start, DateTime(2026, 2, 28));
  });

  test('absolute dates', () {
    expectDates('sunset in 2023', DateTime(2023), DateTime(2024), 'sunset');
    expectDates('snow in march 2024', DateTime(2024, 3), DateTime(2024, 4), 'snow');
    expectDates('party in January', DateTime(2026), DateTime(2026, 2), 'party');
    expectDates('cake on 5 March', DateTime(2026, 3, 5), DateTime(2026, 3, 6), 'cake');
    expectDates('cake on December 25th', DateTime(2025, 12, 25), DateTime(2025, 12, 26), 'cake');
    expectDates('2024-02-29', DateTime(2024, 2, 29), DateTime(2024, 3, 1));
    expectDates('last december', DateTime(2025, 12), DateTime(2026), '');
    expectDates('boats between 2019 and 2021', DateTime(2019), DateTime(2022), 'boats');
    expectDates('cars since march 2025', DateTime(2025, 3), DateTime(9999), 'cars');
    expectDates('cars before 2020', DateTime(1900), DateTime(2020), 'cars');
  });

  test('words that only look like dates', () {
    expect(parse('people who march in a parade').dates, isNull);
    expect(parse('a may flower').dates, isNull);
    expect(parse('ces 2024 badge').dates, isNull);
    expect(parse('31 february').dates, isNull);
    expect(parse('second hand car').dates, isNull);
  });

  test('places only filter when the gallery has them', () {
    final q = parse('a cafe in paris last year');
    expect(q.place, 'Paris');
    expect(q.text, 'a cafe');
    expect(parse('trees near new york city').place, 'New York City');
    expect(parse('lavender in île-de-france').place, 'Île-de-France');
    expect(parse('a hotel in berlin').place, isNull);
    expect(parse('a hotel in berlin').text, 'a hotel in berlin');
    expect(parse('plaster of paris').place, isNull);
  });

  test('filters can be turned off', () {
    final q = parser.parse('a cafe in paris last year', ignore: QueryFilter.values.toSet());
    expect(q.hasFilters, isFalse);
    expect(q.text, 'a cafe in paris last year');
  });

  test('only filler leaves nothing to describe', () {
    for (final s in ['', '   ', 'show me all my photos', 'screenshots', 'photos from last month']) {
      expect(parse(s).text, '', reason: s);
    }
  });

  test('odd input does not throw', () {
    for (final s in ["'", '"', '%_*()', '日本語', 'a' * 5000, '😀😀', 'in in in', 'last last week']) {
      parse(s);
    }
  });
}
