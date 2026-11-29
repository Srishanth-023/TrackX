plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

fun signingValue(name: String): String = providers.environmentVariable(name).orNull
    ?: error("Missing Android signing setting $name")

android {
    namespace = "com.srishanth.trackx"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    sourceSets {
        getByName("profile").java.srcDir("src/nonDebug/kotlin")
        getByName("release").java.srcDir("src/nonDebug/kotlin")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        val selectedId = providers.environmentVariable("TRACKX_ANDROID_APPLICATION_ID")
            .orElse("com.srishanth.trackx").get()
        applicationId = selectedId
        manifestPlaceholders["trackxAppLabel"] = when (selectedId) {
            "com.srishanth.trackx.usbtest" -> "TrackX USB Test"
            "com.srishanth.trackx.mock" -> "TrackX Mock"
            else -> "TrackX"
        }
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (providers.environmentVariable("TRACKX_SIGN_RELEASE").orNull == "true") {
        val releaseSigning = signingConfigs.create("trackxRelease") {
            storeFile = file(signingValue("TRACKX_KEYSTORE_FILE"))
            storePassword = signingValue("TRACKX_KEYSTORE_PASSWORD")
            keyAlias = signingValue("TRACKX_KEY_ALIAS")
            keyPassword = signingValue("TRACKX_KEY_PASSWORD")
        }
        buildTypes.getByName("release").signingConfig = releaseSigning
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
