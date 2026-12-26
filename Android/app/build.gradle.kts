import com.android.build.api.artifact.SingleArtifact

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.aikeyboard.android"
    compileSdk = 37
    useLibrary("android.test.runner")
    useLibrary("android.test.base")

    defaultConfig {
        applicationId = "com.aikeyboard.android"
        minSdk = 26
        targetSdk = 37
        testInstrumentationRunner = "android.test.InstrumentationTestRunner"
        // Visible version 1.N comes from ../VERSION; versionCode = 100 + N always increases; the stamp stays internal.
        val appVer = rootProject.file("../VERSION").takeIf { it.exists() }?.readText()?.trim() ?: "1.1"
        val minor = appVer.substringAfter('.', "1").toIntOrNull() ?: 1
        versionCode = 100 + minor
        versionName = appVer
        buildConfigField("String", "BUILD_STAMP", "\"" + ((project.findProperty("buildStamp") as String?) ?: "202612160000") + "\"")
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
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
}

// Android Studio "Run" builds inject android:testOnly="true" (android.injected.testOnly), which makes
// a plain `adb install` or sideload fail with INSTALL_FAILED_TEST_ONLY. Strip it from the merged manifest
// so every APK this project produces installs normally.
abstract class StripTestOnlyTask : DefaultTask() {
    @get:InputFile
    abstract val mergedManifest: RegularFileProperty

    @get:OutputFile
    abstract val updatedManifest: RegularFileProperty

    @TaskAction
    fun strip() {
        val text = mergedManifest.get().asFile.readText()
        updatedManifest.get().asFile.writeText(text.replace(Regex("\\s+android:testOnly=\"true\""), ""))
    }
}

androidComponents {
    onVariants { variant ->
        val taskName = "stripTestOnly" + variant.name.replaceFirstChar { it.uppercase() }
        val stripTask = project.tasks.register(taskName, StripTestOnlyTask::class.java)
        variant.artifacts.use(stripTask)
            .wiredWithFiles(StripTestOnlyTask::mergedManifest, StripTestOnlyTask::updatedManifest)
            .toTransform(SingleArtifact.MERGED_MANIFEST)
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("com.google.android.material:material:1.12.0")
    testImplementation("junit:junit:4.13.2")
}
