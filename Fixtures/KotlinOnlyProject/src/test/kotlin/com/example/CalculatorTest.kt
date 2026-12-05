package com.example

import kotlin.test.Test
import kotlin.test.assertEquals

class CalculatorTest {
    @Test
    fun addsTwoNumbers() {
        assertEquals(3, Calculator().add(1, 2))
    }
}
