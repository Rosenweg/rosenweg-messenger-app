allprojects {
    repositories {
        google()
        mavenCentral()
        // nur org.fossify:mmslib (SMS/MMS, Stufe 2)
        maven {
            url = uri("https://www.jitpack.io")
            content { includeGroup("org.fossify") }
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
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
