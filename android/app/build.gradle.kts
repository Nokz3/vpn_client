import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// Read "version: <name>+<code>" straight from pubspec.yaml. The flutter
// extension exposes versionCode/versionName differently across Flutter
// releases, which breaks the build whenever CI moves to another SDK.
val pubspecVersion: String = rootProject.file("../pubspec.yaml").readLines()
    .first { it.startsWith("version:") }
    .substringAfter("version:")
    .trim()
val flutterVersionName: String = pubspecVersion.substringBefore("+")
val flutterVersionCode: Int = pubspecVersion.substringAfter("+", "1").toIntOrNull() ?: 1

android {
    ndkVersion = "27.0.12077973"
    namespace = "io.nokz.vpn_client"
    compileSdk = flutter.compileSdkVersion.toInt()
    ndkVersion = "27.0.12077973"

    defaultConfig {
        applicationId = "io.nokz.vpn_client"
        minSdk = flutter.minSdkVersion.toInt()
        targetSdk = flutter.targetSdkVersion.toInt()
        versionCode = flutterVersionCode
        versionName = flutterVersionName
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }

    signingConfigs {
        create("release") {
            if (keystoreProperties.containsKey("storeFile")) {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String?
                keyAlias = keystoreProperties["keyAlias"] as String?
                keyPassword = keystoreProperties["keyPassword"] as String?
            }
        }
    }

    buildTypes {
        getByName("debug") {
            // debug remains unsigned (auto) by Flutter
        }
        getByName("release") {
            isMinifyEnabled = true
            isShrinkResources = true
            // If key.properties exists, use it; otherwise fallback to debug to keep builds working
            signingConfig = if (keystorePropertiesFile.exists())
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}
