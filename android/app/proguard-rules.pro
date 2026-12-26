# LutayStreams release rules.
# Keep platform-channel entry points and reflection-used classes.

# Flutter deferred components reference Play Core split-install classes
# that are only present on Play-Store installs; absent on sideloads.
-dontwarn com.google.android.play.core.**
-keep class com.google.android.play.core.splitcompat.SplitCompatApplication { *; }

# Flutter embedding / engine bridge
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Better Player / ExoPlayer native bridge + Media3
-keep class com.razeshsolanki.flutter.better_player.** { *; }
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# WebView plugin
-keep class io.flutter.plugins.webviewflutter.** { *; }

# Gson (used by some plugins for channel payloads)
-keepattributes Signature
-keepattributes *Annotation*
-dontwarn com.google.gson.**
-keep class com.google.gson.** { *; }

# Keep enums (used by serialization in plugins)
-keepclassmembers enum * { *; }
