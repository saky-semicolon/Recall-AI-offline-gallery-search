import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';

import '../app_model.dart';
import '../search/search_index.dart';
import 'viewer_screen.dart';

AssetEntity assetFor(String id) =>
    AssetEntity(id: id, typeInt: AssetType.image.index, width: 0, height: 0);

/// A heading above part of a grid.
class GridHeading extends StatelessWidget {
  const GridHeading(this.title, {super.key, this.detail});

  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
            if (detail != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  detail!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A grid of search hits. Tapping one opens the viewer, which swipes through
/// [all].
class PhotoGrid extends StatelessWidget {
  const PhotoGrid({
    super.key,
    required this.model,
    required this.hits,
    required this.all,
    this.offset = 0,
  });

  final AppModel model;

  /// The hits in this grid.
  final List<SearchHit> hits;

  /// Every hit on the screen; [hits] starts at [offset] within it.
  final List<SearchHit> all;
  final int offset;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    sliver: SliverGrid.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 148,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount: hits.length,
      itemBuilder: (context, i) => PhotoTile(
        key: ValueKey(hits[i].assetId),
        hit: hits[i],
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ViewerScreen(model: model, hits: all, initial: offset + i),
          ),
        ),
      ),
    ),
  );
}

class PhotoTile extends StatelessWidget {
  const PhotoTile({super.key, required this.hit, required this.onTap});

  final SearchHit hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final date = MaterialLocalizations.of(context).formatShortDate(hit.takenAt);
    return Semantics(
      button: true,
      label: hit.matchesText ? 'Photo from $date, text match' : 'Photo from $date',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: scheme.surfaceContainer),
            Hero(
              tag: hit.assetId,
              child: Thumbnail(assetId: hit.assetId),
            ),
            if (hit.matchesText)
              const Positioned(left: 6, bottom: 6, child: _TextBadge()),
          ],
        ),
      ),
    );
  }
}

/// Marks photos that were found by the words in them.
class _TextBadge extends StatelessWidget {
  const _TextBadge();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(5),
    ),
    child: const Icon(Icons.text_fields, size: 13, color: Colors.white),
  );
}

class Thumbnail extends StatelessWidget {
  const Thumbnail({super.key, required this.assetId, this.side = 300});

  final String assetId;
  final int side;

  @override
  Widget build(BuildContext context) => Image(
    image: AssetEntityImageProvider(
      assetFor(assetId),
      isOriginal: false,
      thumbnailSize: ThumbnailSize.square(side),
    ),
    fit: BoxFit.cover,
    gaplessPlayback: true,
    errorBuilder: (context, _, _) => Center(
      child: Icon(
        Icons.image_not_supported_outlined,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}
