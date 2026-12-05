import ApexCore

/// A small hand-written argument parser.
///
/// APEX takes no third-party dependencies, and its surface is one command plus
/// an optional path and a flat set of flags. Unknown options are refused rather
/// than ignored, so a typo never silently changes what a run verifies.
struct CommandLineInput: Sendable {
    var command: String?
    var positionals: [String]
    var booleans: Set<String>
    var values: [String: String]

    func boolean(_ name: String) -> Bool { booleans.contains(name) }
    func value(_ name: String) -> String? { values[name] }

    func integer(_ name: String) throws -> Int? {
        guard let raw = values[name] else { return nil }
        guard let parsed = Int(raw), parsed > 0 else {
            throw ApexError.invalidArgument("--\(name) expects a positive whole number, got '\(raw)'")
        }
        return parsed
    }

    /// Zero is a meaningful value for a warmup count: it means "no warmup",
    /// which is a different measurement rather than a mistake.
    func nonNegativeInteger(_ name: String) throws -> Int? {
        guard let raw = values[name] else { return nil }
        guard let parsed = Int(raw), parsed >= 0 else {
            throw ApexError.invalidArgument("--\(name) expects a whole number of zero or more, got '\(raw)'")
        }
        return parsed
    }

    /// A seed is an unsigned 64-bit value, so the whole range a generator
    /// accepts can be written on the command line.
    func unsignedInteger(_ name: String) throws -> UInt64? {
        guard let raw = values[name] else { return nil }
        guard let parsed = UInt64(raw) else {
            throw ApexError.invalidArgument("--\(name) expects a whole number of zero or more, got '\(raw)'")
        }
        return parsed
    }

    /// A tolerance between 0 and 1, read as a fraction of the baseline.
    func fraction(_ name: String) throws -> Double? {
        guard let raw = values[name] else { return nil }
        guard let parsed = Double(raw), parsed.isFinite, parsed >= 0, parsed <= 1 else {
            throw ApexError.invalidArgument("--\(name) expects a fraction between 0 and 1, got '\(raw)'")
        }
        return parsed
    }

    /// - Parameters:
    ///   - booleanFlags: long names accepted without a value.
    ///   - valueOptions: long names requiring a value, as `--name value` or `--name=value`.
    ///   - aliases: short forms mapped to their long name.
    static func parse(
        _ arguments: [String],
        booleanFlags: Set<String>,
        valueOptions: Set<String>,
        aliases: [String: String] = [:]
    ) throws -> CommandLineInput {
        var input = CommandLineInput(command: nil, positionals: [], booleans: [], values: [:])
        var index = 0
        var onlyPositionals = false

        while index < arguments.count {
            let argument = arguments[index]
            index += 1

            if onlyPositionals {
                input.positionals.append(argument)
                continue
            }
            if argument == "--" {
                onlyPositionals = true
                continue
            }

            if argument.hasPrefix("--") || (argument.hasPrefix("-") && argument.count > 1) {
                var name: String
                var inlineValue: String?
                if argument.hasPrefix("--") {
                    let body = String(argument.dropFirst(2))
                    if let separator = body.firstIndex(of: "=") {
                        name = String(body[body.startIndex..<separator])
                        inlineValue = String(body[body.index(after: separator)...])
                    } else {
                        name = body
                    }
                } else {
                    name = String(argument.dropFirst())
                }
                name = aliases[name] ?? name

                if valueOptions.contains(name) {
                    if let inlineValue {
                        input.values[name] = inlineValue
                        continue
                    }
                    guard index < arguments.count else {
                        throw ApexError.invalidArgument("--\(name) expects a value")
                    }
                    input.values[name] = arguments[index]
                    index += 1
                    continue
                }
                if booleanFlags.contains(name) {
                    guard inlineValue == nil else {
                        throw ApexError.invalidArgument("--\(name) does not take a value")
                    }
                    input.booleans.insert(name)
                    continue
                }
                throw ApexError.invalidArgument("unknown option '\(argument)'")
            }

            if input.command == nil {
                input.command = argument
            } else {
                input.positionals.append(argument)
            }
        }
        return input
    }
}
