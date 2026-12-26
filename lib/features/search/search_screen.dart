import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/iptv_channel.dart';
import '../../data/repositories/settings_repository.dart';
import '../../domain/providers.dart';
import '../event_detail/event_detail_screen.dart';
import '../../shared/widgets/feedback_states.dart';

final searchQueryProvider = StateProvider<String>((ref) => '');

class SearchScreen extends ConsumerWidget {
  const SearchScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(searchQueryProvider).trim().toLowerCase();
    final asyncEvents = ref.watch(eventsProvider);
    final asyncChannels = ref.watch(iptvChannelsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Search')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              autofocus: true,
              onChanged: (value) =>
                  ref.read(searchQueryProvider.notifier).state = value,
              decoration: const InputDecoration(
                hintText: 'Teams, leagues, channels…',
                prefixIcon: Icon(Icons.search),
                suffixIcon: Icon(Icons.tune_outlined),
              ),
            ),
          ),
          Expanded(
            child: query.isEmpty
                ? const EmptyState(
                    icon: Icons.search_outlined,
                    title: 'Find a game or channel',
                    message: 'Start typing to search every enabled source.',
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 80),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _Heading('Events'),
                        asyncEvents.when(
                          loading: () => const LoadingState(rows: 3),
                          error: (_, __) => const _NoResults(),
                          data: (events) {
                            final results = events
                                .where(
                                  (event) => _matches(query, [
                                    event.title,
                                    event.league ?? '',
                                    event.homeTeam ?? '',
                                    event.awayTeam ?? '',
                                  ]),
                                )
                                .take(20)
                                .toList();
                            if (results.isEmpty) return const _NoResults();
                            return Column(
                              children: [
                                for (final event in results)
                                  ListTile(
                                    title: Text(event.title),
                                    subtitle: Text(event.league ?? event.sport),
                                    onTap: () async {
                                      if (!ref
                                          .read(settingsProvider)
                                          .autoPlayBest) {
                                        context.push('/event/${event.id}');
                                        return;
                                      }
                                      // Dialog is on the root navigator;
                                      // this screen sits in the shell
                                      // navigator, so pop from root explicitly.
                                      final navigator = Navigator.of(
                                        context,
                                        rootNavigator: true,
                                      );
                                      unawaited(
                                        showDialog<void>(
                                          context: context,
                                          barrierDismissible: false,
                                          builder: (_) => const Center(
                                            child: CircularProgressIndicator(),
                                          ),
                                        ),
                                      );
                                      final args = await bestSourceArgs(
                                        ref,
                                        event.id,
                                      );
                                      if (!context.mounted) return;
                                      navigator.pop();
                                      if (args == null) {
                                        context.push('/event/${event.id}');
                                        return;
                                      }
                                      context.push('/player', extra: args);
                                    },
                                  ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 20),
                        const _Heading('Channels'),
                        asyncChannels.when(
                          loading: () => const LoadingState(rows: 3),
                          error: (_, __) => const _NoResults(),
                          data: (channels) {
                            final results = channels
                                .where(
                                  (channel) => _matches(query, [
                                    channel.name,
                                    channel.group,
                                  ]),
                                )
                                .take(20)
                                .toList();
                            if (results.isEmpty) return const _NoResults();
                            return Column(
                              children: [
                                for (final channel in results)
                                  _ChannelTile(channel: channel),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  static bool _matches(String query, List<String> fields) =>
      fields.any((field) => field.toLowerCase().contains(query));
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text.toUpperCase(),
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(letterSpacing: 1.2, fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _NoResults extends StatelessWidget {
  const _NoResults();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 12),
    child: Text('No matches.'),
  );
}

class _ChannelTile extends StatelessWidget {
  const _ChannelTile({required this.channel});

  final IptvChannel channel;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(channel.name),
      subtitle: Text(channel.group),
      trailing: const Icon(Icons.play_circle_outline),
      onTap: channel.isWebOnly ? null : () {},
    );
  }
}
