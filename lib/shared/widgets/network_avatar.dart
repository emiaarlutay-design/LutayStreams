import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

/// A round network image with an initials/icon fallback.
///
/// Defaults to full colour — FPL player photos and club badges are shown as
/// published. Pass `monochrome: true` where the strict black-and-white UI
/// needs it.
class NetworkAvatar extends StatelessWidget {
  const NetworkAvatar({
    required this.url,
    required this.label,
    this.size = 40,
    this.icon = Icons.image_outlined,
    this.monochrome = false,
    this.fit = BoxFit.cover,
    super.key,
  });

  final String? url;
  final String label;
  final double size;
  final IconData icon;
  final bool monochrome;
  final BoxFit fit;

  static const ColorFilter _greyscale = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);

  Widget get _fallback => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: Colors.grey.shade600),
    ),
    child: Icon(icon, size: size * 0.45),
  );

  @override
  Widget build(BuildContext context) {
    final source = url?.trim() ?? '';
    if (source.isEmpty) return _fallback;

    // Decode at display size, not source size: provider badges/flags often
    // arrive at 512px+ for a 26-64px slot, and full-res decodes dominate
    // memory/GC churn on low-end TV boxes. Width-bound only, so the
    // aspect ratio is preserved; 1.15 headroom covers focus scaling.
    final px = (size * MediaQuery.devicePixelRatioOf(context) * 1.15).ceil();

    final Widget image;
    if (source.startsWith('asset:')) {
      image = Image.asset(
        source.substring('asset:'.length),
        width: size,
        height: size,
        cacheWidth: px,
        fit: fit,
        errorBuilder: (_, __, ___) => _fallback,
      );
    } else if (source.startsWith('http')) {
      image = CachedNetworkImage(
        imageUrl: source,
        width: size,
        height: size,
        memCacheWidth: px,
        maxWidthDiskCache: px,
        // No crossfade: dozens of simultaneous fade controllers during
        // scrolls are pure overhead, and the fallback already covers
        // the loading state.
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        fit: fit,
        placeholder: (_, __) => _fallback,
        errorWidget: (_, __, ___) => _fallback,
      );
    } else {
      return _fallback;
    }

    final clipped = ClipOval(child: image);
    if (!monochrome) return clipped;
    return ColorFiltered(colorFilter: _greyscale, child: clipped);
  }
}
