plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

repositories {
    exclusiveContent {
        forRepository {
            maven { url = uri("https://raw.githubusercontent.com/rustls/rustls-platform-verifier/maven-archive/android-release-support/maven/") }
        }
        filter { includeModule("org.rustls", "rustls-platform-verifier") }
    }
}

dependencies {
    // Match rustls-platform-verifier-android in core-rs/Cargo.lock.
    implementation("org.rustls:rustls-platform-verifier:0.2.0")
}

android {
    namespace = "org.zonan.zonan"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "org.zonan.zonan"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Flutter's default bundle filters include x64 even for ARM-only builds.
        // Keep the emulator ABI when requested, but never ship libmpv without Flutter.
        val targets = providers.gradleProperty("target-platform").orNull?.split(",")
        if (targets != null && "android-x64" !in targets) {
            ndk.abiFilters.remove("x86_64")
        }
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes.getByName("release") {
        proguardFiles("verifier.pro")
    }

    // Release outputs are unsigned until the distribution pipeline (stage 4).
    flavorDimensions += "device"
    productFlavors {
        create("mobile") {
            dimension = "device"
        }
        create("tv") {
            dimension = "device"
            applicationIdSuffix = ".tv"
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
