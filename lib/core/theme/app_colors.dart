import 'package:material_ui/material_ui.dart';

/// Strict black / white palette. No vibrant accents anywhere in the app.
abstract final class AppColors {
  // Obsidian (dark) — the default.
  static const Color obsidianBackground = Color(0xFF000000);
  static const Color obsidianSurface = Color(0xFF0E0E0E);
  static const Color obsidianElevated = Color(0xFF171717);
  static const Color obsidianBorder = Color(0xFF2E2E2E);
  static const Color obsidianText = Color(0xFFFFFFFF);
  static const Color obsidianMuted = Color(0xFF9A9A9A);

  // Pearl (light).
  static const Color pearlBackground = Color(0xFFFFFFFF);
  static const Color pearlSurface = Color(0xFFF4F4F4);
  static const Color pearlElevated = Color(0xFFFFFFFF);
  static const Color pearlBorder = Color(0xFFDEDEDE);
  static const Color pearlText = Color(0xFF000000);
  static const Color pearlMuted = Color(0xFF6E6E6E);

  /// Semantic colours are monochrome too.
  static const Color live = Color(0xFFFFFFFF);
  static const Color upcoming = Color(0xFF8A8A8A);
  static const Color success = Color(0xFFD8D8D8);
  static const Color warning = Color(0xFFB4B4B4);
  static const Color danger = Color(0xFF7A7A7A);
}
