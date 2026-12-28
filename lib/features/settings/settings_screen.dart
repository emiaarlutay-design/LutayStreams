import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/player_diagnostics.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/sources/source_registry.dart';
import '../../domain/providers.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final controller = ref.read(settingsProvider.notifier);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 60),
        children: [
          _Section(
            title: 'Playback',
            icon: Icons.play_circle_outline,
            children: [
              SwitchListTile(
                title: const Text('Auto-play best source'),
                subtitle: const Text(
                  'Open a match straight in the player at the best source, '
                  'skipping the source list',
                ),
                value: settings.autoPlayBest,
                onChanged: (value) =>
                    controller.patch((s) => s.copyWith(autoPlayBest: value)),
              ),
              SwitchListTile(
                title: const Text('Hide scores'),
                subtitle: const Text('Spoiler-free until you press play'),
                value: settings.hideScores,
                onChanged: (value) =>
                    controller.patch((s) => s.copyWith(hideScores: value)),
              ),
            ],
          ),
          _Section(
            title: 'Appearance',
            icon: Icons.palette_outlined,
            children: [
              SwitchListTile(
                title: const Text('Force TV layout'),
                subtitle: const Text('Use D-pad friendly navigation on phones'),
                value: settings.forceTvLayout,
                onChanged: (value) =>
                    controller.patch((s) => s.copyWith(forceTvLayout: value)),
              ),
            ],
          ),
          _Section(
            title: 'Navigation Bar Manager',
            icon: Icons.navigation_outlined,
            children: [
              SwitchListTile(
                title: const Text('FPL Mini-League'),
                subtitle: const Text(
                  'Adds an FPL tab with standings and team squads.',
                ),
                value: settings.fplEnabled,
                onChanged: (value) =>
                    controller.patch((s) => s.copyWith(fplEnabled: value)),
              ),
              if (settings.fplEnabled) ...[
                const SizedBox(height: 8),
                _FplLeagueField(
                  initialCode: settings.fplLeagueCode,
                  onSaved: (code) =>
                      controller.patch((s) => s.copyWith(fplLeagueCode: code)),
                ),
                const SizedBox(height: 8),
                Text(
                  settings.fplLeagueCode.trim().isEmpty
                      ? 'Enter your FPL League ID (the numeric ID from your '
                            'mini-league URL — NOT the join code), then tap Save. '
                            'The FPL tab appears once a League ID is set.'
                      : 'FPL League ID: ${settings.fplLeagueCode}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              SwitchListTile(
                title: const Text('Highlights'),
                subtitle: const Text(
                  'Adds a Highlights tab with recent match recaps from '
                  'soccerhighlightshd.com and timesoccertv.com.',
                ),
                value: settings.highlightsEnabled,
                onChanged: (value) => controller.patch(
                  (s) => s.copyWith(highlightsEnabled: value),
                ),
              ),
              SwitchListTile(
                title: const Text('Multiview'),
                subtitle: const Text(
                  'Adds a Multiview button to the navigation bar.',
                ),
                value: settings.multiviewEnabled,
                onChanged: (value) => controller.patch(
                  (s) => s.copyWith(multiviewEnabled: value),
                ),
              ),
            ],
          ),
          _Section(
            title: 'Sources',
            icon: Icons.source_outlined,
            children: [
              // TheSportsDB is always on internally (metadata backbone) and
              // intentionally not shown here — it cannot be toggled.
              for (final source in SourceRegistry.all.where(
                (source) => source.id != 'thesportsdb',
              ))
                SwitchListTile(
                  title: Text(source.displayName),
                  subtitle: Text(source.description),
                  value: settings.isEnabled(source.id),
                  onChanged: (_) => controller.toggleSource(source.id),
                ),
              const SizedBox(height: 12),
              const _SourceStatusList(),
            ],
          ),
          _Section(
            title: 'Playback diagnostics',
            icon: Icons.bug_report_outlined,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('View last player error'),
                subtitle: Text(
                  PlayerDiagnostics.failures.isEmpty
                      ? 'No failures recorded yet.'
                      : '${PlayerDiagnostics.failures.length} failure(s) recorded.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('Last player error'),
                    content: SingleChildScrollView(
                      child: Text(PlayerDiagnostics.describeLatest()),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => _copyPlayerLog(context),
                        child: const Text('Copy log'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.copy_all_outlined),
                title: const Text('Copy error log'),
                subtitle: const Text('Copies all recorded failures as JSON.'),
                onTap: () => _copyPlayerLog(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SourceStatusList extends ConsumerWidget {
  const _SourceStatusList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statuses = ref
        .watch(sourceStatusProvider)
        .values
        .where((status) => status.id != 'thesportsdb')
        .toList(growable: false);
    if (statuses.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'LAST LOAD',
          style: theme.textTheme.labelSmall?.copyWith(
            letterSpacing: 1.1,
            fontWeight: FontWeight.w800,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 6),
        for (final status in statuses)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              status.failed
                  ? '${status.name}: failed — ${status.error}'
                  : (status.count == 0
                        ? '${status.name}: 0 fixtures (upstream has no live events)'
                        : '${status.name}: ${status.count} fixtures'),
              maxLines: 8,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 11,
                color: status.failed
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.dividerColor),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20),
                const SizedBox(width: 10),
                Text(
                  title.toUpperCase(),
                  style: theme.textTheme.labelLarge?.copyWith(
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _FplLeagueField extends StatefulWidget {
  const _FplLeagueField({required this.initialCode, required this.onSaved});

  final String initialCode;
  final ValueChanged<String> onSaved;

  @override
  State<_FplLeagueField> createState() => _FplLeagueFieldState();
}

class _FplLeagueFieldState extends State<_FplLeagueField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialCode,
  );
  final FocusNode _fieldNode = FocusNode(debugLabel: 'fpl-league-id');
  final FocusNode _saveNode = FocusNode(debugLabel: 'fpl-league-id-save');

  @override
  void didUpdateWidget(covariant _FplLeagueField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCode != oldWidget.initialCode &&
        widget.initialCode != _controller.text) {
      _controller.text = widget.initialCode;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _fieldNode.dispose();
    _saveNode.dispose();
    super.dispose();
  }

  /// Saves the ID, closes the on-screen/TV keyboard, and hands focus to the
  /// Save button. Without the explicit unfocus + handoff, TV remotes stayed
  /// trapped in the text field and kept reopening the keyboard when scrolling
  /// down Settings; mobile had no way to submit at all apart from the soft
  /// keyboard's Enter key.
  void _submit() {
    widget.onSaved(_controller.text.trim());
    _fieldNode.unfocus();
    _saveNode.requestFocus();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('FPL League ID saved.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            focusNode: _fieldNode,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'FPL League ID',
              hintText: 'e.g. 123456 (not the join code)',
            ),
            onSubmitted: (_) => _submit(),
          ),
        ),
        const SizedBox(width: 10),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: FilledButton.icon(
            focusNode: _saveNode,
            onPressed: _submit,
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text('Save'),
          ),
        ),
      ],
    );
  }
}

void _copyPlayerLog(BuildContext context) {
  Clipboard.setData(ClipboardData(text: PlayerDiagnostics.export()));
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text('Playback error log copied.')));
}
