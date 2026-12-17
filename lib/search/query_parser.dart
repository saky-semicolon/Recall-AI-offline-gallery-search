import 'search_query.dart';

const _months = [
  'january', 'february', 'march', 'april', 'may', 'june', //
  'july', 'august', 'september', 'october', 'november', 'december',
];
const _weekdays = [
  'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday', //
];
const _numbers = {
  'a': 1, 'an': 1, 'one': 1, 'two': 2, 'couple of': 2, 'a couple of': 2, //
  'three': 3, 'few': 3, 'a few': 3, 'four': 4, 'five': 5, 'six': 6,
  'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10,
};
const _stopWords = {
  'a', 'an', 'the', 'of', 'in', 'on', 'at', 'to', 'for', 'with', 'and', 'or', //
  'by', 'from', 'is', 'are', 'was', 'were', 'be', 'it', 'its', 'this', 'that',
  'these', 'those', 'my', 'me', 'i', 'we', 'us', 'our', 'your', 'you', 'his',
  'her', 'their', 'he', 'she', 'they', 'as', 'into', 'near', 'next', 'some',
  'any', 'all', 'where', 'which', 'when', 'who', 'what', 'has', 'have', 'had',
  'about', 'related', 'containing', 'showing', 'photo', 'photos', 'picture',
  'pictures', 'image', 'images', 'pic', 'pics', 'screenshot', 'screenshots',
};

/// Splits a natural language query into a description and filters.
///
/// Everything here is deterministic. The UI shows each filter it finds, so a
/// misreading is visible and can be undone with [parse]'s `ignore`.
class QueryParser {
  QueryParser({required this.now, this.places = const []});

  final DateTime now;

  /// Cities, regions and countries present in the index. Only these become
  /// place filters, so "a hotel in paris" stays a description for someone
  /// with no photos taken there.
  final Iterable<String> places;

  static final _monthPattern =
      '(${_months.join('|')}|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec)';
  static const _yearPattern = r'((?:19|20)\d\d)';
  static const _dayPattern = r'(\d{1,2})(?:st|nd|rd|th)?';
  static final _countPattern =
      '(\\d{1,3}|${(_numbers.keys.toList()..sort((a, b) => b.length - a.length)).join('|')})';

  SearchQuery parse(String input, {Set<QueryFilter> ignore = const {}}) {
    var text = input
        .toLowerCase()
        .replaceAll(RegExp('[\u2018\u2019]'), "'")
        .replaceAll(RegExp('["\u201c\u201d]'), ' ')
        .replaceAll(RegExp(r'[?!]+|[.,;:]+(?=\s|$)'), ' ');
    text = _collapse(text);

    DateRange? dates;
    if (!ignore.contains(QueryFilter.dates)) {
      (dates, text) = _takeDates(text);
    }
    String? place;
    if (!ignore.contains(QueryFilter.place)) {
      (place, text) = _takePlace(text);
    }
    PhotoKind? kind;
    if (!ignore.contains(QueryFilter.kind)) {
      (kind, text) = _takeKind(text);
    }
    text = _stripFiller(text);

    final terms = <String>{
      for (final m in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(text))
        if (m[0]!.length > 1 && !_stopWords.contains(m[0])) m[0]!,
    };
    // "Me" means nothing to a model that has never met the user.
    text = text.replaceAll(RegExp(r'\b(me|myself|i)\b'), 'a person');
    return SearchQuery(
      text: text,
      terms: terms.toList(),
      dates: dates,
      place: place,
      kind: kind,
    );
  }

  static String _collapse(String s) =>
      s.replaceAll(RegExp(r'\s+'), ' ').trim();

  // Filler -------------------------------------------------------------------

  static final _lead = RegExp(
    r'^(?:(?:please|can you|could you|hey|i want|i need|i am looking for|'
    r"i'm looking for|looking for|look for|search for|search|find|show|get|"
    r'give|display|where is|where are|where was)\b ?(?:me\b ?)?)+',
  );
  static final _determiner = RegExp(r'^(?:all|any|some|every|the|my|our|of)\b ?');
  static final _noun = RegExp(
    r'^(?:photos?|pictures?|pics?|images?|photographs?|snaps?|ones|stuff|things?)\b ?'
    r'(?:(?:that|which) (?:contains?|shows?|has|have|are|is)\b|of|with|'
    r'containing|showing|related to|about|featuring|where|taken|from|in|at|on)?(?= |$) ?',
  );
  static final _relation = RegExp(
    r'^(?:(?:that|which) (?:contains?|mentions?|says?|shows?|has|have)|'
    r'related to|about|regarding|containing|mentioning|showing|saying|with|of|'
    r'from|taken)\b ?',
  );
  static final _trailing = RegExp(r' ?\b(?:from|in|on|at|during|taken|of|since|and)$');

  static String _stripFiller(String input) {
    var text = _collapse(input).replaceFirst(_lead, '');
    String before;
    do {
      before = text;
      text = text
          .replaceFirst(_determiner, '')
          .replaceFirst(_noun, '')
          .replaceFirst(_relation, '')
          .replaceFirst(_trailing, '')
          .trim();
    } while (text != before);
    return text;
  }

  // Kind ---------------------------------------------------------------------

  static (PhotoKind?, String) _takeKind(String text) {
    final screenshots = RegExp(r'\b(?:screen ?shots?|screen ?grabs?|screen captures?)\b');
    if (screenshots.hasMatch(text)) {
      return (PhotoKind.screenshot, _collapse(text.replaceAll(screenshots, ' ')));
    }
    return (null, text);
  }

  // Places -------------------------------------------------------------------

  (String?, String) _takePlace(String text) {
    final known = places.toList()..sort((a, b) => b.length - a.length);
    for (final place in known) {
      final match = RegExp(
        '\\b(?:taken )?(?:in|at|from|near|around)(?: the)? '
        '${RegExp.escape(place.toLowerCase())}(?![\\p{L}\\p{N}])',
        unicode: true,
      ).firstMatch(text);
      if (match != null) {
        return (place, _cut(text, match));
      }
    }
    return (null, text);
  }

  static String _cut(String text, Match match) => _collapse(
    '${text.substring(0, match.start)} ${text.substring(match.end)}',
  );

  // Dates --------------------------------------------------------------------

  DateTime _day(DateTime t, [int offset = 0]) =>
      DateTime(t.year, t.month, t.day + offset);

  DateRange _monthRange(int year, int month, String label) =>
      DateRange(DateTime(year, month), DateTime(year, month + 1), label);

  DateRange _yearRange(int year, String label) =>
      DateRange(DateTime(year), DateTime(year + 1), label);

  static int _monthNumber(String name) =>
      _months.indexWhere((m) => m.startsWith(name.substring(0, 3))) + 1;

  static int _count(String s) => int.tryParse(s) ?? _numbers[s]!;

  (DateRange?, String) _takeDates(String text) {
    for (final (pattern, build) in _dateRules) {
      for (final match in pattern.allMatches(text)) {
        final range = build(match);
        if (range != null) return (range, _cut(text, match));
      }
    }
    return (null, text);
  }

  static const _prep = r'(?:(?:taken |dated )?(?:from|in|on|during|of|for) )?(?:the )?';

  /// Tried in order; a rule may decline a match by returning null.
  late final List<(RegExp, DateRange? Function(Match))> _dateRules = [
    (
      RegExp('\\bbetween $_yearPattern and $_yearPattern\\b'),
      (m) {
        final a = int.parse(m[1]!), b = int.parse(m[2]!);
        if (b < a) return null;
        return DateRange(DateTime(a), DateTime(b + 1), m[0]!);
      },
    ),
    (
      RegExp('\\b(since|after|before|until) (?:$_monthPattern )?$_yearPattern\\b'),
      (m) => _openRange(
        m,
        m[2] == null
            ? _yearRange(int.parse(m[3]!), '')
            : _monthRange(int.parse(m[3]!), _monthNumber(m[2]!), ''),
      ),
    ),
    (
      RegExp('\\b(since|after|before|until) $_monthPattern\\b'),
      (m) => _openRange(m, _recentMonth(_monthNumber(m[2]!), '')),
    ),
    // 2024-03-05
    (
      RegExp('\\b$_prep$_yearPattern-(\\d{2})-(\\d{2})\\b'),
      (m) => _dayRange(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), m),
    ),
    // 5 March 2024, 5th of March
    (
      RegExp('\\b$_prep$_dayPattern (?:of )?$_monthPattern(?: $_yearPattern)?\\b'),
      (m) => _dayRange(_yearOrNull(m[3]), _monthNumber(m[2]!), int.parse(m[1]!), m),
    ),
    // March 5th 2024
    (
      RegExp('\\b$_prep$_monthPattern $_dayPattern(?: $_yearPattern)?\\b'),
      (m) => _dayRange(_yearOrNull(m[3]), _monthNumber(m[1]!), int.parse(m[2]!), m),
    ),
    // March 2024
    (
      RegExp('\\b$_prep$_monthPattern $_yearPattern\\b'),
      (m) => _monthRange(
        int.parse(m[2]!),
        _monthNumber(m[1]!),
        '${_title(_months[_monthNumber(m[1]!) - 1])} ${m[2]}',
      ),
    ),
    // last March
    (
      RegExp('\\b${_prep}last $_monthPattern\\b'),
      (m) => _recentMonth(_monthNumber(m[1]!), m[0]!, beforeThisMonth: true),
    ),
    // in March. Without a preposition "may" and "march" are ordinary words.
    (
      RegExp('\\b(?:from|in|during|this) $_monthPattern\\b'),
      (m) {
        final month = _monthNumber(m[1]!);
        return _recentMonth(month, _title(_months[month - 1]));
      },
    ),
    (RegExp('\\b${_prep}today(?:\'s)?\\b'), (_) => DateRange(_day(now), _day(now, 1), 'Today')),
    (
      RegExp('\\b${_prep}yesterday(?:\'s)?\\b'),
      (_) => DateRange(_day(now, -1), _day(now), 'Yesterday'),
    ),
    (
      RegExp('\\b$_prep(?:last|past|previous) $_countPattern (day|week|month|year)s?\\b'),
      (m) => DateRange(_back(_count(m[1]!), m[2]!), _day(now, 1), _label(m)),
    ),
    (
      RegExp('\\b$_prep$_countPattern (day|week|month|year)s? ago\\b'),
      (m) {
        final start = _back(_count(m[1]!), m[2]!);
        return switch (m[2]!) {
          'day' => DateRange(start, _day(start, 1), _label(m)),
          'week' => _week(start, _label(m)),
          'month' => _monthRange(start.year, start.month, _label(m)),
          _ => _yearRange(start.year, _label(m)),
        };
      },
    ),
    (
      RegExp('\\b${_prep}past (week|month|year)\\b'),
      (m) => DateRange(_back(1, m[1]!), _day(now, 1), _label(m)),
    ),
    (
      RegExp('\\b$_prep(this|last|previous) (week|weekend|month|year)\\b'),
      (m) {
        final last = m[1] != 'this';
        final label = _label(m);
        switch (m[2]!) {
          case 'week':
            return _week(_day(now, last ? -7 : 0), label);
          case 'weekend':
            // The most recent weekend that has started, or the one before it.
            var saturday = _day(now, -((now.weekday - DateTime.saturday) % 7));
            final inWeekend = now.weekday >= DateTime.saturday;
            if (last && inWeekend) saturday = _day(saturday, -7);
            if (!last && !inWeekend) saturday = _day(saturday, 7);
            return DateRange(saturday, _day(saturday, 2), label);
          case 'month':
            return _monthRange(now.year, now.month - (last ? 1 : 0), label);
          default:
            return _yearRange(now.year - (last ? 1 : 0), label);
        }
      },
    ),
    (
      RegExp('\\b(?:from |on )?(?:last |on )(${_weekdays.join('|')})\\b'),
      (m) {
        final weekday = _weekdays.indexOf(m[1]!) + 1;
        var back = (now.weekday - weekday) % 7;
        if (back == 0) back = 7;
        final day = _day(now, -back);
        return DateRange(day, _day(day, 1), _title(m[1]!));
      },
    ),
    // in 2023. A bare year may be part of what the user wants to read.
    (
      RegExp('\\b(?:taken |dated )?(?:from|in|during)(?: the year)? $_yearPattern\\b'),
      (m) => _yearRange(int.parse(m[1]!), m[1]!),
    ),
  ];

  static int? _yearOrNull(String? s) => s == null ? null : int.parse(s);

  static String _title(String s) => s[0].toUpperCase() + s.substring(1);

  static String _label(Match m) => _title(
    m[0]!.replaceFirst(
      RegExp(r'^(?:(?:taken|dated|from|in|on|during|of|for|the) )+'),
      '',
    ),
  );

  DateTime _back(int count, String unit) => switch (unit) {
    'day' => _day(now, -count),
    'week' => _day(now, -7 * count),
    'month' => _sameDay(now.year, now.month - count),
    _ => _sameDay(now.year - count, now.month),
  };

  /// Today's day number in another month, or that month's last day.
  DateTime _sameDay(int year, int month) {
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, now.day < lastDay ? now.day : lastDay);
  }

  DateRange _week(DateTime day, String label) {
    final monday = _day(day, 1 - day.weekday);
    return DateRange(monday, _day(monday, 7), label);
  }

  DateRange _recentMonth(int month, String label, {bool beforeThisMonth = false}) {
    final thisYear = beforeThisMonth ? month < now.month : month <= now.month;
    final year = thisYear ? now.year : now.year - 1;
    return _monthRange(year, month, label.isEmpty ? label : '${_title(_months[month - 1])} $year');
  }

  DateRange? _dayRange(int? year, int month, int day, Match m) {
    var y = year ?? now.year;
    if (year == null && DateTime(y, month, day).isAfter(now)) y--;
    final start = DateTime(y, month, day);
    if (month < 1 || month > 12 || start.month != month || start.day != day) {
      return null; // "31 february"
    }
    return DateRange(start, _day(start, 1), '$day ${_title(_months[month - 1])} $y');
  }

  DateRange _openRange(Match m, DateRange unit) {
    final label = _title(m[0]!);
    final farPast = DateTime(1900), farFuture = DateTime(9999);
    return switch (m[1]!) {
      'since' => DateRange(unit.start, farFuture, label),
      'after' => DateRange(unit.end, farFuture, label),
      'before' => DateRange(farPast, unit.start, label),
      _ => DateRange(farPast, unit.end, label),
    };
  }
}
