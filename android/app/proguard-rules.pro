# flutter_local_notifications — keep all model classes used by Gson deserialization
# in ScheduledNotificationReceiver (R8 full mode strips these via reflection)
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.dexterous.flutterlocalnotifications.models.** { *; }
-keep class com.dexterous.flutterlocalnotifications.models.styles.** { *; }

# Preserve enum methods needed for deserialization
-keepclassmembers enum com.dexterous.flutterlocalnotifications.models.** {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# Gson
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken
-keep class com.google.gson.** { *; }
-keep interface com.google.gson.** { *; }

# JNI constructs these DTOs and accesses their fields by name.
-keep class ai.moonshine.voice.JNI { *; }
-keep class ai.moonshine.voice.Transcript { *; }
-keep class ai.moonshine.voice.TranscriptLine { *; }
-keep class ai.moonshine.voice.TranscriberOption { *; }
-keep class ai.moonshine.voice.WordTiming { *; }
-keep class ai.moonshine.voice.SpeakerSpan { *; }

# Android XR: the system provides these on XR devices (XrBridge.kt).
-dontwarn com.android.extensions.xr.**
# The interfaces Jetpack XR implements come from libs/xr-extensions-stubs.jar.

# XrBridge's TextInputTarget moves Flutter's text input between XR windows
# by these private fields.
-keepclassmembers class io.flutter.embedding.android.FlutterView {
    private io.flutter.plugin.editing.TextInputPlugin textInputPlugin;
    private io.flutter.embedding.android.KeyboardManager keyboardManager;
}
-keepclassmembers class io.flutter.plugin.editing.TextInputPlugin {
    private final android.view.View mView;
}
