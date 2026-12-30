import java.io.File
import java.util.Base64
import java.util.Properties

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

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "com.srishanth.trackx"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    flavorDimensions += listOf("stream")

    productFlavors {
        create("dev") {
            dimension = "stream"
            applicationIdSuffix = ".testing"
            manifestPlaceholders["trackxAppLabel"] = "TrackX Testing"
        }
        create("production") {
            dimension = "stream"
            manifestPlaceholders["trackxAppLabel"] = "TrackX"
        }
    }

    sourceSets {
        maybeCreate("devProfile").java.srcDir("src/production/kotlin")
        maybeCreate("devRelease").java.srcDir("src/production/kotlin")
    }

    val requestedTasks = gradle.startParameter.taskRequests.flatMap { it.args }
    val dartDefines = decodeDartDefines(project.findProperty("dart-defines")?.toString())
    val dartEnv = dartDefines["TRACKX_ENV"]?.trim()?.lowercase()
    val dartStream = dartDefines["TRACKX_STREAM"]?.trim()?.lowercase()
    val dartDistribution = dartDefines["TRACKX_DISTRIBUTION"]?.trim()?.lowercase()
    if (dartDistribution != null && dartDistribution.isNotEmpty() && dartDistribution !in setOf("play", "github")) {
        error("Unsupported TRACKX_DISTRIBUTION '$dartDistribution'. Expected 'play' or 'github'.")
    }
    val playDistribution = dartDistribution == "play"
    defaultConfig {
        buildConfigField("boolean", "TRACKX_PLAY_DISTRIBUTION", playDistribution.toString())
    }
    buildTypes {
        getByName("release") {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
    val testingTask = Regex("Dev(Debug|Profile|Release)?$")
    val productionTask = Regex("Production(Debug|Profile|Release)?$")
    val buildingTesting = requestedTasks.any { testingTask.containsMatchIn(it) }
    val buildingProduction = requestedTasks.any { productionTask.containsMatchIn(it) }

    if (buildingTesting) {
        if (dartEnv == "production" || dartStream == "production") {
            error("Testing flavor cannot use production environment or stream.")
        }
    }
    if (buildingProduction) {
        if (requestedTasks.any { it.contains("Debug") || it.contains("Profile") }) {
            error("Production flavor only permits release builds.")
        }
        if (dartStream == "testing" ||
            dartDefines["TRACKX_EMULATOR_USB"] == "true" ||
            (dartEnv != null && dartEnv != "production")
        ) {
            error("Production flavor cannot use testing, mock, emulator, or staging configuration.")
        }
    }

    val signReleaseFlag = providers.environmentVariable("TRACKX_SIGN_RELEASE").orNull
    val keyPropertiesFile = rootProject.file("key.properties")
    if (signReleaseFlag == "true") {
        val releaseSigning = signingConfigs.create("trackxRelease") {
            storeFile = file(signingValue("TRACKX_KEYSTORE_FILE"))
            storePassword = signingValue("TRACKX_KEYSTORE_PASSWORD")
            keyAlias = signingValue("TRACKX_KEY_ALIAS")
            keyPassword = signingValue("TRACKX_KEY_PASSWORD")
        }
        buildTypes.getByName("release").signingConfig = releaseSigning
    } else if (signReleaseFlag != "false" && keyPropertiesFile.exists()) {
        val keyProps = Properties().apply {
            keyPropertiesFile.inputStream().use { load(it) }
        }
        fun prop(name: String): String = keyProps.getProperty(name)?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: error("Missing Android signing setting '$name' in key.properties")

        val rawStorePath = prop("storeFile")
        val resolvedStoreFile = File(rawStorePath).takeIf { it.isAbsolute && it.exists() }
            ?: file(rawStorePath).takeIf { it.exists() }
            ?: rootProject.file(rawStorePath).takeIf { it.exists() }
            ?: error("Android keystore file '$rawStorePath' configured in key.properties was not found.")

        val releaseSigning = signingConfigs.create("trackxRelease") {
            storeFile = resolvedStoreFile
            storePassword = prop("storePassword")
            keyAlias = prop("keyAlias")
            keyPassword = prop("keyPassword")
        }
        buildTypes.getByName("release").signingConfig = releaseSigning
    }
}

androidComponents {
    onVariants(selector().withFlavor("stream" to "production")) { variant ->
        // A dependency-only ABI would advertise support without a Flutter engine.
        variant.packaging.jniLibs.excludes.addAll(
            "**/armeabi-v7a/**",
            "**/x86/**",
            "**/x86_64/**",
            "**/riscv64/**",
        )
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
    constraints {
        implementation("com.google.guava:guava:33.8.0-android") {
            because("Use the Android patch release for Guava deserialization and hash-flooding advisories.")
        }
    }
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("com.google.android.gms:play-services-auth-blockstore:16.4.0")
}
