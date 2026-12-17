import 'dart:math' as math;
import 'dart:typed_data';

import '../data/index_database.dart';
import '../ml/embedding.dart';
import 'search_query.dart';

/// One search result.
class SearchHit {
  const SearchHit({
    required this.assetId,
    required this.takenAt,
    required this.score,
    required this.isStrong,
    required this.matchesText,
  });

  final String assetId;
  final DateTime takenAt;
  final double score;

  /// Whether this belongs under "Best matches".
  final bool isStrong;

  /// Whether the photo's text, place or album contains every search term.
  final bool matchesText;
}

class SearchResults {
  const SearchResults({
    required this.hits,
    required this.indexed,
    this.ranked = true,
    this.certain = true,
  });

  final List<SearchHit> hits;

  /// Photos in the index when the search ran.
  final int indexed;

  /// False when the query was only filters and the hits are newest first.
  final bool ranked;

  /// False when the best hits may well show something else. The UI then calls
  /// them possible matches.
  final bool certain;
}

/// Ranks the index against a query.
///
/// Embeddings stay in memory as bytes, so a search is one pass over
/// 512 bytes per photo plus a few full-text lookups.
class SearchIndex {
  SearchIndex(this._database);

  static const _maxHits = 500;

  // Cosine similarities measured on real photos; see
  // docs/MODEL_EVALUATION.md. Unrelated photos average 0.10, and the best
  // match for something in the gallery usually reaches 0.25 to 0.37.
  static const _floor = 0.13;
  static const _span = 0.20;

  /// Best cosine below which the subject is probably not in the gallery.
  static const _present = 0.21;

  /// Best cosine above which it probably is.
  static const _certain = 0.25;

  /// Best matches look at least this close to the query, as a share of how close
  /// the best one looks.
  static const _strongShare = 0.6;

  /// Similarity between photos runs far higher than between text and photo.
  static const _photoFloor = 0.45;
  static const _photoStrong = 0.70;

  /// How much a full text match adds. A match on every term outranks all but
  /// the closest visual matches.
  static const _textWeight = 0.8;

  /// The same for a single word that clearly describes something visible. A
  /// receipt for a hot dog must not outrank photos of dogs.
  static const _wordWeight = 0.3;

  final IndexDatabase _database;
  var _vectors = Int8List(0);
  final _rowIds = <int>[];
  final _assetIds = <String>[];
  final _takenAt = <int>[];
  final _kinds = <int>[];
  final _scales = <double>[];
  var _lastId = 0;

  int get length => _rowIds.length;

  /// Loads what changed since the last call.
  void refresh() {
    final ids = _database.photoIds();
    for (var row = length - 1; row >= 0; row--) {
      if (!ids.contains(_rowIds[row])) _removeRow(row);
    }
    // In batches, so the first load of a large index stays small in memory.
    for (final row in _database.photosAfter(_lastId)) {
      _lastId = row.columnAt(0) as int;
      final at = length * embeddingLength;
      if (at + embeddingLength > _vectors.length) {
        final grown = Int8List(math.max(1024 * embeddingLength, _vectors.length * 2));
        grown.setRange(0, at, _vectors);
        _vectors = grown;
      }
      _vectors.setRange(
        at,
        at + embeddingLength,
        Int8List.sublistView(row.columnAt(5) as Uint8List),
      );
      _rowIds.add(_lastId);
      _assetIds.add(row.columnAt(1) as String);
      _takenAt.add(row.columnAt(2) as int);
      _kinds.add(row.columnAt(3) as int);
      _scales.add(row.columnAt(4) as double);
    }
  }

  void _removeRow(int row) {
    final last = length - 1;
    if (row != last) {
      _vectors.setRange(
        row * embeddingLength,
        (row + 1) * embeddingLength,
        _vectors,
        last * embeddingLength,
      );
      _rowIds[row] = _rowIds[last];
      _assetIds[row] = _assetIds[last];
      _takenAt[row] = _takenAt[last];
      _kinds[row] = _kinds[last];
      _scales[row] = _scales[last];
    }
    for (final column in [_rowIds, _assetIds, _takenAt, _kinds, _scales]) {
      column.removeLast();
    }
  }

  /// Finds photos matching [query]. [embedding] is its text embedding, or null
  /// if the query has no description.
  SearchResults search(SearchQuery query, Float32List? embedding) {
    final rows = _filter(query);
    if (embedding == null) {
      rows.sort((a, b) => _takenAt[b].compareTo(_takenAt[a]));
      return SearchResults(
        hits: [
          for (final row in rows.take(_maxHits)) _hit(row, 1, strong: true, text: false),
        ],
        indexed: length,
        ranked: false,
      );
    }

    final cosine = _cosines(rows, embedding);
    final coverage = _textCoverage(query.terms);
    final scored = <({int row, double score, bool text})>[];
    final cosines = <int, double>{};
    final bestCosine = cosine.fold(-1.0, math.max);
    final trustText = query.terms.length > 1 || bestCosine < _certain;
    final textWeight = trustText ? _textWeight : _wordWeight;
    var anyText = false;
    for (var i = 0; i < rows.length; i++) {
      final text = coverage[_rowIds[rows[i]]] ?? 0;
      final visual = math.max(0.0, (cosine[i] - _floor) / _span);
      // Squared, so one common word out of three counts for little.
      final score = visual + textWeight * text * text;
      final full = text > 0.999;
      anyText |= full;
      if (visual > 0 || text >= 0.5) {
        scored.add((row: rows[i], score: score, text: full));
        cosines[rows[i]] = cosine[i];
      }
    }
    scored.sort(_byScore);

    // Photos are judged by their looks against the best-looking one, so that a
    // text match does not push good visual matches down. Beside a text match,
    // though, a doubtful resemblance is not worth showing as a best match.
    final needed = math.max(
      anyText ? _certain : _present,
      _floor + _strongShare * (bestCosine - _floor),
    );
    bool isStrong(({int row, double score, bool text}) s) =>
        (s.text && trustText) || cosines[s.row]! >= needed;
    final strong = scored.where(isStrong);
    final rest = scored.where((s) => !isStrong(s));
    return SearchResults(
      hits: [
        for (final s in strong.followedBy(rest).take(_maxHits))
          _hit(s.row, s.score, strong: isStrong(s), text: s.text),
      ],
      indexed: length,
      certain: (anyText && trustText) || bestCosine >= _certain,
    );
  }

  /// Finds photos that look like [embedding], leaving out [exclude] itself.
  SearchResults similar(Float32List embedding, {String? exclude}) {
    final rows = List.generate(length, (i) => i);
    final cosine = _cosines(rows, embedding);
    final scored = [
      for (final row in rows)
        if (cosine[row] >= _photoFloor && _assetIds[row] != exclude)
          (row: row, score: cosine[row], text: false),
    ]..sort(_byScore);
    return SearchResults(
      hits: [
        for (final s in scored.take(_maxHits))
          _hit(s.row, s.score, strong: s.score >= _photoStrong, text: false),
      ],
      indexed: length,
    );
  }

  int _byScore(
    ({int row, double score, bool text}) a,
    ({int row, double score, bool text}) b,
  ) {
    final order = b.score.compareTo(a.score);
    return order != 0 ? order : _takenAt[b.row].compareTo(_takenAt[a.row]);
  }

  SearchHit _hit(int row, double score, {required bool strong, required bool text}) =>
      SearchHit(
        assetId: _assetIds[row],
        takenAt: DateTime.fromMillisecondsSinceEpoch(_takenAt[row]),
        score: score,
        isStrong: strong,
        matchesText: text,
      );

  List<int> _filter(SearchQuery query) {
    final place = query.place;
    final atPlace = place == null ? null : _database.photosAt(place);
    final start = query.dates?.start.millisecondsSinceEpoch;
    final end = query.dates?.end.millisecondsSinceEpoch;
    final kind = query.kind?.index;
    return [
      for (var row = 0; row < length; row++)
        if ((start == null || (_takenAt[row] >= start && _takenAt[row] < end!)) &&
            (kind == null || _kinds[row] == kind) &&
            (atPlace == null || atPlace.contains(_rowIds[row])))
          row,
    ];
  }

  Float64List _cosines(List<int> rows, Float32List embedding) {
    // Integers throughout: several times faster than converting each byte.
    var peak = 1e-9;
    for (final v in embedding) {
      peak = math.max(peak, v.abs());
    }
    const steps = 8191;
    final query = Int16List(embeddingLength);
    for (var i = 0; i < embeddingLength; i++) {
      query[i] = (embedding[i] / peak * steps).round();
    }
    final vectors = _vectors;
    final out = Float64List(rows.length);
    for (var r = 0; r < out.length; r++) {
      final at = rows[r] * embeddingLength;
      var dot = 0;
      for (var i = 0; i < embeddingLength; i += 4) {
        dot +=
            vectors[at + i] * query[i] +
            vectors[at + i + 1] * query[i + 1] +
            vectors[at + i + 2] * query[i + 2] +
            vectors[at + i + 3] * query[i + 3];
      }
      out[r] = dot * _scales[rows[r]] * peak / steps;
    }
    return out;
  }

  /// For each photo with a match, the share of the query its text covers.
  ///
  /// Rare words weigh more, so in "dinner receipt" a photo that mentions
  /// "receipt" is not buried under every photo that mentions "dinner".
  Map<int, double> _textCoverage(List<String> terms) {
    final covered = <int, double>{};
    var total = 0.0;
    for (final term in terms.take(12)) {
      // Quoted, so that nothing in it is read as FTS5 syntax. Longer words
      // also match as prefixes: "invoice" finds "invoices".
      final matches = _database.textMatches(
        term.length >= 4 ? '"$term" OR "$term"*' : '"$term"',
      );
      final weight = math.log(1 + (length + 1) / (matches.length + 1));
      total += weight;
      for (final id in matches) {
        covered[id] = (covered[id] ?? 0) + weight;
      }
    }
    return covered.map((id, weight) => MapEntry(id, weight / total));
  }
}
