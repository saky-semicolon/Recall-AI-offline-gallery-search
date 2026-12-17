import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';
import 'ui/welcome_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      ['MobileCLIP2-S2 (Apple)'],
      'Apple Machine Learning Research Model is licensed under the Apple '
      'Machine Learning Research Model License Agreement. The model was '
      'modified: it was converted to ONNX, and its weights are stored as 16-bit '
      'floats (images) and 8-bit integers (text).\n\n'
      '${await rootBundle.loadString('assets/model/LICENSE.txt')}',
    );
    yield const LicenseEntryWithLineBreaks(
      ['GeoNames'],
      'Place names are from GeoNames (geonames.org), licensed under Creative '
      'Commons Attribution 4.0. The data was reduced to cities with more than '
      '15,000 inhabitants.',
    );
  });
  runApp(const RecallApp());
}

class RecallApp extends StatelessWidget {
  const RecallApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Recall AI',
    theme: recallTheme(Brightness.light),
    darkTheme: recallTheme(Brightness.dark),
    // The photo viewer overrides this, so that it is restored afterwards.
    builder: (context, child) => AnnotatedRegion(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light.copyWith(systemNavigationBarColor: Colors.transparent)
          : SystemUiOverlayStyle.dark.copyWith(systemNavigationBarColor: Colors.transparent),
      child: child!,
    ),
    home: const _Launcher(),
  );
}

/// Opens the index, then shows the welcome or home screen.
class _Launcher extends StatefulWidget {
  const _Launcher();

  @override
  State<_Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<_Launcher> {
  late Future<AppModel> _start = AppModel.start();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _start,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _StartError(
          error: snapshot.error!,
          onRetry: () => setState(() => _start = AppModel.start()),
        );
      }
      final model = snapshot.data;
      if (model == null) return const Scaffold();
      return ListenableBuilder(
        listenable: model,
        builder: (context, _) => model.erasing
            ? const Scaffold()
            : model.welcomed
            ? HomeScreen(model: model)
            : WelcomeScreen(model: model),
      );
    },
  );
}

class _StartError extends StatelessWidget {
  const _StartError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Recall couldn’t open its index',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Your photos are not affected. Check that the phone has free '
              'storage, then try again.',
            ),
            const SizedBox(height: 16),
            Text('$error', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 24),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    ),
  );
}
