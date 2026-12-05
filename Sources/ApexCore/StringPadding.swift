public extension String {
    /// Pads to `width` without ever truncating. Foundation's
    /// `padding(toLength:)` shortens a longer string, which silently corrupts
    /// values such as `unsupported_on_platform` in aligned output.
    func padded(to width: Int) -> String {
        count >= width ? self : self + String(repeating: " ", count: width - count)
    }
}
