import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:photo_manager/photo_manager.dart';

import 'data/index_database.dart';
import 'data/index_key.dart';
import 'data/photo_record.dart';
import 'gallery/gallery.dart';
import 'gallery/photo_analyzer.dart';
import 'indexing/background.dart';
import 'indexing/index_core.dart';
import 'indexing/indexer.dart';
import 'ml/clip_encoder.dart';
import 'ml/embedding.dart';
import 'search/query_parser.dart';
import 'search/search_index.dart';
import 'search/search_query.dart';
import 'search/search_service.dart';

/// A finished search together with how the query was understood.
class SearchOutcome {
  const SearchOutcome(this.query, this.results);
  final SearchQuery query;
  final SearchResults results;
}

/// The state and actions behind the screens.
class AppModel extends ChangeNotifier with WidgetsBindingObserver {
  AppModel._(this._core, this._search) {
    _attach();
    WidgetsBinding.instance.addObserver(this);
  }

  static Future<AppModel> start() async {
    await BackgroundIndexing.initialize();
    final core = await IndexCore.openOrCreate();
    final model = AppModel._(core, await SearchService.start(core.path, core.key));
    await model._resume();
    return model;
  }

  static const _gallery = DeviceGallery();

  IndexCore _core;
  SearchService _search;
  late ClipTextEncoder _text;
  StreamSubscription<BatteryState>? _battery;
  Timer? _galleryTimer;
  var _watching = false;
  var _foreground = true;
  var _erasing = false;
  var _lastCount = 0;

  IndexDatabase get _db => _core.database;

  GalleryAccess _access = GalleryAccess.none;
  GalleryAccess get access => _access;

  ValueListenable<IndexProgress> get progress => _core.indexer.progress;

  /// While true, the index is closed and nothing may be read from it.
  bool get erasing => _erasing;

  bool get welcomed => _db.flag(Settings.welcomed);
  int get photoCount => _db.photoCount;
  int get failureCount => _db.failureCount;
  Map<PhotoKind, int> get countsByKind => _db.countsByKind();
  List<String> get recentQueries => _db.recentQueries();
  PhotoDetails? details(String assetId) => _db.details(assetId);

  void _attach() {
    _text = ClipTextEncoder(_core.models);
    _lastCount = _db.photoCount;
    progress.addListener(_onProgress);
  }

  /// Tells listeners about new photos, but not for every single one.
  void _onProgress() {
    final count = _db.photoCount;
    final settled = !progress.value.running;
    if (settled || (count - _lastCount).abs() >= 12 || (_lastCount < 12 && count != _lastCount)) {
      _lastCount = count;
      notifyListeners();
    }
  }

  // Life cycle ---------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed when !_foreground:
        _foreground = true;
        unawaited(_resume());
      case AppLifecycleState.paused when _foreground:
        _foreground = false;
        unawaited(_suspend());
      default:
        break;
    }
  }

  Future<void> _resume() async {
    if (_erasing) return;
    final before = _access;
    _access = await _gallery.access();
    if (_access != before) notifyListeners();
    if (_erasing || _access == GalleryAccess.none || !welcomed) return;
    if (!_watching) {
      _watching = true;
      PhotoManager.addChangeCallback(_onGalleryChange);
      await PhotoManager.startChangeNotify();
    }
    _battery ??= Battery().onBatteryStateChanged.listen((_) {
      final waiting = progress.value.pause;
      if (waiting == PauseReason.lowBattery || waiting == PauseReason.notCharging) {
        _sync();
      }
    }, onError: (Object e) => debugPrint('Battery events unavailable: $e'));
    unawaited(_search.warmUp().catchError((Object e) => debugPrint('$e')));
    _sync();
    await BackgroundIndexing.schedule(chargingOnly: chargingOnly);
  }

  /// Hands unfinished indexing to the background worker and frees the models.
  Future<void> _suspend() async {
    _galleryTimer?.cancel();
    if (_erasing) return;
    await _core.indexer.stop();
    await _text.release();
    if (_foreground || _erasing || !welcomed) return;
    final state = progress.value;
    if (state.remaining > 0 && state.pause != PauseReason.user) {
      await BackgroundIndexing.continueSoon(chargingOnly: chargingOnly);
    }
  }

  void _onGalleryChange(MethodCall _) {
    // Saving a burst sends many notifications; wait for a quiet moment.
    _galleryTimer?.cancel();
    _galleryTimer = Timer(const Duration(seconds: 2), _sync);
  }

  void _sync() {
    // After an erase, wait for the user to come through the welcome screen again.
    if (_foreground && !_erasing && welcomed) unawaited(_core.indexer.sync(preempt: true));
  }

  // Access -------------------------------------------------------------------

  Future<void> requestAccess() async {
    _access = await _gallery.requestAccess();
    if (_access != GalleryAccess.none) _db.setFlag(Settings.welcomed, true);
    notifyListeners();
    await _resume();
  }

  Future<void> openSystemSettings() => PhotoManager.openSetting();

  /// Lets the user change which photos are shared, where the OS supports it.
  Future<void> manageSelection() async {
    await PhotoManager.presentLimited(type: RequestType.image);
    _access = await _gallery.access();
    notifyListeners();
    _sync();
  }

  // Search -------------------------------------------------------------------

  Future<SearchOutcome> search(
    String input, {
    Set<QueryFilter> ignore = const {},
    PhotoKind? kind,
  }) async {
    final parsed = QueryParser(now: DateTime.now(), places: _db.placeNames())
        .parse(input, ignore: ignore);
    final query = SearchQuery(
      text: parsed.text,
      terms: parsed.terms,
      dates: parsed.dates,
      place: parsed.place,
      kind: kind ?? parsed.kind,
    );
    // The thresholds in SearchIndex were measured with this wording; see
    // docs/MODEL_EVALUATION.md.
    final embedding = query.text.isEmpty
        ? null
        : await _text.encode('a photo of ${query.text}');
    return SearchOutcome(query, await _search.search(query, embedding));
  }

  Future<SearchResults> similarTo(String assetId) async {
    final embedding = _db.embeddingOf(assetId);
    if (embedding == null) return const SearchResults(hits: [], indexed: 0);
    return _search.similar(embedding, exclude: assetId);
  }

  /// Finds photos that look like the image file at [path].
  Future<SearchResults> similarToFile(String path) async {
    final pixels = await PhotoAnalyzer.forPlatform().readFile(path);
    final encoder = ClipImageEncoder(_core.models);
    try {
      final values = await encoder.encode(pixels);
      return await _search.similar(Float32List.fromList(normalized(values)));
    } finally {
      await encoder.release();
    }
  }

  /// Loads the text model ahead of the first keystroke.
  void prepareSearch() =>
      unawaited(_text.encode('a photo').then((_) {}, onError: (Object e) => debugPrint('$e')));

  void rememberQuery(String query) {
    if (query.trim().isEmpty) return;
    _db.rememberQuery(query.trim(), DateTime.now());
    notifyListeners();
  }

  void forgetQuery(String query) {
    _db.forgetQuery(query);
    notifyListeners();
  }

  void clearHistory() {
    _db.clearHistory();
    notifyListeners();
  }

  // Indexing settings --------------------------------------------------------

  bool get paused => _db.flag(Settings.paused);
  bool get chargingOnly => _db.flag(Settings.chargingOnly);

  Future<void> setPaused(bool value) async {
    _db.setFlag(Settings.paused, value);
    notifyListeners();
    // A fresh run reports the pause, and how much is waiting.
    if (value) await _core.indexer.stop();
    _sync();
  }

  Future<void> setChargingOnly(bool value) async {
    _db.setFlag(Settings.chargingOnly, value);
    notifyListeners();
    if (value) await _core.indexer.stop();
    _sync();
    await BackgroundIndexing.schedule(chargingOnly: value);
  }

  /// Analyses the whole gallery again.
  Future<void> rebuild() async {
    await _core.indexer.stop();
    _db.clearPhotos();
    notifyListeners();
    _sync();
  }

  /// Erases everything the app knows, including the encryption key, and
  /// returns to the welcome screen.
  Future<void> eraseEverything() async {
    if (_erasing) return;
    _erasing = true;
    notifyListeners();
    try {
      _galleryTimer?.cancel();
      await BackgroundIndexing.cancelAll();
      progress.removeListener(_onProgress);
      await _search.close();
      await _text.release();
      await _core.close();
      IndexDatabase.deleteFiles(_core.path);
      await IndexKey.delete();
      await PhotoManager.clearFileCache();
      _core = await IndexCore.openOrCreate();
      _search = await SearchService.start(_core.path, _core.key);
      _attach();
    } finally {
      _erasing = false;
      notifyListeners();
    }
  }
}
