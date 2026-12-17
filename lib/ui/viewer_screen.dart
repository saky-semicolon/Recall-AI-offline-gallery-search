import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app_model.dart';
import '../data/photo_record.dart';
import '../search/search_index.dart';
import '../search/search_query.dart';
import 'photo_grid.dart';
import 'similar_screen.dart';

/// Shows one photo at a time, full screen.
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({
    super.key,
    required this.model,
    required this.hits,
    required this.initial,
  });

  final AppModel model;
  final List<SearchHit> hits;
  final int initial;

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  late final _pages = PageController(initialPage: widget.initial);
  late var _current = widget.initial;
  var _chrome = true;
  var _zoomed = false;

  SearchHit get _hit => widget.hits[_current];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    final messenger = ScaffoldMessenger.of(context);
    final box = context.findRenderObject() as RenderBox?;
    try {
      final file = await assetFor(_hit.assetId).originFile;
      if (file == null) throw StateError('no file');
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          sharePositionOrigin: box == null ? null : Offset.zero & box.size,
        ),
      );
      // Sharing works from a copy of its own.
      await PhotoManager.clearFileCache();
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('This photo couldn’t be shared. It may have been deleted.')),
      );
    }
  }

  void _details() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _DetailsSheet(details: widget.model.details(_hit.assetId)),
  );

  void _similar() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SimilarScreen(
        model: widget.model,
        reference: Thumbnail(assetId: _hit.assetId),
        search: () => widget.model.similarTo(_hit.assetId),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
    value: SystemUiOverlayStyle.light,
    child: Theme(
      data: ThemeData.dark(),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            PageView.builder(
              controller: _pages,
              physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
              itemCount: widget.hits.length,
              onPageChanged: (i) => setState(() {
                _current = i;
                _zoomed = false;
              }),
              itemBuilder: (_, i) => _ZoomablePhoto(
                assetId: widget.hits[i].assetId,
                onTap: () => setState(() => _chrome = !_chrome),
                onZoom: (zoomed) {
                  if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                },
              ),
            ),
            _Chrome(
              visible: _chrome,
              alignment: Alignment.topCenter,
              child: Row(
                children: [
                  const BackButton(color: Colors.white),
                  Expanded(
                    child: Text(
                      MaterialLocalizations.of(context).formatShortDate(_hit.takenAt),
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                ],
              ),
            ),
            _Chrome(
              visible: _chrome,
              alignment: Alignment.bottomCenter,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _Action(Icons.image_search, 'Find similar', _similar),
                  _Action(Icons.share_outlined, 'Share', _share),
                  _Action(Icons.info_outline, 'Details', _details),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A bar over the photo that fades in and out.
class _Chrome extends StatelessWidget {
  const _Chrome({required this.visible, required this.alignment, required this.child});

  final bool visible;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final top = alignment == Alignment.topCenter;
    return Align(
      alignment: alignment,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                end: top ? Alignment.bottomCenter : Alignment.topCenter,
                colors: [Colors.black.withValues(alpha: 0.75), Colors.transparent],
              ),
            ),
            child: SafeArea(
              top: top,
              bottom: !top,
              child: Padding(
                padding: EdgeInsets.fromLTRB(4, top ? 4 : 24, 4, top ? 24 : 8),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action(this.icon, this.label, this.onPressed);

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(foregroundColor: Colors.white),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icon), const SizedBox(height: 4), Text(label)],
    ),
  );
}

class _ZoomablePhoto extends StatefulWidget {
  const _ZoomablePhoto({required this.assetId, required this.onTap, required this.onZoom});

  final String assetId;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoom;

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto> {
  final _transform = TransformationController();
  Offset _tapAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _transform.addListener(() {
      widget.onZoom(_transform.value.getMaxScaleOnAxis() > 1.01);
    });
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    const scale = 2.5;
    _transform.value = _transform.value.getMaxScaleOnAxis() > 1.01
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(
              -_tapAt.dx * (scale - 1),
              -_tapAt.dy * (scale - 1),
              0,
              1,
            )
            ..scaleByDouble(scale, scale, scale, 1));
  }

  @override
  Widget build(BuildContext context) {
    final view = View.of(context);
    // Sharp enough to zoom into without decoding a 50-megapixel original.
    final longest = (view.physicalSize.longestSide * 1.5).round().clamp(1600, 4096);
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTapDown: (details) => _tapAt = details.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        maxScale: 6,
        child: SizedBox.expand(
          child: Hero(
            tag: widget.assetId,
            child: Image(
              image: AssetEntityImageProvider(
                assetFor(widget.assetId),
                isOriginal: false,
                thumbnailSize: ThumbnailSize.square(longest),
              ),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              semanticLabel: 'Photo',
              frameBuilder: (_, child, frame, _) => frame == null
                  ? Image(
                      // The grid's thumbnail, until the large version is ready.
                      image: AssetEntityImageProvider(
                        assetFor(widget.assetId),
                        isOriginal: false,
                        thumbnailSize: const ThumbnailSize.square(300),
                      ),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    )
                  : child,
              errorBuilder: (_, _, _) => const Center(
                child: Text(
                  'This photo is no longer available',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailsSheet extends StatelessWidget {
  const _DetailsSheet({required this.details});

  final PhotoDetails? details;

  @override
  Widget build(BuildContext context) {
    final d = details;
    if (d == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('This photo is no longer in the index.'),
      );
    }
    final theme = Theme.of(context);
    final local = MaterialLocalizations.of(context);
    final time = local.formatTimeOfDay(
      TimeOfDay.fromDateTime(d.takenAt),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: d.text.isEmpty ? 0.35 : 0.55,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        children: [
          _Row(Icons.calendar_today_outlined, '${local.formatFullDate(d.takenAt)}, $time'),
          if (d.place.isNotEmpty) _Row(Icons.place_outlined, d.place),
          _Row(
            switch (d.kind) {
              PhotoKind.photo => Icons.photo_outlined,
              PhotoKind.screenshot => Icons.screenshot_outlined,
              PhotoKind.document => Icons.description_outlined,
            },
            [
              if (d.name.isNotEmpty) d.name,
              if (d.album.isNotEmpty) d.album,
              '${d.width} × ${d.height}',
            ].join('\n'),
          ),
          if (d.text.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text('Text in this photo', style: theme.textTheme.titleMedium),
                ),
                TextButton.icon(
                  onPressed: () => Clipboard.setData(ClipboardData(text: d.text)),
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copy'),
                ),
              ],
            ),
            SelectableText(d.text),
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 16),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
