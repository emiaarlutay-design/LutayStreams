import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

class TeamCrest extends StatelessWidget {
  const TeamCrest({this.url, required this.name, this.size = 40, super.key});

  final String? url;
  final String name;
  final double size;

  static final RegExp _whitespace = RegExp(r'\s+');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final initials = name
        .split(_whitespace)
        .where((word) => word.isNotEmpty)
        .take(2)
        .map((word) => word[0].toUpperCase())
        .join();

    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        shape: BoxShape.circle,
        border: Border.all(color: theme.dividerColor),
      ),
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: TextStyle(
          fontSize: size * 0.30,
          fontWeight: FontWeight.w800,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );

    if (url == null || url!.isEmpty || !url!.startsWith('http')) {
      return fallback;
    }

    // Decode at display size (see NetworkAvatar): crests arrive far
    // larger than their 26-64px slots.
    final px = (size * MediaQuery.devicePixelRatioOf(context) * 1.15).ceil();
    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: url!,
        width: size,
        height: size,
        memCacheWidth: px,
        maxWidthDiskCache: px,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        fit: BoxFit.contain,
        placeholder: (_, __) => fallback,
        errorWidget: (_, __, ___) => fallback,
      ),
    );
  }
}
