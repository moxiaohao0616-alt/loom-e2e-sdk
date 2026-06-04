// e2e-test 环境切换 SDK —— Android library 模块 + Maven Central 发布配置。
//
// 发布:由 ../publish.sh 驱动(它会自举 Gradle wrapper、注入凭证),亦可手动:
//   ./gradlew publishToMavenCentral               # 上传并自动 release 到 Central Portal
//   ./gradlew publishToMavenLocal                 # 本地验证(dry-run)
//
// 坐标:group/artifact 见下方 mavenPublishing.coordinates;版本统一取自 ../VERSION。
// 发布前需在 Central Portal 验证 namespace「io.github.moxiaohao0616-alt」(GitHub 账号验证),否则上传会被拒。
import com.vanniktech.maven.publish.SonatypeHost

plugins {
    id("com.android.library") version "8.5.2"
    id("org.jetbrains.kotlin.android") version "1.9.24"
    id("com.vanniktech.maven.publish") version "0.30.0"
}

// 版本单一来源:sdk/VERSION(同时被 iOS podspec 复用)。
val sdkVersion = file("../VERSION").readText().trim()

android {
    namespace = "com.foru56.e2e.sdk"
    compileSdk = 34

    defaultConfig {
        minSdk = 23
        consumerProguardFiles("consumer-rules.pro")

        // SDK 能力的总开关:仅测试构建为 true。正式包默认 false,
        // install() 之外的所有调用变为空操作(返回 SdkResult.Disabled)。
        buildConfigField("boolean", "E2E_SDK_ENABLED", "false")
    }

    buildTypes {
        // 测试/灰度构建:开启 SDK 能力。
        create("e2e") {
            initWith(getByName("debug"))
            buildConfigField("boolean", "E2E_SDK_ENABLED", "true")
        }
        release {
            isMinifyEnabled = false
        }
    }

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }
    // 发布的 release 变体(含 sources/javadoc)由 vanniktech 插件自动配置,
    // 这里不再手动 singleVariant("release"),否则会重复声明而报错。
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    // 描述符拉取用 java.net.HttpURLConnection;JSON 用 Android 内置 org.json。
    // 不引入 OkHttp / Retrofit / Gson,避免与宿主网络栈版本冲突。
}

// ---- Maven Central(Sonatype Central Portal)发布 ----
//
// 凭证经 Gradle property 注入(publish.sh 会把约定环境变量映射成 ORG_GRADLE_PROJECT_*):
//   mavenCentralUsername / mavenCentralPassword  → Central Portal 的 user token
//   signingInMemoryKey / signingInMemoryKeyPassword → GPG armored 私钥及其口令
mavenPublishing {
    // 首发用手动确认:上传到 Central Portal「已校验/待发布」,在网页点 Publish 才永久生效(可逆到此为止)。
    // 走通后若要 CI 全自动,可改回 automaticRelease = true。
    publishToMavenCentral(SonatypeHost.CENTRAL_PORTAL, automaticRelease = false)
    // 仅在配置了 GPG 密钥时签名:本地 dry-run(publishToMavenLocal,无密钥)不签名也能验证打包;
    // 真发布到 Central 时 publish.sh 强制注入 SIGNING_KEY → 此处自动启用签名(Central 要求签名)。
    if (project.findProperty("signingInMemoryKey") != null) {
        signAllPublications()
    }

    coordinates(
        groupId = "io.github.moxiaohao0616-alt",
        artifactId = "sdk-android",
        version = sdkVersion,
    )

    pom {
        name.set("e2e-test 环境切换 SDK (Android)")
        description.set("被测 App 集成的环境切换 SDK:按平台下发的描述符切 baseUrl/Host、应用变量与开关,回传就绪。只切环境、不做登录。")
        url.set("https://github.com/moxiaohao0616-alt/loom-e2e-sdk")
        inceptionYear.set("2026")

        licenses {
            license {
                // TODO(交付前确认许可证;如内部闭源,改为 Proprietary 并去掉开源 URL)。
                name.set("MIT License")
                url.set("https://opensource.org/licenses/MIT")
                distribution.set("repo")
            }
        }
        developers {
            developer {
                id.set("moxiaohao0616-alt")
                name.set("loom e2e-test team")
                // TODO(替换为对外联系邮箱)。
                email.set("noreply@example.com")
            }
        }
        scm {
            url.set("https://github.com/moxiaohao0616-alt/loom-e2e-sdk")
            connection.set("scm:git:https://github.com/moxiaohao0616-alt/loom-e2e-sdk.git")
            developerConnection.set("scm:git:ssh://git@github.com/moxiaohao0616-alt/loom-e2e-sdk.git")
        }
    }
}
