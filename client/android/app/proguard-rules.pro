# WowGallery release R8 / ProGuard keep rules

# Flutter engine & host native entrypoints
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.wowgallery.wowgallery.** { *; }

# AndroidX Media3 / ExoPlayer reflection entrypoints
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# FFmpegKit JNI callbacks
-keep class com.antonkarpenko.ffmpegkit.** { *; }
-keep class com.arthenica.ffmpegkit.** { *; }
-dontwarn com.antonkarpenko.ffmpegkit.**
-dontwarn com.arthenica.ffmpegkit.**

# WebView JS / WebKit interfaces
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# WorkManager workers instantiated by reflection
-keep class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}

# Native JNI / FFI helpers (SQLite, SMB2, QuickJS)
-keep class eu.simonbinder.sqlite3.** { *; }
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
# Optional Play Store deferred component hooks referenced by Flutter engine
-dontwarn com.google.android.play.core.**

# media_kit & libmpv Android JNI helpers
-keep class com.alexmercerind.mediakitandroidhelper.** { *; }
-keep class com.alexmercerind.media_kit_video.** { *; }
-dontwarn com.alexmercerind.mediakitandroidhelper.**
-dontwarn com.alexmercerind.media_kit_video.**
