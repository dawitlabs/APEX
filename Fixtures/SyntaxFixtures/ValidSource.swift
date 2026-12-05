// Parses and type-checks on every platform.
struct Measurement {
    let name: String
    let value: Double
}

func total(of measurements: [Measurement]) -> Double {
    measurements.reduce(0) { $0 + $1.value }
}
