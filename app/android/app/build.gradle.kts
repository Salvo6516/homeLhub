plugins {
    id("com.android.application")
    id("com.chaquo.python")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "it.homelhub.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "it.homelhub.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 29 // Android 10: public Downloads without permissions (MediaStore)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Python 3.14 does not exist for 32-bit phones (see also disable-abi-filtering in gradle.properties).
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    // Fixed key: it comes from the secrets of the CI. Without it the debug one is used (local tests only).
    val keystore = System.getenv("HOMELHUB_KEYSTORE")
    signingConfigs {
        if (!keystore.isNullOrEmpty()) create("release") {
            storeFile = file(keystore)
            storePassword = System.getenv("HOMELHUB_KEYSTORE_PASSWORD")
            keyAlias = "homelhub"
            keyPassword = System.getenv("HOMELHUB_KEYSTORE_PASSWORD")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (keystore.isNullOrEmpty()) "debug" else "release")
        }
    }
}

// The agent is the same as on PCs. Only the package: agent/ also has tokens and the development environment.
val agentSource = tasks.register<Sync>("agentSource") {
    from("../../../agent") {
        include("homelhub_agent/**")
        exclude("**/__pycache__/**")
    }
    into(layout.buildDirectory.dir("agent"))
}

chaquopy {
    defaultConfig {
        version = "3.14"
        // Modules are installed by copying them from the catalog: the sources are needed, and as real files.
        pyc { src = false }
        extractPackages("homelhub_agent")
    }
    sourceSets { getByName("main") { srcDir(layout.buildDirectory.dir("agent")) } }
}

tasks.matching { it.name.contains("PythonSources") }.configureEach { dependsOn(agentSource) }

dependencies { implementation("androidx.annotation:annotation:1.9.1") }

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
