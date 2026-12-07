plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.falcum.destinova"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Needed by flutter_local_notifications (message and ping notifications).
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.falcum.destinova"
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

    // The microphone clean-up (RNNoise and a noise gate; see native/voice_clean and src/main/cpp).
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // The voice engine under flutter_webrtc, only to build against (VoiceClean.kt plugs into its audio processing; the
    // plugin brings the library itself). Keep the version the same as flutter_webrtc's (its android/build.gradle).
    compileOnly("io.github.webrtc-sdk:android:150.7871.09")
}
