import java.io.FileInputStream
import java.util.Properties

// Release 签名：读取 android/key.properties（本地文件，不入 git）。
// 缺失时（全新 clone / CI）回退 debug 签名，保证任何环境都能出包。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.styleme.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // core library desugaring：flutter_local_notifications 17.x 使用
        // java.time 等 API，需启用 desugaring 才能在 minSdk 24 上运行
        //（否则 checkReleaseAarMetadata 报错）。
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Release 签名（见 docs/build_release_guide.md 2.3）。
    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            // storeFile 的约定是**相对 android/ 目录**（key.properties.example 与
            // docs/build_release_guide.md 2.2 均如此规定），所以必须用
            // rootProject.file(...) 解析。用 file(...) 会相对 android/app/ 解析，
            // 得到 android/app/app/upload-key.jks 这种不存在的路径，
            // 报 "Keystore file ... not found for signing config 'release'"。
            storeFile = keystoreProperties["storeFile"]?.let { rootProject.file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    defaultConfig {
        // 应用唯一标识（包名）：com.styleme.app
        applicationId = "com.styleme.app"
        // 最低系统版本（Android 7.0 / API 24）：
        // - Flutter 3.47 默认 minSdk 24，显式声明固化，防止升级漂移；
        // - 兼容华为鸿蒙 HarmonyOS 4.x 及以下（基于 AOSP，API 级别 ≥ 24）
        //   与老款华为机型（Android 7 起）；低于 24 的罕见机型不支持。
        minSdk = 24
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // 已配置上传密钥（android/key.properties + app/upload-key.jks，
            // 详见 docs/build_release_guide.md 2.1/2.2）；密钥缺失时回退
            // debug 签名，保证全新 clone / CI 无密钥也能构建。
            signingConfig = if (keystorePropertiesFile.exists())
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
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
    // core library desugaring 运行时库（配合上方 isCoreLibraryDesugaringEnabled）。
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
