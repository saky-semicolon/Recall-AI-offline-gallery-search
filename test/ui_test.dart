import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recall_ai/search/search_index.dart';
import 'package:recall_ai/ui/home_screen.dart';
import 'package:recall_ai/ui/photo_grid.dart';
import 'package:recall_ai/ui/theme.dart';

void main() {
  final hit = SearchHit(
    assetId: '7',
    takenAt: DateTime(2026, 3, 5),
    score: 1,
    isStrong: true,
    matchesText: true,
  );

  testWidgets('a screen reader can name and open a photo', (tester) async {
    final semantics = tester.ensureSemantics();
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: recallTheme(Brightness.light),
        home: Center(
          child: SizedBox.square(
            dimension: 120,
            child: PhotoTile(hit: hit, onTap: () => opened++),
          ),
        ),
      ),
    );
    final tile = find.bySemanticsLabel('Photo from Mar 5, 2026, text match');
    expect(tile, findsOneWidget);
    expect(
      tester.getSemantics(tile),
      isSemantics(isButton: true, hasTapAction: true),
    );
    await tester.tap(find.byType(PhotoTile));
    expect(opened, 1);
    // Lets the thumbnail request, which has no gallery to ask, time out.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    semantics.dispose();
  });

  testWidgets('both themes keep text readable', (tester) async {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
    }

    for (final brightness in Brightness.values) {
      final scheme = recallTheme(brightness).colorScheme;
      expect(contrast(scheme.onSurface, scheme.surface), greaterThan(7));
      expect(contrast(scheme.onSurfaceVariant, scheme.surfaceContainer), greaterThan(4.5));
      expect(contrast(scheme.onPrimary, scheme.primary), greaterThan(4.5));
    }
  });

  test('counts read naturally', () {
    expect(countOf(1, 'photo'), '1 photo');
    expect(countOf(0, 'photo'), '0 photos');
  });
}
