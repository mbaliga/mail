import java.util.Properties

// :app — "You've got Mail".
//
// Everything that does not need a device lives in :mail-core and :mail-ai; this module is the UI
// (Compose, in the constellation's navigation shell and Hyle's material language) plus the pieces
// that only exist on Android: the Keystore, WorkManager, notifications, OAuth consent screens, and
// the on-device models (Gemini Nano through AICore, a local Gemma file through MediaPipe).
plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// Google and Microsoft sign-in need the app registered with each company once, so what a build knows
// about them comes from local.properties (or the environment in CI) — never from the repository.
// Without them Gmail asks for an app password and Microsoft accounts are shown as unavailable, rather
// than offering a button that fails; see README → "Sign-in setup".
val localProps = Properties().apply {
    rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}
fun secretProp(name: String): String = localProps.getProperty(name) ?: System.getenv(name) ?: ""

// Play Store bundles ship the local-model runtime (MediaPipe, 27 MB of native code) as an
// on-demand feature module; every other build carries it in the base app. See settings.gradle.kts.
val splitOnDevice = providers.gradleProperty("splitOnDevice").orNull == "true"

android {
    namespace = "dev.aarso.mail.app"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.asoc.youvegotmail"
        minSdk = 31
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
        // AppAuth's redirect receiver (Microsoft sign-in) listens on this scheme.
        manifestPlaceholders["appAuthRedirectScheme"] = "com.asoc.youvegotmail"
        buildConfigField("boolean", "SPLIT_ON_DEVICE", splitOnDevice.toString())
        // Google needs no id in the app (it matches the package and signing certificate), only the fact that it is registered.
        buildConfigField("boolean", "GOOGLE_SIGN_IN", (secretProp("GOOGLE_SIGN_IN_ENABLED").trim() == "true").toString())
        buildConfigField("String", "MICROSOFT_CLIENT_ID", "\"${secretProp("MICROSOFT_CLIENT_ID").trim()}\"")
        // Debug builds also carry x86_64 so emulators work; release is phones only (arm64).
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    // The privacy policy ships inside the app, from the same file that is published on the web.
    sourceSets["main"].assets.srcDir(rootProject.file("docs/store/in-app"))

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Sideloadable release builds out of CI. The signed-release workflow strips this and signs with the upload key.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    if (splitOnDevice) dynamicFeatures += setOf(":ondevice")

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }

    packaging {
        resources {
            excludes += setOf(
                "META-INF/INDEX.LIST", "META-INF/DEPENDENCIES", "META-INF/LICENSE*", "META-INF/NOTICE*",
                "META-INF/*.kotlin_module", "META-INF/versions/9/previous-compilation-data.bin", "META-INF/io.netty.versions.properties",
                // GraalVM native-image configs shipped inside the Anthropic SDK: meaningless on Android.
                "META-INF/native-image/**",
            )
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
        unitTests.isIncludeAndroidResources = true
        unitTests.all { test ->
            test.systemProperty("roborazzi.test.record", "true")
            test.systemProperty("robolectric.graphicsMode", "NATIVE")
            test.maxHeapSize = "3g"
            // Robolectric fetches its Android runtime from Maven Central by itself; a mirror can be
            // supplied for networks where Central is unreachable or rate-limited.
            System.getenv("ROBOLECTRIC_REPO")?.let { test.systemProperty("robolectric.dependency.repo.url", it) }
        }
    }
}

kotlin { jvmToolchain(17) }

// Release is for phones: leave the emulator ABI's native libraries (MediaPipe alone is 30 MB) out.
// CI keeps them (-PemulatorAbi=true) for one build only, to start the shrunk release app on an emulator.
if (providers.gradleProperty("emulatorAbi").orNull != "true") androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.add("**/x86_64/**")
    }
}

dependencies {
    implementation(project(":mail-ai"))
    if (!splitOnDevice) implementation(project(":ondevice-runtime"))
    implementation(libs.androidx.profileinstaller)
    implementation(libs.play.feature.delivery)
    implementation(libs.play.feature.delivery.ktx)

    // The constellation.
    implementation("com.asystemofcells:hyle:0.2.0")
    implementation("com.asystemofcells:cell-shell:0.1.0")
    implementation("com.asystemofcells:crash-recovery:1.4.0")
    implementation("com.asystemofcells:feedback:0.1.0")
    implementation("com.asystemofcells:widget-kit:0.1.0")

    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.process)
    implementation(libs.androidx.lifecycle.service)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.text)
    implementation(libs.androidx.compose.foundation)
    implementation(libs.androidx.compose.animation)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.ui.tooling.preview)
    debugImplementation(libs.androidx.compose.ui.tooling)
    implementation(libs.androidx.work.runtime.ktx)
    implementation(libs.androidx.browser)
    implementation(libs.androidx.sqlite.bundled)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.coroutines.play.services)
    implementation(libs.kotlinx.coroutines.guava)

    // Sign-in: Google's on-device Authorization API for Gmail; AppAuth (PKCE) for Microsoft.
    implementation(libs.play.services.auth)
    implementation(libs.appauth)

    // On-device intelligence.
    implementation(libs.mlkit.genai.prompt)
    implementation(libs.mlkit.genai.summarization)
    implementation(libs.mlkit.genai.proofreading)
    implementation(libs.mlkit.genai.rewriting)

    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.roborazzi)
    testImplementation(libs.roborazzi.compose)
    testImplementation(libs.roborazzi.junit)
    testImplementation(libs.androidx.test.core)
    testImplementation(platform(libs.androidx.compose.bom))
    testImplementation(libs.androidx.compose.ui.test.junit4)
    testImplementation(libs.androidx.work.testing)
    testImplementation(libs.kotlinx.coroutines.test)
    // On the JVM the store needs SQLite built for the host, not the Android .so files.
    testImplementation(libs.androidx.sqlite.bundled.jvm)
    debugImplementation(libs.androidx.compose.ui.test.manifest)
}

// Unit tests run on the host JVM: swap the Android build of bundled SQLite for the host build.
configurations.matching { it.name.endsWith("UnitTestRuntimeClasspath") }.configureEach {
    exclude(group = "androidx.sqlite", module = "sqlite-bundled-android")
}
