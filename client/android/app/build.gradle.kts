import groovy.json.JsonSlurper
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must follow the Android and Kotlin plugins
    id("dev.flutter.flutter-gradle-plugin")
}

// Upload key for Play
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val hasUploadKey = keyProperties.isNotEmpty()
// Set by flash.sh: sideloaded builds become Miuchio Dev and may use the debug key
val devBuild = System.getenv("MIUCHIO_DEV_BUILD") == "true"

// Downloaded from the Firebase console. Without it the app
// still builds, with push notifications unavailable
fun firebaseValues(name: String, appId: String): Map<String, String> {
    val file = rootProject.file("firebase/$name")
    if (!file.exists()) return emptyMap()
    val json = JsonSlurper().parse(file) as Map<*, *>
    val project = json["project_info"] as Map<*, *>
    val client = (json["client"] as List<*>).map { it as Map<*, *> }.firstOrNull {
        val info = (it["client_info"] as Map<*, *>)["android_client_info"] as Map<*, *>
        info["package_name"] == appId
    } ?: throw GradleException("android/firebase/$name is not for $appId")
    val key = (client["api_key"] as List<*>).first() as Map<*, *>
    return mapOf(
        "google_app_id" to (client["client_info"] as Map<*, *>)["mobilesdk_app_id"],
        "google_api_key" to key["current_key"],
        "gcm_defaultSenderId" to project["project_number"],
        "project_id" to project["project_id"],
    ).mapValues { it.value as String }
}

gradle.taskGraph.whenReady {
    val storeBuild = allTasks.any {
        it.name == "bundleRelease" || it.name == "assembleRelease"
    }
    if (storeBuild && !hasUploadKey && !devBuild) {
        throw GradleException(
            "android/key.properties is missing, release builds need the upload key " +
                "(MIUCHIO_DEV_BUILD=true allows debug signing for sideloading)"
        )
    }
}

android {
    namespace = "com.freytastic.miuchio"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.freytastic.miuchio"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "Miuchio"
        manifestPlaceholders["appIcon"] = "@mipmap/ic_launcher"
    }

    signingConfigs {
        if (hasUploadKey) {
            create("release") {
                storeFile = rootProject.file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        // Debug, profile and flash.sh builds install as Miuchio Dev beside the store app
        // flutter run uninstalls an app whose signature differs, so a debug build
        // under the store ID would delete the store app's keys
        configureEach {
            val dev = name != "release" || devBuild
            firebaseValues(
                if (dev) "dev.json" else "live.json",
                "com.freytastic.miuchio" + if (dev) ".dev" else ""
            ).forEach { (key, value) -> resValue("string", key, value) }
            if (dev) {
                applicationIdSuffix = ".dev"
                manifestPlaceholders["appLabel"] = "Miuchio Dev"
                manifestPlaceholders["appIcon"] = "@mipmap/ic_launcher_dev"
            }
        }
        release {
            // Debug signing is only reachable through the dev build opt in above
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Reads HEIF orientation unavailable from framework ExifInterface
    implementation("androidx.exifinterface:exifinterface:1.3.7")
    // Messaging only, never Analytics
    implementation("com.google.firebase:firebase-messaging:26.0.3")
    implementation("com.google.android.gms:play-services-base:18.9.0")
}
