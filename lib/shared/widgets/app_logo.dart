import 'package:material_ui/material_ui.dart';

/// The LutayStreams brand crest, used as the in-app logo (TV rail header,
/// Home app bar). The launcher icon is generated from the same source
/// asset via flutter_launcher_icons (see pubspec.yaml).
class AppLogo extends StatelessWidget {
  const AppLogo({this.size = 40, super.key});

  final double size;

  static const String assetPath = 'assets/images/app_icon.png';

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: Image.asset(
        assetPath,
        width: size,
        height: size,
        // The 1024px source is decoded at display size (1.15 headroom
        // covers the loading-screen pulse scale).
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context) * 1.15)
            .ceil(),
        fit: BoxFit.cover,
        semanticLabel: 'LutayStreams logo',
        errorBuilder: (context, error, stackTrace) => Container(
          width: size,
          height: size,
          color: Colors.black,
          alignment: Alignment.center,
          child: Icon(
            Icons.sports_soccer_rounded,
            size: size * 0.6,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
