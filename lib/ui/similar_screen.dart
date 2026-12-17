import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../search/search_index.dart';
import 'photo_grid.dart';

/// Photos that look like a reference image.
class SimilarScreen extends StatefulWidget {
  const SimilarScreen({
    super.key,
    required this.model,
    required this.reference,
    required this.search,
  });

  final AppModel model;

  /// A small view of the reference image.
  final Widget reference;
  final Future<SearchResults> Function() search;

  @override
  State<SimilarScreen> createState() => _SimilarScreenState();
}

class _SimilarScreenState extends State<SimilarScreen> {
  late final _results = widget.search();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Similar photos'),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox.square(dimension: 40, child: widget.reference),
          ),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _results,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const _Message('This image couldn’t be read. Try a different one.');
        }
        final results = snapshot.data;
        if (results == null) return const LinearProgressIndicator(minHeight: 2);
        if (results.hits.isEmpty) {
          return const _Message('Nothing else in your gallery looks like this.');
        }
        final strong = results.hits.where((h) => h.isStrong).toList();
        final rest = results.hits.skip(strong.length).toList();
        return CustomScrollView(
          slivers: [
            if (strong.isNotEmpty) ...[
              const GridHeading('Very similar'),
              PhotoGrid(model: widget.model, hits: strong, all: results.hits),
            ],
            if (rest.isNotEmpty) ...[
              const GridHeading('Somewhat similar'),
              PhotoGrid(
                model: widget.model,
                hits: rest,
                all: results.hits,
                offset: strong.length,
              ),
            ],
            SliverPadding(
              padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
            ),
          ],
        );
      },
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}
