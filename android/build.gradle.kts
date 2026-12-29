plugins {
    kotlin("jvm") version "2.0.21"
    `maven-publish`
    signing
}

group = "com.bunloop"
version = "0.1.0-beta.6"

repositories { mavenCentral() }
dependencies {
    compileOnly("org.json:json:20240303")
    compileOnly("com.google.android:android:4.1.1.4")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
}
kotlin { jvmToolchain(17) }
java {
    withSourcesJar()
    withJavadocJar()
}
tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
    compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_1_8)
}
tasks.withType<JavaCompile>().configureEach {
    options.release.set(8)
}
java {
    sourceCompatibility = JavaVersion.VERSION_1_8
    targetCompatibility = JavaVersion.VERSION_1_8
}
publishing {
    publications {
        create<MavenPublication>("inbox") {
            from(components["java"])
            pom {
                name = "Bunloop Notification Inbox"
                description = "App Inbox and in-app messages for Android."
                url = "https://bunloop.com/"
                licenses {
                    license {
                        name = "Apache License, Version 2.0"
                        url = "https://www.apache.org/licenses/LICENSE-2.0"
                    }
                }
                developers { developer { id = "bunloop"; name = "Bunloop" } }
                scm {
                    url = "https://github.com/Zonalds/bunloop-notification-inbox-mobile"
                    connection = "scm:git:https://github.com/Zonalds/bunloop-notification-inbox-mobile.git"
                    tag = project.version.toString()
                }
            }
        }
    }
}
signing {
    isRequired = providers.gradleProperty("signInboxRelease").isPresent
    sign(publishing.publications["inbox"])
}
