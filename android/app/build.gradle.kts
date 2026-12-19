plugins {
    id("com.android.application")
    kotlin("android")
    kotlin("plugin.compose")
    kotlin("plugin.serialization")
}

android {
    namespace = "dev.ondori.digues"
    compileSdk = 36
    ndkVersion = "27.1.12297006"
    defaultConfig {
        applicationId = "dev.ondori.digues"
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
        ndk { abiFilters += "arm64-v8a" }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        create("benchmark") {
            initWith(getByName("release"))
            matchingFallbacks += "release"
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    bundle { language { enableSplit = false } }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    testOptions.unitTests.isReturnDefaultValues = false
}

kotlin {
    jvmToolchain(21)
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
}

val buildCore by tasks.registering(Exec::class) {
    val root = rootProject.projectDir
    inputs.files(fileTree(root.resolve("core-jni")) { exclude("target/**") }, root.resolve("scripts/build-core-android.sh"))
    outputs.file("src/main/jniLibs/arm64-v8a/libdigues_core.so")
    commandLine(root.resolve("scripts/build-core-android.sh"))
}
val testCatalogDir = layout.buildDirectory.dir("generated/testCatalog")
val checkTranslations by tasks.registering(Exec::class) {
    val script = rootProject.file("scripts/sync-strings.py")
    val output = testCatalogDir.get().file("catalog.json")
    inputs.files(script, rootProject.file("scripts/overlay.json"), rootProject.file("../Shared/Localizable.xcstrings"),
        rootProject.file("../Shared/StockStrings.xcstrings"), fileTree("src/main/res") { include("values*/strings.xml") })
    outputs.file(output)
    commandLine("python3", script, "--check", "--test-catalog", output.asFile)
}
android.sourceSets["androidTest"].assets.srcDir(testCatalogDir)
tasks.matching { it.name == "preDebugAndroidTestBuild" }.configureEach { dependsOn(checkTranslations) }

val emojiDir = layout.buildDirectory.dir("generated/emoji")
val generateEmoji by tasks.registering(Exec::class) {
    val script = rootProject.file("scripts/emoji-data.py")
    val source = rootProject.file("../Shared/Chat")
    inputs.files(script, source.resolve("EmojiCatalog.swift"), source.resolve("EmojiCatalogData.swift"))
    outputs.dir(emojiDir)
    commandLine("python3", script, emojiDir.get().asFile)
}
android.sourceSets["main"].java.srcDir(emojiDir)
val packagePoll by tasks.registering(Zip::class) {
    from(rootProject.file("../app-catalogue/apps/digues-poll")) { include("index.html", "manifest.toml", "icon.png") }
    archiveFileName.set("digues-poll-1.0.0.xdc")
    destinationDirectory.set(layout.buildDirectory.dir("generated/poll"))
    isPreserveFileTimestamps = false
    isReproducibleFileOrder = true
}
android.sourceSets["main"].assets.srcDir(packagePoll.map { it.destinationDirectory })
tasks.named("preBuild") { dependsOn(buildCore, packagePoll, generateEmoji) }

dependencies {
    val compose = platform("androidx.compose:compose-bom:2026.03.01")
    implementation(compose)
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.interpolator:interpolator:1.0.0")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("androidx.activity:activity-ktx:1.11.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.animation:animation")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.9.0")
    implementation("androidx.media3:media3-exoplayer:1.8.0")
    implementation("androidx.media3:media3-ui:1.8.0")
    implementation("androidx.media3:media3-transformer:1.8.0")
    implementation("androidx.media3:media3-effect:1.8.0")
    val camera = "1.5.3"
    implementation("androidx.camera:camera-video:$camera")
    implementation("androidx.camera:camera-camera2:$camera")
    implementation("androidx.camera:camera-lifecycle:$camera")
    implementation("androidx.camera:camera-view:$camera")
    implementation("androidx.exifinterface:exifinterface:1.4.2")
    implementation("com.google.zxing:core:3.5.3")
    implementation("androidx.browser:browser:1.9.0")
    implementation("androidx.webkit:webkit:1.14.0")
    implementation("io.getstream:stream-webrtc-android:1.3.10")
    implementation("com.airbnb.android:lottie-compose:6.6.7")
    implementation("io.coil-kt.coil3:coil-compose:3.3.0")
    implementation("io.coil-kt.coil3:coil-gif:3.3.0")
    implementation("io.coil-kt.coil3:coil-video:3.3.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.jsoup:jsoup:1.18.3")
    implementation("com.google.re2j:re2j:1.8")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.2")
    androidTestImplementation(compose)
    androidTestImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    // Android 17 removed the hidden InputManager entry used by older Espresso injectors.
    androidTestImplementation("androidx.test.espresso:espresso-core:3.8.0-alpha04")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    debugImplementation("androidx.compose.ui:ui-tooling")
}

providers.gradleProperty("referenceUi").orNull?.let { reference ->
    val ui = file(reference)
    val bridge = rootProject.file("scripts/prepare-reference.py")
    val output = layout.buildDirectory.dir("generated/visualReference")
    val visualResources = layout.buildDirectory.dir("generated/visualResources")
    val prepareReference by tasks.registering(Exec::class) {
        inputs.files(bridge, rootProject.file("../scripts/test-peer/fixtures/photo.jpg"),
            ui.resolve("ActionBar/MessageDrawable.java"), ui.resolve("Components/CubicBezierInterpolator.java"),
            ui.resolve("CameraScanActivity.java"), ui.resolve("DialogsActivity.java"), ui.resolve("Components/FilterTabsView.java"),
            ui.resolve("Components/blur3/DownscaleScrollableNoiseSuppressor.java"), ui.resolve("../messenger/AndroidUtilities.java"),
            ui.resolve("Components/ChatAttachAlert.java"), ui.resolve("Components/glass/GlassTabView.java"),
            ui.resolve("Cells/PhotoAttachPhotoCell.java"), ui.resolve("Components/CheckBoxBase.java"),
            ui.resolve("Components/PathAnimator.java"), ui.resolve("Components/PlayPauseDrawable.java"), ui.resolve("ActionBar/Theme.java"),
            ui.resolve("Components/RecordedAudioPlayerView.java"), ui.resolve("Components/Stardust.java"),
            ui.resolve("Components/MsgClockDrawable.java"), ui.resolve("Cells/ChatMessageCell.java"),
            ui.resolve("Cells/DialogCell.java"), ui.resolve("Components/TableColumnBalancer.java"),
            ui.resolve("Components/Crop/CropAreaView.java"), ui.resolve("Components/blur3/BlurredBackgroundWithFadeDrawable.java"),
            ui.resolve("../utils/glass/source/GlassSourceBitmap.java"),
            ui.resolve("Components/VideoForwardDrawable.java"), ui.resolve("Components/VideoPlayerSeekBar.java"),
            ui.resolve("PhotoViewer.java"), ui.resolve("Components/ClippingImageView.java"), ui.resolve("Components/SeekBarWaveform.java"),
            ui.resolve("Components/ReactionsContainerLayout.java"), ui.resolve("../../../../res/anim/popup_context_in.xml"),
            ui.resolve("TextMessageEnterTransition.java"), ui.resolve("recyclerview/ChatListItemAnimator.java"))
        outputs.dirs(output, visualResources)
        commandLine("python3", bridge, ui, output.get().asFile, visualResources.get().asFile)
    }
    android.sourceSets["androidTest"].java.srcDirs("src/referenceTest/java", output)
    android.sourceSets["androidTest"].res.srcDir(visualResources)
    tasks.matching { it.name == "preDebugAndroidTestBuild" }.configureEach { dependsOn(prepareReference) }
}

tasks.register<Exec>("leasedDebugAndroidTest") {
    group = "verification"
    description = "Run native tests on a specific leased emulator with -PsimlockLease=<file> and -Pscenario=<name>"
    dependsOn("assembleDebug", "assembleDebugAndroidTest")
    workingDir(rootProject.projectDir)
    val lease = providers.gradleProperty("simlockLease")
    val scenario = providers.gradleProperty("scenario").orElse("local")
    doFirst {
        require(lease.isPresent) { "Pass -PsimlockLease=<Simlock JSON lease file>" }
        commandLine("python3", "scripts/test-device.py", "--lease", lease.get(), "--scenario", scenario.get())
    }
}
