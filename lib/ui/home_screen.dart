import 'dart:async';
import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../gallery/gallery.dart';
import '../indexing/indexer.dart';
import '../search/search_query.dart';
import 'photo_grid.dart';
import 'settings_screen.dart';
import 'similar_screen.dart';

/// "1 photo", "2 photos".
String countOf(int n, String noun) => n == 1 ? '1 $noun' : '$n ${noun}s';

/// Search, with the newest photos underneath until there is a query.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.model});

  final AppModel model;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _typingPause = Duration(milliseconds: 350);

  final _field = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  Timer? _debounce;

  /// Filters found in the query that the user has removed.
  var _ignored = <QueryFilter>{};

  /// The kind picked from the chips, if any.
  PhotoKind? _kind;

  SearchOutcome? _outcome;
  String? _error;
  var _busy = false;
  var _request = 0;
  late var _seenCount = widget.model.photoCount;

  AppModel get _model => widget.model;
  bool get _hasQuery => _field.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _model.addListener(_onModel);
    _focus.addListener(_onFocus);
    _run();
  }

  @override
  void dispose() {
    _model.removeListener(_onModel);
    _debounce?.cancel();
    _field.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focus.hasFocus) _model.prepareSearch();
    setState(() {});
  }

  /// Brings newly indexed photos into view.
  void _onModel() {
    final count = _model.photoCount;
    if (count != _seenCount || (_outcome == null && !_busy)) {
      _seenCount = count;
      _run(keepPosition: true);
    }
    setState(() {});
  }

  void _onTyped(String _) {
    _ignored = {};
    _debounce?.cancel();
    _debounce = Timer(_typingPause, _run);
    setState(() {});
  }

  void _submit(String query) {
    _debounce?.cancel();
    _model.rememberQuery(query);
    _run();
  }

  void _use(String query) {
    _field.text = query;
    _ignored = {};
    _focus.unfocus();
    _submit(query);
  }

  void _clear() {
    _field.clear();
    _ignored = {};
    _debounce?.cancel();
    _run();
  }

  Future<void> _run({bool keepPosition = false}) async {
    final request = ++_request;
    setState(() => _busy = true);
    try {
      final outcome = await _model.search(_field.text, ignore: _ignored, kind: _kind);
      if (!mounted || request != _request) return;
      setState(() {
        _outcome = outcome;
        _error = null;
        _busy = false;
      });
      if (!keepPosition && _scroll.hasClients) _scroll.jumpTo(0);
    } catch (e) {
      debugPrint('Search failed: $e');
      if (!mounted || request != _request) return;
      setState(() {
        _error = 'Search didn’t work this time.';
        _busy = false;
      });
    }
  }

  Future<void> _searchByImage() async {
    _focus.unfocus();
    final XFile? picked;
    try {
      picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        requestFullMetadata: false,
      );
    } catch (e) {
      debugPrint('Image picker failed: $e');
      return;
    }
    if (picked == null || !mounted) return;
    final file = File(picked.path);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SimilarScreen(
          model: _model,
          reference: Image.file(
            file,
            fit: BoxFit.cover,
            cacheWidth: 160,
            errorBuilder: (_, _, _) => const SizedBox(),
          ),
          search: () => _model.similarToFile(file.path),
        ),
      ),
    );
    // The picker leaves a copy in the cache.
    if (file.existsSync()) await file.delete().catchError((Object _) => file);
  }

  @override
  Widget build(BuildContext context) {
    final suggesting = _focus.hasFocus && !_hasQuery;
    return PopScope(
      canPop: !_hasQuery && !_focus.hasFocus,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _focus.unfocus();
        if (_hasQuery) _clear();
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _SearchField(
                controller: _field,
                focus: _focus,
                onChanged: _onTyped,
                onSubmitted: _submit,
                onClear: _clear,
                onImage: _searchByImage,
                onSettings: () {
                  _focus.unfocus();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => SettingsScreen(model: _model)),
                  );
                },
              ),
              SizedBox(
                height: 2,
                child: _busy && _hasQuery ? const LinearProgressIndicator() : null,
              ),
              Expanded(
                child: suggesting
                    ? _Suggestions(model: _model, onUse: _use)
                    : _buildResults(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResults(BuildContext context) {
    final outcome = _outcome;
    return CustomScrollView(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(child: IndexStatus(model: _model)),
        SliverToBoxAdapter(
          child: _Filters(
            kind: _kind,
            query: _hasQuery ? outcome?.query : null,
            onKind: (kind) {
              _kind = kind;
              _run();
            },
            onRemove: (filter) {
              _ignored = {..._ignored, filter};
              _run();
            },
          ),
        ),
        if (_error != null)
          _Notice(
            title: _error!,
            action: 'Try again',
            onAction: _run,
          )
        else if (outcome != null)
          ..._buildHits(outcome),
        SliverPadding(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
        ),
      ],
    );
  }

  List<Widget> _buildHits(SearchOutcome outcome) {
    final hits = outcome.results.hits;
    if (hits.isEmpty) {
      if (_model.photoCount == 0) {
        return [
          if (!_model.progress.value.running && _model.progress.value.total == 0)
            const _Notice(
              title: 'No photos yet',
              body: 'Photos you take or save will show up here.',
            ),
        ];
      }
      return [
        _Notice(
          title: 'No photos match',
          body: outcome.query.hasFilters || _kind != null
              ? 'Try removing a filter, or describe the photo differently.'
              : 'Try describing what is in the photo, or words that appear in it.',
        ),
      ];
    }
    if (!outcome.results.ranked) {
      return [
        GridHeading(outcome.query.hasFilters ? 'Newest first' : 'Recent'),
        PhotoGrid(model: _model, hits: hits, all: hits),
      ];
    }
    final strong = hits.where((h) => h.isStrong).toList();
    final rest = hits.skip(strong.length).toList();
    return [
      if (strong.isNotEmpty) ...[
        outcome.results.certain
            ? const GridHeading('Best matches')
            : const GridHeading(
                'Possible matches',
                detail: 'Recall is not sure about these.',
              ),
        PhotoGrid(model: _model, hits: strong, all: hits),
      ],
      if (rest.isNotEmpty) ...[
        strong.isEmpty
            ? const GridHeading(
                'No close match',
                detail: 'These are the nearest photos Recall found.',
              )
            : const GridHeading('Less likely'),
        PhotoGrid(model: _model, hits: rest, all: hits, offset: strong.length),
      ],
    ];
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focus,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.onImage,
    required this.onSettings,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final VoidCallback onImage;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focus,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              textInputAction: TextInputAction.search,
              // The keyboard should not learn from private searches.
              enableIMEPersonalizedLearning: false,
              decoration: InputDecoration(
                hintText: 'Describe a photo',
                filled: true,
                fillColor: scheme.surfaceContainer,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(28),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 16),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: controller.text.isEmpty
                    ? IconButton(
                        onPressed: onImage,
                        tooltip: 'Search with an image',
                        icon: const Icon(Icons.image_search),
                      )
                    : IconButton(
                        onPressed: onClear,
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
          ),
          IconButton(
            onPressed: onSettings,
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.kind,
    required this.query,
    required this.onKind,
    required this.onRemove,
  });

  final PhotoKind? kind;
  final SearchQuery? query;
  final ValueChanged<PhotoKind?> onKind;
  final ValueChanged<QueryFilter> onRemove;

  @override
  Widget build(BuildContext context) {
    final q = query;
    final found = [
      if (q?.dates case final dates?)
        (QueryFilter.dates, Icons.calendar_today_outlined, dates.label),
      if (q?.place case final place?) (QueryFilter.place, Icons.place_outlined, place),
      if (q?.kind == PhotoKind.screenshot && kind == null)
        (QueryFilter.kind, Icons.screenshot_outlined, 'Screenshots'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        spacing: 8,
        children: [
          for (final (filter, icon, label) in found)
            InputChip(
              avatar: Icon(icon, size: 18),
              label: Text(label),
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              side: BorderSide.none,
              onDeleted: () => onRemove(filter),
              deleteButtonTooltipMessage: 'Remove this filter',
            ),
          for (final (value, label) in const [
            (PhotoKind.photo, 'Photos'),
            (PhotoKind.screenshot, 'Screenshots'),
            (PhotoKind.document, 'Documents'),
          ])
            FilterChip(
              label: Text(label),
              selected: kind == value,
              onSelected: (on) => onKind(on ? value : null),
            ),
        ],
      ),
    );
  }
}

class _Suggestions extends StatelessWidget {
  const _Suggestions({required this.model, required this.onUse});

  final AppModel model;
  final ValueChanged<String> onUse;

  static const _ideas = [
    'a dog playing outside',
    'food on a table',
    'receipts from last month',
    'screenshots about a delivery',
    'sunset over the water',
    'my passport',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recent = model.recentQueries;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (recent.isNotEmpty) ...[
          heading('Recent searches'),
          for (final query in recent)
            ListTile(
              leading: const Icon(Icons.history),
              title: Text(query, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                onPressed: () => model.forgetQuery(query),
                tooltip: 'Remove',
                icon: const Icon(Icons.close, size: 18),
              ),
              onTap: () => onUse(query),
            ),
        ],
        heading('Try'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final idea in _ideas)
                ActionChip(label: Text(idea), onPressed: () => onUse(idea)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Says what the indexer is doing, if there is anything worth saying.
class IndexStatus extends StatelessWidget {
  const IndexStatus({super.key, required this.model});

  final AppModel model;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: model.progress,
    builder: (context, progress, _) {
      if (model.access == GalleryAccess.none) {
        return _StatusCard(
          title: 'Recall can’t see your photos',
          body: 'Allow access to photos to search them.',
          action: 'Open settings',
          onAction: model.openSystemSettings,
        );
      }
      if (progress.running) {
        return _StatusCard(
          title: 'Getting to know your photos',
          body:
              '${progress.done} of ${progress.total} done. '
              'You can search the finished ones now.',
          value: progress.done / progress.total,
          action: 'Pause',
          onAction: () => model.setPaused(true),
        );
      }
      if (progress.error != null) {
        return _StatusCard(
          title: 'Indexing stopped',
          body: 'Something went wrong. Photos indexed so far can still be searched.',
          action: 'Try again',
          onAction: () => model.setPaused(false),
        );
      }
      if (progress.remaining == 0) return const SizedBox();
      final waiting =
          '${countOf(progress.remaining, 'photo')} '
          '${progress.remaining == 1 ? 'is' : 'are'} waiting.';
      return switch (progress.pause) {
        PauseReason.user => _StatusCard(
          title: 'Indexing is paused',
          body: waiting,
          action: 'Resume',
          onAction: () => model.setPaused(false),
        ),
        PauseReason.lowBattery => _StatusCard(
          title: 'Waiting for more battery',
          body: '$waiting Indexing continues above 15% or while charging.',
        ),
        PauseReason.notCharging => _StatusCard(
          title: 'Waiting for the charger',
          body: waiting,
          action: 'Index now',
          onAction: () => model.setChargingOnly(false),
        ),
        _ => const SizedBox(),
      };
    },
  );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.title,
    required this.body,
    this.value,
    this.action,
    this.onAction,
  });

  final String title;
  final String body;
  final double? value;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      body,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
            ],
          ),
          if (value != null)
            Padding(
              padding: const EdgeInsets.only(top: 10, right: 8),
              child: LinearProgressIndicator(
                value: value,
                borderRadius: BorderRadius.circular(2),
                semanticsLabel: 'Indexing progress',
              ),
            ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.title, this.body, this.action, this.onAction});

  final String title;
  final String? body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 72, 32, 32),
        child: Column(
          children: [
            Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            if (body != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  body!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
          ],
        ),
      ),
    );
  }
}
