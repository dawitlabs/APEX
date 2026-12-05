package com.example.mixed

class EntryTest {
    fun identifierIsMixed() {
        check(Entry().identifier() == "mixed")
    }
}
