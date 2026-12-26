allprojects {
    repositories {
        google()
        mavenCentral()
    }
    // video_player_android 2.13 requires Media3 1.9.2. Pin it so transitive
    // dependencies cannot silently downgrade ExoPlayer and break HLS playback.
    configurations.all {
        resolutionStrategy.eachDependency {
            if (requested.group == "androidx.media3") {
                useVersion("1.9.2")
                because("video_player_android requires Media3 1.9.2")
            }
        }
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
}
// Some video plugins still declare compileSdk 34 while their Media3
// dependencies require 35/36. Force every Android library onto 36.
subprojects {
    afterEvaluate {
        if (project.plugins.hasPlugin("com.android.library")) {
            project.extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
                compileSdk = 36
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
