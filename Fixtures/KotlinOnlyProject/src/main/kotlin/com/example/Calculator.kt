package com.example

class Calculator {
    fun add(a: Int, b: Int): Int = a + b

    fun divide(numerator: Int, denominator: Int): Int {
        require(denominator != 0) { "denominator must not be zero" }
        return numerator / denominator
    }
}
