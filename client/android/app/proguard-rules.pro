# WowGallery release R8 / ProGuard keep rules

# Flutter engine, official plugins & host native entrypoints
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.wowgallery.wowgallery.** { *; }

# Secure credential storage (flutter_secure_storage; Tink ships its own protobuf consumer rules)
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.google.crypto.tink.aead.** { *; }
-keep class com.google.crypto.tink.daead.** { *; }
-dontwarn com.google.crypto.tink.**

# OAuth deep links & WebView / WebKit bridges (bilibili, pixiv, etc.)
-keep class com.llfbandit.app_links.** { *; }
-keep class androidx.webkit.** { *; }
-dontwarn androidx.webkit.**
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Community & native Flutter plugins without consumer ProGuard rules
-keep class dev.fluttercommunity.plus.** { *; }
-keep class com.fluttercandies.photo_manager.** { *; }
-keep class ch.waio.pro_image_editor.** { *; }
-keep class com.tekartik.sqflite.** { *; }
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }

# AndroidX Media3 / ExoPlayer reflection entrypoints
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# FFmpegKit JNI callbacks
-keep class com.antonkarpenko.ffmpegkit.** { *; }
-keep class com.arthenica.ffmpegkit.** { *; }
-dontwarn com.antonkarpenko.ffmpegkit.**
-dontwarn com.arthenica.ffmpegkit.**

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

# Steam Workshop client (narrow R8 rules; keep only reachable reflection & JNI entrypoints)
-keepclasseswithmembernames class com.github.luben.zstd.** {
    native <methods>;
}
-keep class com.github.luben.zstd.util.Native { *; }
-keepclassmembers class * extends com.google.protobuf.GeneratedMessageV3 {
    *** newBuilder();
    *** getDefaultInstance();
    *** parseFrom(...);
    *** internalGetFieldAccessorTable();
}
-keepclassmembers class * extends com.google.protobuf.GeneratedMessage {
    *** newBuilder();
    *** getDefaultInstance();
    *** parseFrom(...);
    *** internalGetFieldAccessorTable();
}
-keepclassmembers class * extends com.google.protobuf.GeneratedMessageV3$Builder {
    *** internalGetFieldAccessorTable();
}
-keepclassmembers class * extends com.google.protobuf.GeneratedMessage$Builder {
    *** internalGetFieldAccessorTable();
}
-keepclassmembers class * extends in.dragonbra.javasteam.base.ISteamSerializable {
    public <init>();
}
-keepclassmembers class * extends in.dragonbra.javasteam.base.ISteamSerializableHeader {
    public <init>();
}
-keepclassmembers class * extends in.dragonbra.javasteam.base.ISteamSerializableMessage {
    public <init>();
}
-keepclassmembers class * extends in.dragonbra.javasteam.steam.handlers.ClientMsgHandler {
    public <init>();
}
-keep class org.spongycastle.jce.provider.BouncyCastleProvider { *; }
-keepclassmembers class org.spongycastle.jcajce.provider.asymmetric.RSA$Mappings { *; }
-dontwarn in.dragonbra.javasteam.**
-dontwarn io.ktor.**
-dontwarn okhttp3.**
-dontwarn org.spongycastle.**
-dontwarn org.tukaani.**
-dontwarn com.github.luben.zstd.**
