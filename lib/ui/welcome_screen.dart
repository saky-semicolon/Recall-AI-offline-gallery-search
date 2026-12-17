import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../gallery/gallery.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.model});

  final AppModel model;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  var _asking = false;
  var _refused = false;

  Future<void> _ask() async {
    setState(() => _asking = true);
    try {
      await widget.model.requestAccess();
    } finally {
      if (mounted) {
        setState(() {
          _asking = false;
          _refused = widget.model.access == GalleryAccess.none;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
                    children: [
                      Text(
                        'Find any photo by describing it',
                        style: theme.textTheme.displaySmall,
                      ),
                      const SizedBox(height: 16),
                      const _SampleQueries(),
                      const SizedBox(height: 32),
                      _Point(
                        icon: Icons.airplanemode_active_outlined,
                        title: 'Works without internet',
                        body: Platform.isAndroid
                            ? 'Recall has no network permission, so your photos '
                                  'cannot be sent anywhere.'
                            : 'Your photos are analysed on this phone and are '
                                  'never uploaded.',
                      ),
                      const _Point(
                        icon: Icons.lock_outline,
                        title: 'Encrypted on this phone',
                        body:
                            'What Recall learns about your photos stays here, '
                            'locked with a key this phone protects.',
                      ),
                      const _Point(
                        icon: Icons.photo_library_outlined,
                        title: 'Leaves your photos alone',
                        body: 'Recall only reads them. Nothing is moved or changed.',
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_refused)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            'Recall needs to see photos before it can find them. '
                            'If the prompt no longer appears, allow Photos in '
                            'system settings.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                      FilledButton(
                        onPressed: _asking ? null : _ask,
                        child: const Text('Allow access to photos'),
                      ),
                      if (_refused)
                        TextButton(
                          onPressed: widget.model.openSystemSettings,
                          child: const Text('Open system settings'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SampleQueries extends StatelessWidget {
  const _SampleQueries();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final sample in const [
          'standing beside the ocean',
          'restaurant receipts from last month',
          'screenshots about machine learning',
        ])
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: theme.colorScheme.surfaceContainer,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.search, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Flexible(child: Text(sample)),
              ],
            ),
          ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: theme.colorScheme.primary),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
