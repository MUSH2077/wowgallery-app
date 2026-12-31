plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Device tests must build with an explicit identity separate from production.
val performanceBuild = providers.gradleProperty("wowgalleryBenchmark").orNull == "true"
val qaBuild = providers.gradleProperty("wowgalleryQa").orNull == "true"
val releaseQaBuild = providers.gradleProperty("wowgalleryReleaseQa").orNull == "true"
val releaseQaSuite = providers.gradleProperty("wowgalleryReleaseQaSuite").orNull
require(!(performanceBuild && qaBuild)) { "Select one isolated test identity" }
val entryPoint = providers.gradleProperty("target").orNull.orEmpty().replace('\\', '/')
require(!releaseQaBuild || (qaBuild && !performanceBuild && entryPoint.endsWith("integration_test/release_qa_main.dart") && releaseQaSuite in setOf("bilibili-media", "shared-core", "bilibili-content", "bilibili-content-interactions", "bilibili-original-save", "bilibili-save-entry", "bilibili-live-overlays", "bilibili-startup"))) {
    "Release instrumentation requires its fixed isolated QA target and suite"
}
require(releaseQaBuild || releaseQaSuite == null) { "Release suite requires explicit QA instrumentation" }
require(!releaseQaBuild || gradle.startParameter.taskNames.none { it.contains("Debug") || it.contains("Profile") }) { "Release QA must use Release AOT" }
val testEntryPoint = entryPoint.contains("integration_test/") || entryPoint.contains("benchmark/") || entryPoint.endsWith("_test.dart")
val integrationListener = entryPoint.contains("flutter_test_listener.") && entryPoint.endsWith("listener.dart")
require(!integrationListener || qaBuild || performanceBuild) {
    "Integration tests must use an explicitly isolated application identity"
}
val syntheticWindowTest = performanceBuild || (qaBuild && listOf(
    "integration_test/primary_navigation_device_test.dart",
    "integration_test/qa_isolation_smoke_test.dart",
    "integration_test/observability_device_test.dart",
    "integration_test/seen_works_device_test.dart",
    "integration_test/observability_increments_device_test.dart",
).any { entryPoint.endsWith(it) })
require(!testEntryPoint || performanceBuild || qaBuild) {
    "Device tests must use an isolated identity: wowgalleryQa=true or wowgalleryBenchmark=true"
}
val vulkanMemoryLayer = providers.gradleProperty("wowgalleryVulkanMemoryLayer").orNull?.takeIf { it.isNotBlank() }
require(vulkanMemoryLayer == null || performanceBuild) {
    "Vulkan tracing libraries are only allowed in the isolated performance build"
}
if (performanceBuild) {
    val entry = providers.gradleProperty("target").orNull.orEmpty().replace('\\', '/')
    require(entry.endsWith("integration_test/performance_baseline_test.dart")) {
        "The performance application identity requires its dedicated entry point"
    }
}

extensions.configure<com.android.build.api.dsl.ApplicationExtension> {
    namespace = "io.wowgallery.wowgallery"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = when {
            performanceBuild -> "io.wowgallery.wowgallery.benchmark"
            qaBuild -> "io.wowgallery.wowgallery.qa"
            else -> "io.wowgallery.wowgallery"
        }
        manifestPlaceholders["wowgalleryLabel"] = when {
            performanceBuild -> "WowGallery Benchmark"
            qaBuild -> "WowGallery QA"
            else -> "WowGallery"
        }
        manifestPlaceholders["wowgallerySyntheticQaWindow"] = syntheticWindowTest.toString()
        if (releaseQaBuild) manifestPlaceholders["wowgalleryReleaseQaSuite"] = releaseQaSuite!!
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    androidResources {
        localeFilters += listOf("zh", "en")
    }

    packaging {
        jniLibs {
            // Compress shared objects inside sideload/release APKs (~55% size reduction).
            useLegacyPackaging = true
        }
    }

    externalNativeBuild {
        cmake {
            path = file("../../native/plugin_js/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildTypes {
        release {
            // Public candidates stay unsigned until the offline signing step.
            // Only isolated test identities may use a developer certificate.
            signingConfig = if (qaBuild || performanceBuild) signingConfigs.getByName("debug") else null
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            if (releaseQaBuild) proguardFiles("src/releaseQa/release-qa.pro")
        }
    }
    if (releaseQaBuild) {
        sourceSets.getByName("release").java.directories.add("src/releaseQa/java")
        sourceSets.getByName("release").manifest.srcFile("src/releaseQa/AndroidManifest.xml")
    }
    if (vulkanMemoryLayer != null) {
        sourceSets.getByName("profile").jniLibs.directories.add(vulkanMemoryLayer)
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    if (releaseQaBuild) {
        add("releaseImplementation", project(":integration_test"))
        add("releaseImplementation", "junit:junit:4.13.2")
    }
    implementation("androidx.media3:media3-exoplayer:1.9.2")
    implementation("androidx.media3:media3-effect:1.9.2")
    // Same min artifact already packaged by the pinned Flutter plugin. Needed
    // only for the host's actual-session settlement binding at compile time.
    implementation("com.antonkarpenko:ffmpeg-kit-min:2.2.3")
    implementation("com.twitter.twittertext:twitter-text:3.1.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    implementation("androidx.webkit:webkit:1.16.0")
    implementation("androidx.work:work-runtime:2.12.0")
    // Steam Workshop client & depot download pipeline (scoped to AppID 431960).
    implementation("in.dragonbra:javasteam:1.8.0")
    implementation("io.ktor:ktor-client-core:3.3.3")
    implementation("io.ktor:ktor-client-cio:3.3.3")
    implementation("io.ktor:ktor-client-websockets:3.3.3")
    implementation("com.squareup.okhttp3:okhttp:5.3.2")
    implementation("com.squareup.okhttp3:okhttp-coroutines:5.3.2")
    implementation("com.google.protobuf:protobuf-java:4.31.1")
    implementation("com.madgag.spongycastle:prov:1.58.0.0")
    implementation("org.tukaani:xz:1.10")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("com.github.luben:zstd-jni:1.5.7-6@aar")
}
