import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

fun signingValue(name: String): String = providers.environmentVariable(name).orNull
    ?: error("Missing Android signing setting $name")

fun decodeDartDefines(raw: String?): Map<String, String> {
    if (raw.isNullOrBlank()) return emptyMap()
    return raw.split(",").mapNotNull { entry ->
        val decoded = try {
            String(Base64.getDecoder().decode(entry.trim()), Charsets.UTF_8)
        } catch (_: IllegalArgumentException) {
            return@mapNotNull null
        }
        val equals = decoded.indexOf('=')
        if (equals <= 0) return@mapNotNull null
        decoded.substring(0, equals) to decoded.substring(equals + 1)
    }.toMap()
}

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
        val dartDefines = decodeDartDefines(project.findProperty("dart-defines")?.toString())
        val envId = providers.environmentVariable("TRACKX_ANDROID_APPLICATION_ID").orNull
            ?.takeIf { it.isNotBlank() }
        val dartId = dartDefines["TRACKX_ANDROID_APPLICATION_ID"]?.takeIf { it.isNotBlank() }
        val dartEnv = dartDefines["TRACKX_ENV"]?.trim()?.lowercase()
        val usbEmulator = dartDefines["TRACKX_EMULATOR_USB"] == "true"
        val selectedId = envId ?: dartId ?: when {
            dartEnv == "mock" || dartEnv == "preview" -> "com.srishanth.trackx.mock"
            usbEmulator -> "com.srishanth.trackx.usbtest"
            else -> "com.srishanth.trackx"
        }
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
