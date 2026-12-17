import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../ml/embedding.dart';
import '../search/search_query.dart';
import 'photo_record.dart';

/// Thrown when the database exists but the key does not open it.
class IndexUnreadable implements Exception {
  const IndexUnreadable(this.cause);
  final Object cause;

  @override
  String toString() => 'IndexUnreadable: $cause';
}

/// The encrypted local index.
///
/// Calls are synchronous and short. Several connections may be open at once:
/// the UI and the background worker write, and the search isolate reads.
class IndexDatabase {
  IndexDatabase._(this._db);

  /// Opens or creates the index at [path]. [key] is 64 hexadecimal digits.
  factory IndexDatabase.open(String path, String key) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
      throw ArgumentError('The key must be 64 hexadecimal digits');
    }
    final db = sqlite3.open(path);
    try {
      // Without the cipher build, "PRAGMA key" would be ignored and the index
      // would be written in the clear. Refuse to run instead.
      if (db.select('PRAGMA cipher').isEmpty) {
        throw StateError('This SQLite build has no encryption support');
      }
      db.execute("PRAGMA key = 'raw:$key'");
      try {
        db.select('SELECT count(*) FROM sqlite_master');
      } on SqliteException catch (e) {
        throw IndexUnreadable(e);
      }
      db.execute('PRAGMA busy_timeout = 5000');
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
      db.execute('PRAGMA secure_delete = ON');
      db.execute('PRAGMA foreign_keys = ON');
      final index = IndexDatabase._(db);
      index._migrate();
      return index;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Deletes the files of the index at [path].
  static void deleteFiles(String path) {
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }

  static const _schemaVersion = 1;

  final Database _db;

  late final _insertPhoto = _db.prepare('''
    INSERT INTO photos (asset_id, modified_at, taken_at, width, height, name,
      album, kind, latitude, longitude, city, region, country, scale,
      embedding)
    VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)''', persistent: true);
  late final _insertText = _db.prepare(
    'INSERT INTO photo_text (rowid, content, place, album) VALUES (?,?,?,?)',
    persistent: true,
  );

  void _migrate() {
    if (_db.userVersion == _schemaVersion) return;
    transaction(() {
      // Another connection may have got here first.
      if (_db.userVersion == _schemaVersion) return;
      _db.execute('''
        CREATE TABLE photos (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          asset_id TEXT NOT NULL UNIQUE,
          modified_at INTEGER NOT NULL,
          taken_at INTEGER NOT NULL,
          width INTEGER NOT NULL,
          height INTEGER NOT NULL,
          name TEXT NOT NULL,
          album TEXT NOT NULL,
          kind INTEGER NOT NULL,
          latitude REAL,
          longitude REAL,
          city TEXT,
          region TEXT,
          country TEXT,
          scale REAL NOT NULL,
          embedding BLOB NOT NULL
        );
        CREATE INDEX photos_place ON photos (country, region, city)
          WHERE country IS NOT NULL;
        CREATE VIRTUAL TABLE photo_text USING fts5 (
          content, place, album,
          tokenize = "porter unicode61 remove_diacritics 2", prefix = '3'
        );
        CREATE TABLE failures (
          asset_id TEXT PRIMARY KEY,
          modified_at INTEGER NOT NULL,
          attempts INTEGER NOT NULL,
          reason TEXT NOT NULL
        );
        CREATE TABLE settings (name TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE history (query TEXT PRIMARY KEY, used_at INTEGER NOT NULL);
      ''');
      _db.userVersion = _schemaVersion;
    });
  }

  void close() => _db.close();

  T transaction<T>(T Function() body) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = body();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  // Writing photos -----------------------------------------------------------

  /// Saves [photo]. A [textError] is counted as a failure, so that its text is
  /// tried again although the photo can already be found by its looks.
  void save(PhotoRecord photo, {String? textError}) => transaction(() {
    _save(photo);
    if (textError == null) {
      _db.execute('DELETE FROM failures WHERE asset_id = ?', [photo.assetId]);
    } else {
      _countFailure(photo.assetId, photo.modifiedAt, textError);
    }
  });

  /// Saves many photos at once, which is far quicker than one by one.
  void saveAll(Iterable<PhotoRecord> photos) =>
      transaction(() => photos.forEach(_save));

  void _save(PhotoRecord photo) {
    _deleteRow(photo.assetId);
    final place = photo.place;
    _insertPhoto.execute([
      photo.assetId,
      photo.modifiedAt,
      photo.takenAt.millisecondsSinceEpoch,
      photo.width,
      photo.height,
      photo.name,
      photo.album,
      photo.kind.index,
      photo.latitude,
      photo.longitude,
      place?.city,
      place?.region,
      place?.country,
      photo.embedding.scale,
      Uint8List.sublistView(photo.embedding.bytes),
    ]);
    _insertText.execute([
      _db.lastInsertRowId,
      photo.text,
      place?.label ?? '',
      photo.album,
    ]);
  }

  void _deleteRow(String assetId) {
    final rows = _db.select('SELECT id FROM photos WHERE asset_id = ?', [assetId]);
    if (rows.isEmpty) return;
    final id = rows.single['id'];
    _db.execute('DELETE FROM photo_text WHERE rowid = ?', [id]);
    _db.execute('DELETE FROM photos WHERE id = ?', [id]);
  }

  void remove(Iterable<String> assetIds) => transaction(() {
    for (final id in assetIds) {
      _deleteRow(id);
      _db.execute('DELETE FROM failures WHERE asset_id = ?', [id]);
    }
  });

  void recordFailure(String assetId, int modifiedAt, String reason) =>
      transaction(() {
        _deleteRow(assetId); // An edited photo must not keep its old content.
        _countFailure(assetId, modifiedAt, reason);
      });

  void _countFailure(String assetId, int modifiedAt, String reason) => _db.execute(
    '''
    INSERT INTO failures VALUES (?1, ?2, 1, ?3)
    ON CONFLICT (asset_id) DO UPDATE SET
      attempts = iif(modified_at = ?2, attempts + 1, 1),
      modified_at = ?2, reason = ?3''',
    [assetId, modifiedAt, reason],
  );

  // Reading for the indexer --------------------------------------------------

  /// Modification time of every indexed photo, by asset id.
  Map<String, int> indexedVersions() => {
    for (final row in _db.select('SELECT asset_id, modified_at FROM photos'))
      row.columnAt(0) as String: row.columnAt(1) as int,
  };

  /// Photos that failed, with the version that failed and how often.
  Map<String, ({int modifiedAt, int attempts})> failures() => {
    for (final row in _db.select('SELECT asset_id, modified_at, attempts FROM failures'))
      row.columnAt(0) as String: (
        modifiedAt: row.columnAt(1) as int,
        attempts: row.columnAt(2) as int,
      ),
  };

  // Reading for the UI -------------------------------------------------------

  int get photoCount => _scalar('SELECT count(*) FROM photos');

  /// Photos that cannot be found at all.
  int get failureCount => _scalar('''
    SELECT count(*) FROM failures
    WHERE asset_id NOT IN (SELECT asset_id FROM photos)''');

  int _scalar(String sql) => _db.select(sql).single.columnAt(0) as int;

  Map<PhotoKind, int> countsByKind() => {
    for (final row in _db.select('SELECT kind, count(*) FROM photos GROUP BY kind'))
      PhotoKind.values[row.columnAt(0) as int]: row.columnAt(1) as int,
  };

  PhotoDetails? details(String assetId) {
    final rows = _db.select(
      '''
      SELECT p.*, t.content, t.place FROM photos p
      JOIN photo_text t ON t.rowid = p.id WHERE p.asset_id = ?''',
      [assetId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return PhotoDetails(
      takenAt: DateTime.fromMillisecondsSinceEpoch(row['taken_at'] as int),
      width: row['width'] as int,
      height: row['height'] as int,
      name: row['name'] as String,
      album: row['album'] as String,
      kind: PhotoKind.values[row['kind'] as int],
      text: row['content'] as String,
      place: row['place'] as String,
    );
  }

  Float32List? embeddingOf(String assetId) {
    final rows = _db.select(
      'SELECT embedding, scale FROM photos WHERE asset_id = ?',
      [assetId],
    );
    if (rows.isEmpty) return null;
    return PackedEmbedding(
      Int8List.sublistView(rows.single['embedding'] as Uint8List),
      rows.single['scale'] as double,
    ).unpack();
  }

  /// Every city, region and country in the index.
  Set<String> placeNames() => {
    for (final row in _db.select('''
      SELECT city FROM photos WHERE country IS NOT NULL
      UNION SELECT region FROM photos WHERE country IS NOT NULL
      UNION SELECT country FROM photos WHERE country IS NOT NULL'''))
      if ((row.columnAt(0) as String).isNotEmpty) row.columnAt(0) as String,
  };

  // Reading for the search isolate -------------------------------------------

  /// Photos saved after the one with row id [id], oldest first.
  ///
  /// Saving always inserts a new row and AUTOINCREMENT never reuses an id, so
  /// this covers edits too. Compare with [photoIds] to find removals.
  ResultSet photosAfter(int id) => _db.select(
    '''
    SELECT id, asset_id, taken_at, kind, scale, embedding
    FROM photos WHERE id > ? ORDER BY id''',
    [id],
  );

  Set<int> photoIds() => {
    for (final row in _db.select('SELECT id FROM photos')) row.columnAt(0) as int,
  };

  Set<int> photosAt(String place) => {
    for (final row in _db.select(
      'SELECT id FROM photos WHERE city = ?1 OR region = ?1 OR country = ?1',
      [place],
    ))
      row.columnAt(0) as int,
  };

  /// Ids of photos whose text matches the FTS5 [expression].
  Set<int> textMatches(String expression) => {
    for (final row in _db.select(
      'SELECT rowid FROM photo_text WHERE photo_text MATCH ?',
      [expression],
    ))
      row.columnAt(0) as int,
  };

  // Settings, history and the indexer lease ----------------------------------

  String? setting(String name) {
    final rows = _db.select('SELECT value FROM settings WHERE name = ?', [name]);
    return rows.isEmpty ? null : rows.single.columnAt(0) as String;
  }

  void setSetting(String name, String value) => _db.execute(
    'INSERT OR REPLACE INTO settings VALUES (?, ?)',
    [name, value],
  );

  List<String> recentQueries({int limit = 8}) => [
    for (final row in _db.select(
      'SELECT query FROM history ORDER BY used_at DESC LIMIT ?',
      [limit],
    ))
      row.columnAt(0) as String,
  ];

  void rememberQuery(String query, DateTime at) => transaction(() {
    _db.execute('INSERT OR REPLACE INTO history VALUES (?, ?)', [
      query,
      at.millisecondsSinceEpoch,
    ]);
    _db.execute('''
      DELETE FROM history WHERE query NOT IN
        (SELECT query FROM history ORDER BY used_at DESC LIMIT 50)''');
  });

  void forgetQuery(String query) =>
      _db.execute('DELETE FROM history WHERE query = ?', [query]);

  void clearHistory() => _db.execute('DELETE FROM history');

  static const _lease = 'indexer_lease';
  static const _leaseTime = Duration(minutes: 2);

  /// Makes [owner] the only indexer. Fails if another owner's lease is still
  /// live, unless [preempt] is set.
  bool acquireLease(String owner, DateTime now, {bool preempt = false}) =>
      transaction(() {
        final current = setting(_lease)?.split('|');
        final live =
            current != null && int.parse(current[1]) > now.millisecondsSinceEpoch;
        if (live && current[0] != owner && !preempt) return false;
        _writeLease(owner, now);
        return true;
      });

  /// Extends the lease. Returns false if someone else has taken it.
  bool renewLease(String owner, DateTime now) => transaction(() {
    if (setting(_lease)?.split('|').first != owner) return false;
    _writeLease(owner, now);
    return true;
  });

  void _writeLease(String owner, DateTime now) =>
      setSetting(_lease, '$owner|${now.add(_leaseTime).millisecondsSinceEpoch}');

  void releaseLease(String owner) => _db.execute(
    "DELETE FROM settings WHERE name = '$_lease' AND value LIKE ? || '|%'",
    [owner],
  );

  /// Prepares the index for embeddings from model [version]. Photos analysed
  /// by another model are forgotten, because their embeddings mean nothing to
  /// this one; the indexer then analyses them again.
  void useModel(String version) {
    if (setting('model') == version) return;
    if (photoCount > 0) clearPhotos();
    setSetting('model', version);
  }

  /// Forgets every photo but keeps settings.
  void clearPhotos() {
    transaction(() {
      _db.execute('DELETE FROM photo_text');
      _db.execute('DELETE FROM photos');
      _db.execute('DELETE FROM failures');
    });
    _db.execute('VACUUM');
  }

  void checkpoint() => _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
}
