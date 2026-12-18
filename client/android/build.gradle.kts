allprojects {
    repositories {
        google()
        mavenCentral()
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

subprojects {
    project.evaluationDependsOn(":app")
}

subprojects {
    if (name == "video_player_android") {
        apply(from = rootProject.file("video_first_frame.gradle"))
    }
    if (name == "integration_test") {
        configurations.configureEach {
            resolutionStrategy.eachDependency {
                // Flutter 3.47.7 declares dynamic ranges. Preserve the versions
                // selected by the verified Debug classpath without metadata probes.
                val pinnedVersion = when ("${requested.group}:${requested.name}:${requested.version}") {
                    "androidx.test:runner:1.2+" -> "1.3.0"
                    "androidx.test:rules:1.2+" -> "1.2.0"
                    "androidx.test.espresso:espresso-core:3.3+" -> "3.3.0"
                    else -> null
                }
                if (pinnedVersion != null) {
                    useVersion(pinnedVersion)
                    because("Keep the already verified integration_test dependency set deterministic")
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
