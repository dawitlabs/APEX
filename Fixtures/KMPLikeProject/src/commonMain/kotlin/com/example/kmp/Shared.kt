package com.example.kmp

expect fun platformName(): String

fun greeting(): String = "hello from ${platformName()}"
