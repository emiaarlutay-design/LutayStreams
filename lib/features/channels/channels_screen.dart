import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../data/models/iptv_channel.dart';
import '../../data/models/sport_event.dart';
import '../../domain/providers.dart';
import '../../shared/widgets/feedback_states.dart';
import '../../shared/widgets/team_crest.dart';

final channelSearchProvider = StateProvider<String>((ref) => '');

class ChannelsScreen extends ConsumerWidget {
  const ChannelsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncChannels = ref.watch(iptvChannelsProvider);
    final query = ref.watch(channelSearchProvider).toLowerCase();

    return Scaffold(
      appBar: AppBar(title: const Text('Sports channels')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              onChanged: (value) =>
                  ref.read(channelSearchProvider.notifier).state = value,
              decoration: const InputDecoration(
                hintText: 'Search channels and groups',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: asyncChannels.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(20),
                child: LoadingState(rows: 6),
              ),
              error: (error, _) => EmptyState(
                icon: Icons.tv_off_outlined,
                title: 'Could not load playlists',
                message: error.toString(),
                action: ElevatedButton(
                  onPressed: () => ref.invalidate(iptvChannelsProvider),
                  child: const Text('Try again'),
                ),
              ),
              data: (channels) {
                final filtered = channels
                    .where(
                      (channel) =>
                          channel.name.toLowerCase().contains(query) ||
                          channel.group.toLowerCase().contains(query),
                    )
                    .toList();
                if (filtered.isEmpty) {
                  return const EmptyState(
                    icon: Icons.search_off_outlined,
                    title: 'No channels found',
                    message: 'Enable more playlists in Settings → Sources.',
                  );
                }

                final groups = <String, List<IptvChannel>>{};
                for (final channel in filtered) {
                  groups.putIfAbsent(channel.group, () => []).add(channel);
                }

                return ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                  children: [
                    for (final entry in groups.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                        child: Text(
                          entry.key.toUpperCase(),
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                letterSpacing: 1.1,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                      ),
                      for (final channel in entry.value)
                        ListTile(
                          leading: TeamCrest(
                            url: channel.logo,
                            name: channel.name,
                            size: 38,
                          ),
                          title: Text(
                            channel.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            channel.isWebOnly
                                ? 'Web stream'
                                : channel.playlistId,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          trailing: const Icon(Icons.play_circle_outline),
                          onTap: channel.isWebOnly
                              ? null
                              : () => _play(context, channel),
                        ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _play(BuildContext context, IptvChannel channel) {
    final event = SportEvent(
      id: 'channel:${channel.id}',
      title: channel.name,
      sport: 'Live channel',
      league: channel.group,
      startTime: DateTime.now(),
      status: EventStatus.live,
      streams: [channel.toStreamSource(priority: 20)],
    );
    context.push(
      '/player',
      extra: PlayerRouteArgs(event: event, streams: event.streams),
    );
  }
}
