import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/index_database.dart';
import '../data/photo_record.dart';
import '../data/place_lookup.dart';
import '../gallery/gallery.dart';
import '../gallery/photo_analyzer.dart';
import '../ml/clip_encoder.dart';
import '../ml/document_classifier.dart';
import '../ml/embedding.dart';

/// Why indexing is not running although photos are waiting.
enum PauseReason { user, lowBattery, notCharging, noAccess }

@immutable
class IndexProgress {
  const IndexProgress({
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.pause,
    this.error,
  });

  final bool running;

  /// Photos handled in this run, including any that could not be read.
  final int done;

  /// Photos this run set out to index.
  final int total;
  final PauseReason? pause;

  /// Set when the run stopped for a reason other than a single bad photo.
  final String? error;

  int get remaining => total - done;
}

/// Decides whether indexing may continue right now.
typedef PowerCheck = Future<PauseReason?> Function();

/// Keeps the index in step with the gallery.
///
/// Each run compares modification times and only analyses photos that are new
/// or changed, newest first. Every photo is committed on its own, so a run can
/// stop at any point and the next one carries on from there.
class Indexer {
  Indexer({
    required this.owner,
    required this.database,
    required this.gallery,
    required this.analyzer,
    required this.encoder,
    required this.classifier,
    required this.places,
    required this.mayContinue,
    this.clock = DateTime.now,
  });

  /// Identifies this indexer in the database lease.
  final String owner;
  final IndexDatabase database;
  final Gallery gallery;
  final PhotoAnalyzer analyzer;
  final ImageEncoder encoder;
  final Future<DocumentClassifier> Function() classifier;
  final Future<PlaceLookup> Function() places;
  final PowerCheck mayContinue;
  final DateTime Function() clock;

  static const _maxAttempts = 3;
  static const _powerCheckInterval = Duration(seconds: 30);

  final progress = ValueNotifier(const IndexProgress());
  Future<void>? _run;
  bool _again = false;
  bool _stop = false;

  /// Brings the index up to date. Calls during a run are merged into it.
  ///
  /// With [preempt], takes over from an indexer in another isolate.
  /// Stops early once [deadline] passes.
  Future<void> sync({bool preempt = false, DateTime? deadline}) {
    final current = _run;
    if (current != null) {
      // A run that is stopping will not look again, so start a new one after it.
      if (_stop) return current.then((_) => sync(preempt: preempt, deadline: deadline));
      _again = true;
      return current;
    }
    return _run = _syncUntilSettled(preempt, deadline).whenComplete(() {
      _run = null;
    });
  }

  /// Stops after the current photo.
  Future<void> stop() async {
    _stop = true;
    await _run;
  }

  Future<void> _syncUntilSettled(bool preempt, DateTime? deadline) async {
    _stop = false;
    PauseReason? pause;
    String? error;
    try {
      if (await gallery.access() == GalleryAccess.none) {
        pause = PauseReason.noAccess;
        return;
      }
      if (!database.acquireLease(owner, clock(), preempt: preempt)) return;
      do {
        _again = false;
        pause = await _syncOnce(deadline);
      } while (_again && !_stop && pause == null && !_past(deadline));
    } catch (e, stack) {
      error = e.toString();
      debugPrint('Indexing stopped: $e\n$stack');
    } finally {
      try {
        database.releaseLease(owner);
        await encoder.release();
        await analyzer.release();
      } catch (e) {
        debugPrint('Indexer clean-up failed: $e');
      }
      progress.value = IndexProgress(
        done: progress.value.done,
        total: progress.value.total,
        pause: pause,
        error: error,
      );
    }
  }

  bool _past(DateTime? deadline) => deadline != null && clock().isAfter(deadline);

  Future<PauseReason?> _syncOnce(DateTime? deadline) async {
    final photos = await gallery.photos();
    final indexed = database.indexedVersions();
    final failures = database.failures();
    await _removeMissing(photos, indexed.keys.followedBy(failures.keys));

    final waiting = [
      for (final photo in photos)
        // A photo can be indexed and still have a failure, if only its text is
        // missing.
        if ((indexed[photo.id] != photo.modifiedAt || failures.containsKey(photo.id)) &&
            !_gaveUp(failures[photo.id], photo.modifiedAt))
          photo,
    ];
    progress.value = IndexProgress(total: waiting.length);
    if (waiting.isEmpty) return null;

    DateTime? lastPowerCheck;
    for (final (i, photo) in waiting.indexed) {
      progress.value = IndexProgress(
        running: progress.value.running,
        done: i,
        total: waiting.length,
      );
      if (_stop || _past(deadline)) return null;
      if (lastPowerCheck == null ||
          clock().difference(lastPowerCheck) > _powerCheckInterval) {
        lastPowerCheck = clock();
        final pause = await mayContinue();
        if (pause != null) return pause;
      }
      if (!database.renewLease(owner, clock())) return null;
      progress.value = IndexProgress(running: true, done: i, total: waiting.length);
      await _index(photo);
    }
    progress.value = IndexProgress(done: waiting.length, total: waiting.length);
    return null;
  }

  static bool _gaveUp(({int modifiedAt, int attempts})? failure, int modifiedAt) =>
      failure != null &&
      failure.modifiedAt == modifiedAt &&
      failure.attempts >= _maxAttempts;

  /// Drops photos that were deleted, or that the user no longer shares.
  Future<void> _removeMissing(
    List<GalleryPhoto> photos,
    Iterable<String> known,
  ) async {
    final visible = {for (final photo in photos) photo.id};
    final gone = <String>[];
    for (final id in known) {
      // Paging can skip a photo if the gallery changes meanwhile, so ask.
      if (!visible.contains(id) && !await gallery.exists(id)) gone.add(id);
    }
    if (gone.isNotEmpty) database.remove(gone);
  }

  Future<void> _index(GalleryPhoto photo) async {
    final PhotoContent content;
    try {
      content = await analyzer.analyzeAsset(photo.id);
    } on PhotoUnreadable catch (e) {
      if (e.gone) {
        // Deleted since the listing, or access was withdrawn.
        database.remove([photo.id]);
      } else {
        database.recordFailure(photo.id, photo.modifiedAt, e.reason);
      }
      return;
    }
    final PackedEmbedding embedding;
    try {
      embedding = PackedEmbedding.pack(await encoder.encode(content.rgb));
    } on FormatException catch (e) {
      database.recordFailure(photo.id, photo.modifiedAt, e.message);
      return;
    }

    ({double latitude, double longitude})? location;
    try {
      location = await gallery.location(photo.id);
    } catch (e) {
      debugPrint('No location for a photo: $e'); // Optional information.
    }
    final text = content.text.trim();
    database.save(
      PhotoRecord(
        assetId: photo.id,
        modifiedAt: photo.modifiedAt,
        takenAt: photo.takenAt,
        width: photo.width,
        height: photo.height,
        name: photo.name,
        album: photo.album,
        kind: kindOf(
          isScreenshot: photo.isScreenshot,
          looksLikeDocument: (await classifier()).isDocument(embedding, text),
        ),
        text: text,
        embedding: embedding,
        latitude: location?.latitude,
        longitude: location?.longitude,
        place: location == null
            ? null
            : (await places()).nearest(location.latitude, location.longitude),
      ),
      textError: content.textError,
    );
  }
}
