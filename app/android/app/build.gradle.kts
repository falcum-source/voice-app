plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.destinovacall.app"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    // Compress native libraries in the dual-ABI APK to fit GitHub's 100 MiB file limit.
    // Android extracts them at install time. Play bundles have separate packaging settings.
    packaging {
        jniLibs.useLegacyPackaging = true
    }

    compileOptions {
        // Needed by flutter_local_notifications (message and ping notifications).
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.destinovacall.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // The test app (ORG_GRADLE_PROJECT_testApp=true, see .github/workflows/build.yml) is a separate app, so it
        // installs next to the normal one instead of replacing it.
        val testApp = project.findProperty("testApp")?.toString() == "true"
        if (testApp) applicationIdSuffix = ".test"
        manifestPlaceholders["appLabel"] = if (testApp) "Destinova Test" else "Destinova"
        // The site whose invite and friend links (…/invite/CODE, …/add/CODE) open this app instead of the browser
        // (Android App Links, AndroidManifest.xml): the test app the test site's, the normal app the live site's.
        // The site vouches for the app in /.well-known/assetlinks.json (server/app-links.mjs).
        manifestPlaceholders["linkHost"] = project.findProperty("linkHost")?.toString()
            ?: if (testApp) "test.destinovacall.com" else "destinovacall.com"

        // Only the processors Flutter is built for. Flutter adds all three on its own, so with
        // `--target-platform android-arm,android-arm64` (see .github/workflows/build.yml) the plugins' x86_64
        // libraries were still packed without Flutter's: emulators then chose x86_64 and crashed at start.
        // Without them, they run the ARM build through their translation instead.
        val abiOf = mapOf("android-arm" to "armeabi-v7a", "android-arm64" to "arm64-v8a", "android-x64" to "x86_64")
        project.findProperty("target-platform")?.toString()?.let { targets ->
            ndk {
                abiFilters.clear()
                abiFilters.addAll(targets.split(",").mapNotNull { abiOf[it.trim()] })
            }
        }
    }

    // The universal APK goes on the deploy branch (100 MiB per file). Compress its two sets of native libraries
    // for the download. Android extracts only the phone's ABI when it installs the app.
    packaging {
        jniLibs.useLegacyPackaging = true
    }

    // The app's own microphone clean-up (src/main/cpp, app/native/mic_cleanup.h). DeepFilterNet's models for it aren't
    // in the APK: it fetches them from the site when they're first needed (lib/noise_models_io.dart).
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    // Every published APK must be signed with the same permanent key: Android only installs an update over the
    // app when the signatures match. The GitHub build passes it in (secrets ANDROID_KEYSTORE and
    // ANDROID_KEYSTORE_PASSWORD, see .github/workflows/build.yml). Without it (your own computer, pull requests)
    // the build falls back to the debug key, whose APKs can't update a published app.
    val keystorePath = System.getenv("ANDROID_KEYSTORE_PATH").orEmpty()
    val keystorePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD").orEmpty()
    val hasReleaseKey = keystorePath.isNotEmpty() && keystorePassword.isNotEmpty()
    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(keystorePath)
                storePassword = keystorePassword
                keyAlias = "destinova"
                keyPassword = keystorePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
        }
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
    implementation("com.google.protobuf:protobuf-javalite:4.33.5")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.mockito:mockito-core:5.20.0")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // FileProvider, which hands a downloaded update to Android's installer (MainActivity.kt).
    implementation("androidx.core:core:1.13.1")
    // The WebRTC library flutter_webrtc uses (its own `implementation`, so not visible here): MicChainPlugin.java
    // implements its ExternalAudioProcessingFactory interface. Keep the version the same as flutter_webrtc's
    // android/build.gradle (flutter_webrtc 1.7.0: 150.7871.09).
    implementation("io.github.webrtc-sdk:android:150.7871.09")
    // Streaming your screen to Twitch, YouTube or another RTMP server (StreamService.kt), from JitPack.
    implementation("com.github.pedroSG94.RootEncoder:library:2.8.2")
}

// No Firebase dependency or initialization in ordinary builds.
val remotePush = providers.gradleProperty("androidPush").orNull == "true"
android.sourceSets.getByName("main").java.srcDir(if (remotePush) "src/remote/java" else "src/local/java")
if (remotePush) {
    android.sourceSets.getByName("main").res.srcDir("src/remote/res")
    android.buildTypes.configureEach { android.sourceSets.getByName(name).manifest.srcFile("src/remote/AndroidManifest.xml") }
    dependencies.add("implementation", "com.google.firebase:firebase-messaging:25.0.1")
}
