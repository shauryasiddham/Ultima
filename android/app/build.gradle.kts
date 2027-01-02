plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// The signing key stays on the user's Mac (see scripts/phone-build.sh). Losing it means the app must be removed before a new one installs.
val keyFile = System.getenv("ULTRON_KEYSTORE")

android {
    namespace = "io.github.shauryasiddham.ultron"
    compileSdk = 36
    defaultConfig {
        applicationId = "io.github.shauryasiddham.ultron"
        minSdk = 31
        targetSdk = 36
        versionCode = (System.getenv("ULTRON_BUILD") ?: "1").toInt()
        versionName = "0.1.0"
    }
    if (keyFile != null) signingConfigs.create("own") {
        storeFile = file(keyFile)
        storePassword = System.getenv("ULTRON_KEYSTORE_PASSWORD")
        keyAlias = "ultron"
        keyPassword = System.getenv("ULTRON_KEYSTORE_PASSWORD")
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            if (keyFile != null) signingConfig = signingConfigs.getByName("own")
        }
    }
    buildFeatures { compose = true; buildConfig = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    lint { checkReleaseBuilds = false }
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.10.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
}
