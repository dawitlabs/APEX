package fixtures

fun twice(value: Int): Int = value * 2

class Greeter(private val name: String) {
    fun greet(): String = "hello, $name"
}
