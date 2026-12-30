import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../core/utils/stream_header_parser.dart';
import '../../data/models/highlight.dart';
import '../../data/models/sport_event.dart';
import '../../data/models/stream_source.dart';
import '../../data/repositories/settings_repository.dart';
import '../../domain/providers.dart';
import '../shell/tv_nav_focus.dart';
import '../../shared/widgets/app_logo.dart';
import '../../shared/widgets/feedback_states.dart' show EmptyState;

/// Focus node for the TV Refresh button, so the TV shell can route
/// UP from it back to the top navigation bar.
final FocusNode _tvRefreshNode = FocusNode(debugLabel: 'tv-refresh');

class HighlightsScreen extends ConsumerWidget {
  const HighlightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    if (!settings.highlightsEnabled) {
      return Scaffold(
        appBar: AppBar(title: const Text('Highlights')),
        body: EmptyState(
          icon: Icons.video_collection_outlined,
          title: 'Highlights are off',
          message: 'Turn them on in Settings to see match recaps.',
          action: ElevatedButton(
            onPressed: () => context.go('/settings'),
            child: const Text('Open settings'),
          ),
        ),
      );
    }

    final highlights = ref.watch(highlightsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppLogo(size: 34),
            SizedBox(width: 10),
            Text('LutayStreams'),
          ],
        ),
        actions: [
          Focus(
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.arrowUp) {
                tvNavFocusRequest.value?.call();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: IconButton(
              focusNode: _tvRefreshNode,
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh_outlined),
              onPressed: () => ref.invalidate(highlightsProvider),
            ),
          ),
        ],
      ),
      body: highlights.when(
        loading: () => const _HighlightGridSkeleton(),
        error: (error, _) => EmptyState(
          icon: Icons.error_outline,
          title: 'Could not load highlights',
          message: error.toString(),
          action: ElevatedButton(
            onPressed: () => ref.invalidate(highlightsProvider),
            child: const Text('Try again'),
          ),
        ),
        data: (items) {
          if (items.isEmpty) {
            return const EmptyState(
              icon: Icons.video_collection_outlined,
              title: 'No highlights right now',
              message: 'Check back after the next round of matches.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(highlightsProvider),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 600;
                return GridView.builder(
                  padding: EdgeInsets.all(compact ? 12 : 10),
                  itemCount: items.length,
                  gridDelegate: _gridDelegate(constraints.maxWidth),
                  itemBuilder: (context, index) =>
                      _HighlightTile(item: items[index], largeText: compact),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Phone gets two large, readable cards per row (fewer, bigger highlights);
/// wider screens and TV keep a denser 3–4 column grid.
SliverGridDelegateWithFixedCrossAxisCount _gridDelegate(double maxWidth) {
  if (maxWidth < 600) {
    return const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 1.05,
    );
  }
  if (maxWidth < 1100) {
    return const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      crossAxisSpacing: 10,
      mainAxisSpacing: 10,
      childAspectRatio: 1.35,
    );
  }
  return const SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: 4,
    crossAxisSpacing: 10,
    mainAxisSpacing: 10,
    childAspectRatio: 1.45,
  );
}

class _HighlightGridSkeleton extends StatelessWidget {
  const _HighlightGridSkeleton();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        return GridView.count(
          crossAxisCount: compact ? 2 : (constraints.maxWidth >= 1100 ? 4 : 3),
          crossAxisSpacing: compact ? 12 : 10,
          mainAxisSpacing: compact ? 12 : 10,
          childAspectRatio: compact ? 1.05 : 1.4,
          padding: EdgeInsets.all(compact ? 12 : 10),
          children: List.generate(compact ? 6 : 9, (index) {
            return Card(
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

class _HighlightTile extends ConsumerStatefulWidget {
  const _HighlightTile({required this.item, this.largeText = false});

  final HighlightItem item;
  final bool largeText;

  @override
  ConsumerState<_HighlightTile> createState() => _HighlightTileState();
}

class _HighlightTileState extends ConsumerState<_HighlightTile> {
  final FocusNode _node = FocusNode(debugLabel: 'highlight-tile');
  bool _focused = false;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  void _handleFocus(bool focused) {
    if (_focused != focused) setState(() => _focused = focused);
  }

  /// Opens the player with every provider as a switchable embed source
  /// (preferred first), exactly like match streams on Home — resolution
  /// happens inside the player when a source is opened/switched.
  void _open(BuildContext context) {
    final item = widget.item;
    const headers = <String, String>{
      'User-Agent': StreamHeaderParser.browserUa,
    };
    final streams = <StreamSource>[
      for (final source in item.sources)
        StreamSource(
          id: 'highlight:${item.id}:${source.provider.name}',
          name: '${item.title} · ${source.shortLabel}',
          url: source.sourceUrl,
          kind: StreamKind.embed,
          isEmbed: true,
          providerId: 'highlight',
          channelName: source.provider.name,
          logo: source.thumbnail,
          headers: headers,
          embedUrl: source.sourceUrl,
          embedHeaders: headers,
        ),
    ];
    final event = SportEvent(
      id: 'highlight:${item.id}',
      title: item.title,
      sport: 'Football',
      league: item.league ?? 'Highlights',
      startTime: item.publishedAt ?? DateTime.now(),
      thumbnail: item.thumbnail,
      status: EventStatus.finished,
      streams: streams,
      sourceIds: const ['highlight'],
    );
    context.push(
      '/player',
      extra: PlayerRouteArgs(event: event, streams: streams),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    return Card(
      clipBehavior: Clip.antiAlias,
      // Constant-width side (alpha differs) so focus never shifts layout.
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: _focused
              ? theme.colorScheme.onSurface
              : theme.colorScheme.onSurface.withValues(alpha: 0),
          width: 2.5,
        ),
      ),
      child: Focus(
        onFocusChange: _handleFocus,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: InkWell(
                focusNode: _node,
                onTap: () => _open(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (item.thumbnail != null &&
                              item.thumbnail!.isNotEmpty)
                            LayoutBuilder(
                              builder: (context, constraints) {
                                // Decode at tile size, not the (often
                                // full-resolution) source size.
                                final px =
                                    (constraints.maxWidth *
                                            MediaQuery.devicePixelRatioOf(
                                              context,
                                            ) *
                                            1.15)
                                        .ceil();
                                return CachedNetworkImage(
                                  imageUrl: item.thumbnail!,
                                  memCacheWidth: px,
                                  maxWidthDiskCache: px,
                                  fadeInDuration: Duration.zero,
                                  fadeOutDuration: Duration.zero,
                                  fit: BoxFit.cover,
                                  placeholder: (_, __) => const ColoredBox(
                                    color: Color(0xFF1A1A1A),
                                  ),
                                  errorWidget: (_, __, ___) => const ColoredBox(
                                    color: Color(0xFF1A1A1A),
                                    child: Icon(
                                      Icons.sports_soccer_outlined,
                                      color: Colors.white54,
                                    ),
                                  ),
                                );
                              },
                            )
                          else
                            const ColoredBox(
                              color: Color(0xFF1A1A1A),
                              child: Icon(
                                Icons.sports_soccer_outlined,
                                color: Colors.white54,
                              ),
                            ),
                          Center(
                            child: Icon(
                              Icons.play_circle_outline,
                              color: Colors.white,
                              size: widget.largeText ? 38 : 30,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: widget.largeText
                          ? const EdgeInsets.fromLTRB(10, 7, 10, 8)
                          : const EdgeInsets.fromLTRB(7, 5, 7, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: widget.largeText ? 14 : 12,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              item.preferredSource.shortLabel,
                              if (item.publishedAt != null)
                                '${item.publishedAt!.day}/${item.publishedAt!.month}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: widget.largeText ? 11 : 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
