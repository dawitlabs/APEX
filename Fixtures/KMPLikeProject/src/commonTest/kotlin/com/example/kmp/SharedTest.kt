package com.example.kmp

class SharedTest {
    fun greetingMentionsThePlatform() {
        check(greeting().contains(platformName()))
    }
}
