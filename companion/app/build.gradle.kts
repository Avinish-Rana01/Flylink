import java.util.Properties

plugins {
    id("com.android.application")
}

val keyProps = Properties()
val keyPropsFile = rootProject.file("../app/android/key.properties")
if (keyPropsFile.exists()) {
    keyPropsFile.readText(Charsets.UTF_8).removePrefix("\uFEFF").reader().use { keyProps.load(it) }
}

android {
    namespace = "dev.flylink.companion"
    compileSdk = 36

    defaultConfig {
        applicationId = "dev.flylink.companion"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        val envStore = System.getenv("FLYLINK_KEYSTORE")
        val propStore = keyProps.getProperty("storeFile")
        val resolvedStore = when {
            !envStore.isNullOrBlank() -> file(envStore)
            !propStore.isNullOrBlank() -> rootProject.file("../packaging/flylink-release.jks")
            else -> null
        }
        if (resolvedStore != null && resolvedStore.exists()) {
            create("releaseSign") {
                storeFile = resolvedStore
                storePassword = System.getenv("FLYLINK_STORE_PASSWORD") ?: keyProps.getProperty("storePassword")
                keyAlias = System.getenv("FLYLINK_KEY_ALIAS") ?: keyProps.getProperty("keyAlias")
                keyPassword = System.getenv("FLYLINK_KEY_PASSWORD") ?: keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = signingConfigs.findByName("releaseSign") ?: signingConfigs.getByName("debug")
        }
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
}
