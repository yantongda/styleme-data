allprojects {
    repositories {
        google()
        maven { url = uri("https://maven.aliyun.com/repository/public") }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // 统一所有子项目（含插件模块）的 compileSdk 为 36（与 Flutter 默认一致）：
    // flutter_secure_storage 11.0.0 硬编码 compileSdk=37，而官方 SDK 平台包名为
    // platforms;android-37.0（ApiLevel=37.0），AGP 9 会以 hash 'android-37' 查找
    // 而匹配失败。此处统一覆盖为 36，插件编译无功能差异，且无需安装
    // android-37 平台，保证华为鸿蒙（Android 兼容）构建链稳定。
    afterEvaluate {
        val androidExt = extensions.findByName("android")
        if (androidExt is com.android.build.gradle.BaseExtension) {
            @Suppress("DEPRECATION")
            androidExt.compileSdkVersion(36)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
