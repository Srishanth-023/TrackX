# TrackX Release R8 / ProGuard Configuration

# Keep Flutter engine and Android embedding entrypoints.
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class androidx.window.** { *; }
-keep class androidx.lifecycle.** { *; }

# Flutter PlayStoreDeferredComponentManager optionally references Play Core split-install classes.
-dontwarn com.google.android.play.core.**

# Keep TrackX Android entrypoints and broadcast/job components declared in AndroidManifest.xml.
-keep class com.srishanth.trackx.MainActivity { *; }
-keep class com.srishanth.trackx.TrackXUpdateJob { *; }
-keep class com.srishanth.trackx.TrackXNotificationReceiver { *; }
-keep class com.srishanth.trackx.TrackXCustomReminderReceiver { *; }

# Strip debug-only Android logging calls from release bytecode.
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
}
