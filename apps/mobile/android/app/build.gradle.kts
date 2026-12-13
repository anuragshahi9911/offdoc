import java.util.Properties

// Upload key lives outside the repo: OFFDOC_KEYSTORE_PROPERTIES or ~/workstation/personal/offdoc-keys/key.properties
val keyProps = Properties()
val keyFile = file(System.getenv("OFFDOC_KEYSTORE_PROPERTIES")
    ?: "${System.getProperty("user.home")}/workstation/personal/offdoc-keys/key.properties")
if (keyFile.exists()) keyFile.inputStream().use { stream -> keyProps.load(stream) }

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    packaging {
        resources {
            // PdfBox brings BouncyCastle, but PDF passwords only use AES/RC4: the post-quantum
            // tables (about 8 MB) are never loaded. Smaller download, faster install.
            excludes += "org/bouncycastle/pqc/**"
        }
    }
    namespace = "com.slothtech.offdoc"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.slothtech.offdoc"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keyProps.isNotEmpty()) {
            create("upload") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keyProps.isNotEmpty()) signingConfigs.getByName("upload") else signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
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
    // PDF engine (Apache 2.0): merge, split, passwords, compression, stamping.
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")
    // Text recognition, bundled so it works offline from the first use.
    implementation("com.google.mlkit:text-recognition:16.0.1")
    implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")
    // QR and barcode reading, bundled.
    implementation("com.google.mlkit:barcode-scanning:17.3.0")
    // Background removal: the model comes with Google Play services at install time (see the manifest).
    implementation("com.google.android.gms:play-services-mlkit-subject-segmentation:16.0.0-beta1")
}
