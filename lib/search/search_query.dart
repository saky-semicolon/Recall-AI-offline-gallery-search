/// What a photo is, as far as filtering is concerned.
///
/// The index is stored in the database: do not reorder.
enum PhotoKind { photo, screenshot, document }

/// A half-open range of local time.
class DateRange {
  const DateRange(this.start, this.end, this.label);

  final DateTime start;

  /// Exclusive.
  final DateTime end;

  /// The words that produced this range, for display.
  final String label;

  @override
  String toString() => '$label [$start – $end)';
}

/// A natural language query split into its meaning and its filters.
class SearchQuery {
  const SearchQuery({
    required this.text,
    this.terms = const [],
    this.dates,
    this.place,
    this.kind,
  });

  /// The description to match, with filters and filler removed. May be empty.
  final String text;

  /// Words worth looking for in recognised text.
  final List<String> terms;

  final DateRange? dates;

  /// A place name that occurs in the index.
  final String? place;

  final PhotoKind? kind;

  bool get hasFilters => dates != null || place != null || kind != null;
}

/// A filter the parser may apply.
enum QueryFilter { dates, place, kind }
