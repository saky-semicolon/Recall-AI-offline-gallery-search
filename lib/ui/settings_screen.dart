import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../gallery/gallery.dart';
import '../search/search_query.dart';
import 'home_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.model});

  final AppModel model;

  static Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String body,
    required String action,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _rebuild(BuildContext context) async {
    final yes = await _confirm(
      context,
      title: 'Analyse all photos again?',
      body: 'Search results will be incomplete until this finishes. Your photos are not changed.',
      action: 'Analyse again',
    );
    if (yes) await model.rebuild();
  }

  Future<void> _erase(BuildContext context) async {
    final navigator = Navigator.of(context);
    final yes = await _confirm(
      context,
      title: 'Erase Recall’s data?',
      body:
          'This erases the search index, recognised text and search history. '
          'Your photos are not changed.',
      action: 'Erase',
    );
    if (!yes) return;
    navigator.popUntil((route) => route.isFirst);
    await model.eraseEverything();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: ListenableBuilder(
      listenable: Listenable.merge([model, model.progress]),
      builder: (context, _) {
        if (model.erasing) return const SizedBox();
        final counts = model.countsByKind;
        int count(PhotoKind kind) => counts[kind] ?? 0;
        final failed = model.failureCount;
        return ListView(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
          children: [
            const _Section('Index'),
            ListTile(
              title: Text('${countOf(model.photoCount, 'photo')} ready to search'),
              subtitle: Text(
                [
                  countOf(count(PhotoKind.screenshot), 'screenshot'),
                  countOf(count(PhotoKind.document), 'document'),
                  if (failed > 0) '$failed couldn’t be read',
                ].join(', '),
              ),
            ),
            SwitchListTile(
              title: const Text('Index new photos'),
              subtitle: const Text('Turn off to pause all analysis'),
              value: !model.paused,
              onChanged: (on) => model.setPaused(!on),
            ),
            SwitchListTile(
              title: const Text('Only while charging'),
              value: model.chargingOnly,
              onChanged: model.paused ? null : model.setChargingOnly,
            ),
            ListTile(
              title: const Text('Analyse all photos again'),
              onTap: () => _rebuild(context),
            ),
            const _Section('Privacy'),
            ListTile(
              title: const Text('Photo access'),
              subtitle: Text(switch (model.access) {
                GalleryAccess.full => 'All photos',
                GalleryAccess.selected => 'Only photos you selected',
                GalleryAccess.none => 'Not allowed',
              }),
              trailing: const Icon(Icons.chevron_right),
              onTap: model.access == GalleryAccess.selected
                  ? model.manageSelection
                  : model.openSystemSettings,
            ),
            ListTile(
              title: const Text('Clear search history'),
              enabled: model.recentQueries.isNotEmpty,
              onTap: () {
                model.clearHistory();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Search history cleared')),
                );
              },
            ),
            ListTile(
              title: Text(
                'Erase Recall’s data',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              subtitle: const Text('Search index, recognised text and history'),
              onTap: () => _erase(context),
            ),
            const _Section('About'),
            ListTile(
              title: const Text('Everything happens on this phone'),
              subtitle: Text(
                '${Platform.isAndroid ? 'Recall has no network permission. ' : ''}'
                'The index is encrypted, and photos leave the app only when you '
                'share one.',
              ),
            ),
            ListTile(
              title: const Text('Licences'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showLicensePage(context: context, applicationName: 'Recall AI'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
              child: Text(
                'Made with love & coffee by Saky ☕',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary),
      ),
    );
  }
}
