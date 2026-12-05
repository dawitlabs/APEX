package com.example.androidlike

class GreetingTest {
    fun greetingIsNotEmpty() {
        check(MainActivity().greeting().isNotEmpty())
    }
}
