// Deliberately malformed: the parameter list is never closed.
struct Broken {
    let value: Int
func compute( -> Int {
    return value
