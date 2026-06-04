// 独立可构建的 SDK 工程入口。被测 App 通过 Maven 坐标或 :sdk 模块依赖引入。
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

// 单模块工程:根项目自身即为 library 模块(避免两个 project 指向同一目录,
// 这在 Gradle 8+ 下会报 "Multiple projects have project directory")。
rootProject.name = "sdk-android"
