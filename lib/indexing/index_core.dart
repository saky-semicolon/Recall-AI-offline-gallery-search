import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/index_database.dart';
import '../data/index_key.dart';
import '../data/place_lookup.dart';
import '../gallery/gallery.dart';
import '../gallery/photo_analyzer.dart';
import '../ml/clip_encoder.dart';
import '../ml/document_classifier.dart';
import '../ml/model_store.dart';
import 'indexer.dart';

/// Names of the values kept in the settings table.
abstract final class Settings {
  static const paused = 'paused';
  static const chargingOnly = 'charging_only';

  /// Set once the user has finished the welcome screen.
  static const welcomed = 'welcomed';
}

extension Flags on IndexDatabase {
  bool flag(String name) => setting(name) == '1';
  void setFlag(String name, bool value) => setSetting(name, value ? '1' : '0');
}

/// The open index and the indexer that feeds it. The app and the background
/// worker each have their own.
class IndexCore {
  IndexCore._(this.database, this.path, this.key, this.indexer, this.models);

  final IndexDatabase database;
  final String path;
  final String key;
  final Indexer indexer;
  final Future<ModelStore> models;

  static Future<String> databasePath() async =>
      p.join((await getApplicationSupportDirectory()).path, 'index.db');

  /// Opens the index for the app, starting afresh if it cannot be decrypted.
  /// Everything in it can be rebuilt from the gallery.
  static Future<IndexCore> openOrCreate() async {
    final path = await databasePath();
    String? key;
    try {
      key = await IndexKey.read();
    } catch (e) {
      // Android drops Keystore keys in rare cases, such as a restored device.
      debugPrint('The index key is unreadable: $e');
      await IndexKey.delete();
    }
    if (key != null) {
      try {
        return await _open(path, key);
      } on IndexUnreadable catch (e) {
        debugPrint('Starting a new index: $e');
      }
    }
    IndexDatabase.deleteFiles(path);
    return _open(path, await IndexKey.create());
  }

  /// Opens the index for background work. Never creates or resets anything.
  static Future<IndexCore?> openExisting() async {
    try {
      final key = await IndexKey.read();
      if (key == null) return null;
      return await _open(await databasePath(), key, owner: 'background');
    } catch (e) {
      debugPrint('The index is not available in the background: $e');
      return null;
    }
  }

  static Future<IndexCore> _open(String path, String key, {String owner = 'app'}) async {
    final database = IndexDatabase.open(path, key);
    final ModelStore store;
    try {
      store = await ModelStore.open();
      database.useModel(store.version);
    } catch (_) {
      database.close();
      rethrow;
    }
    final models = Future.value(store);
    Future<DocumentClassifier>? classifier;
    Future<PlaceLookup>? places;
    return IndexCore._(
      database,
      path,
      key,
      Indexer(
        owner: owner,
        database: database,
        gallery: const DeviceGallery(),
        analyzer: PhotoAnalyzer.forPlatform(),
        encoder: ClipImageEncoder(models),
        classifier: () => classifier ??= DocumentClassifier.load(),
        places: () => places ??= _loadPlaces(),
        mayContinue: () => _powerCheck(database),
      ),
      models,
    );
  }

  static Future<PlaceLookup> _loadPlaces() async => compute(
    PlaceLookup.parse,
    await rootBundle.loadString('assets/places/cities.tsv', cache: false),
  );

  static const _lowBattery = 15;

  static Future<PauseReason?> _powerCheck(IndexDatabase database) async {
    if (database.flag(Settings.paused)) return PauseReason.user;
    try {
      final battery = Battery();
      final state = await battery.batteryState;
      final plugged = state != BatteryState.discharging && state != BatteryState.unknown;
      if (plugged) return null;
      if (database.flag(Settings.chargingOnly)) return PauseReason.notCharging;
      if (await battery.batteryLevel < _lowBattery) return PauseReason.lowBattery;
    } on PlatformException catch (e) {
      debugPrint('Battery state unknown: $e');
    }
    return null;
  }

  Future<void> close() async {
    await indexer.stop();
    database.close();
  }
}
