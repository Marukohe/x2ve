plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.serialization)
}
kotlin { compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 } }
java { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
dependencies {
    api(libs.coroutines)
    api(libs.serialization)
    api(libs.okhttp)
    implementation(libs.jsoup)
    testImplementation(libs.kotlin.test)
}
tasks.test {
    inputs.dir(rootDir.resolve("../spec/fixtures"))
    systemProperty("fixtures", rootDir.resolve("../spec/fixtures").path)
}
