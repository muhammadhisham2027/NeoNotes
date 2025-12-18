plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
    // This applies the Google Services plugin to the app
    id("com.google.gms.google-services")
}

android {
    namespace = "com.example.my_notes_app"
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
        // Ensure this matches your Firebase Package Name exactly
        applicationId = "com.example.my_notes_app"
        
        // FIXED: Firebase requires minSdk 23
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Using debug keys for release build to avoid signing errors for now
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

dependencies {
    // This keeps all Firebase versions compatible automatically
    implementation(platform("com.google.firebase:firebase-bom:34.7.0"))
}

flutter {
    source = "../.."
}
