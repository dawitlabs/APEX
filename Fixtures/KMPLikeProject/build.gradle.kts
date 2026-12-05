plugins {
    kotlin("multiplatform") version "2.1.0"
}

kotlin {
    jvm()
    iosArm64()
    sourceSets {
        val commonMain by getting
        val commonTest by getting
    }
}
