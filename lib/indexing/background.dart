import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:recall_media/recall_media.dart';
import 'package:workmanager/workmanager.dart';

import 'index_core.dart';
import 'indexer.dart';

/// Schedules indexing for when the app is closed.
///
/// On Android a job watches the gallery and WorkManager runs the worker, plus a
/// few times a day in case a change was missed. On iOS the system picks the
/// moment, usually while charging overnight.
abstract final class BackgroundIndexing {
  static const _onChange = 'recall.on_change';
  static const _periodic = 'recall.periodic';
  static const _continue = 'recall.continue';

  /// Also listed under BGTaskSchedulerPermittedIdentifiers in Info.plist.
  static const _iosTask = 'com.recallai.recallAi.index';

  /// WorkManager stops a worker after ten minutes.
  static const _androidBudget = Duration(minutes: 8);
  static const _iosBudget = Duration(minutes: 4);

  static Future<void> initialize() => Workmanager().initialize(backgroundMain);

  static Constraints _constraints(bool chargingOnly) =>
      Constraints(requiresBatteryNotLow: true, requiresCharging: chargingOnly);

  /// Keeps the index current while the app is closed.
  static Future<void> schedule({required bool chargingOnly}) async {
    if (Platform.isIOS) {
      await Workmanager().registerProcessingTask(
        _iosTask,
        _iosTask,
        constraints: Constraints(requiresCharging: chargingOnly),
      );
      return;
    }
    await Workmanager().registerPeriodicTask(
      _periodic,
      _periodic,
      frequency: const Duration(hours: 6),
      initialDelay: const Duration(hours: 6),
      constraints: _constraints(chargingOnly),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
    await RecallMedia.watchGallery(task: _onChange, chargingOnly: chargingOnly);
  }

  /// Carries on with photos that are still waiting when the app closes.
  static Future<void> continueSoon({
    required bool chargingOnly,
    ExistingWorkPolicy policy = ExistingWorkPolicy.replace,
  }) async {
    if (Platform.isIOS) return schedule(chargingOnly: chargingOnly);
    await Workmanager().registerOneOffTask(
      _continue,
      _continue,
      initialDelay: const Duration(seconds: 10),
      constraints: _constraints(chargingOnly),
      existingWorkPolicy: policy,
    );
  }

  static Future<void> cancelAll() async {
    if (Platform.isAndroid) await RecallMedia.unwatchGallery();
    await Workmanager().cancelAll();
  }
}

/// Entry point of the background isolate.
@pragma('vm:entry-point')
void backgroundMain() {
  Indexer? active;
  Workmanager().executeTask(
    (task, _) async {
      WidgetsFlutterBinding.ensureInitialized();
      final core = await IndexCore.openExisting();
      if (core == null) return true;
      try {
        active = core.indexer;
        final budget = Platform.isIOS
            ? BackgroundIndexing._iosBudget
            : BackgroundIndexing._androidBudget;
        await core.indexer.sync(deadline: DateTime.now().add(budget));
        final progress = core.indexer.progress.value;
        final chargingOnly = core.database.flag(Settings.chargingOnly);
        if (Platform.isIOS) {
          await BackgroundIndexing.schedule(chargingOnly: chargingOnly);
        } else {
          if (progress.remaining > 0 && progress.pause == null && progress.error == null) {
            await BackgroundIndexing.continueSoon(
              chargingOnly: chargingOnly,
              // Waits for this run to end; replacing would cancel it.
              policy: ExistingWorkPolicy.append,
            );
          }
        }
        debugPrint('$task: ${progress.done} of ${progress.total} photos indexed');
        return true;
      } catch (e, stack) {
        debugPrint('Background indexing failed: $e\n$stack');
        return true; // The next trigger tries again.
      } finally {
        active = null;
        await core.close();
      }
    },
    onTaskStopped: (_, _) async => active?.stop(),
  );
}
