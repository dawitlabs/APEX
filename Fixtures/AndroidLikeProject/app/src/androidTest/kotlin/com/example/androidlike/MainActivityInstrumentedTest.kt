package com.example.androidlike

class MainActivityInstrumentedTest {
    fun launches() {
        check(MainActivity().greeting() == "hello")
    }
}
