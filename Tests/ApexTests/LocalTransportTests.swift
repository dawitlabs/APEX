// Real transport. A socket is opened, a port is bound, bytes cross it, and the
// client that sent them records what happened as it happens.
//
// Every other network test in this repository builds its events by hand or
// generates them from a seed, which is the right way to drive one invariant in
// isolation and tells you nothing about whether a client instrumented the way
// the documentation describes can produce a trace APEX will accept. These tests
// close that gap, and they are the only place in the repository where APEX's
// own test process opens a socket.
//
// What they do not establish, and nothing here should be read as establishing:
//
//   - Anything about a real server, a real network or a real device. This is
//     127.0.0.1 inside a container with no route out. There is no DNS, no TLS
//     handshake, no congestion, no middlebox and no packet loss.
//   - Anything about APEX's own networking. APEX still opens no socket: the
//     server and the client here live in the test target, and `swift build`
//     produces no binary that contains either.
//   - A latency figure worth reporting. Loopback round trips on a loaded
//     two-core host measure the scheduler.
//
// What they do establish: that a client recording APEX's network event kinds
// while performing real I/O produces a trace that validates, that the
// invariants the owner declared decide on it, and that each of the seven
// behaviours the round asked for reaches the verifier as the event it should.

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

import ApexCore
import ApexExperience
import Foundation
import Testing

// MARK: - A bounded loopback server

/// What the server does with one accepted connection. The script is fixed
/// before the socket is bound, so a test never races the server into a
/// behaviour it did not choose.
enum ServerBehaviour: Sendable {
    /// A complete, well-formed response.
    case respond(status: Int, body: String)
    /// A 302 to `location`, which the client may follow.
    case redirect(to: String)
    /// Declares `Content-Length: declared` and sends `body`, which is shorter,
    /// then closes. A partial response.
    case truncate(declared: Int, body: String)
    /// Reads the request and closes without writing a byte.
    case dropWithoutResponding
    /// Waits, then responds. Exercises a client deadline.
    case delay(seconds: Double, status: Int)
    /// Newline-delimited messages, each written separately. With
    /// `dropAfter` set, closes after that many messages instead of finishing.
    case messages([String], dropAfter: Int?)
}

/// A single-threaded HTTP/1.1 server on 127.0.0.1, on a port the kernel picks,
/// serving a fixed script and then stopping.
///
/// Bounded three ways, because a wedged socket in a test suite is worse than a
/// failing assertion: it accepts exactly as many connections as the script has
/// entries, every accepted socket carries a receive timeout, and the whole
/// thread carries a deadline after which it closes everything and gives up.
final class LoopbackServer: @unchecked Sendable {
    /// The kernel's own ephemeral port, read back from the bound socket rather
    /// than guessed. Picking a number invites a flake on a busy host.
    let port: UInt16

    private let listener: Int32
    private let script: [ServerBehaviour]
    private let lock = NSLock()
    private var thread: Thread?
    private var served = 0
    private var failures: [String] = []

    /// How long one accepted connection may sit without sending anything, and
    /// how long the accept loop may run in total.
    private let socketTimeout: TimeInterval = 5
    private let lifetime: TimeInterval = 20

    init(script: [ServerBehaviour]) throws {
        self.script = script

        let descriptor = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard descriptor >= 0 else { throw TransportError.socket(errno) }

        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            close(descriptor)
            throw TransportError.bind(errno)
        }
        guard listen(descriptor, Int32(max(script.count, 1))) == 0 else {
            close(descriptor)
            throw TransportError.listen(errno)
        }

        var assigned = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &assigned) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard named == 0 else {
            close(descriptor)
            throw TransportError.bind(errno)
        }

        listener = descriptor
        port = UInt16(bigEndian: assigned.sin_port)
    }

    func start() {
        let worker = Thread { [self] in accept() }
        worker.name = "apex.loopback"
        lock.withLock { thread = worker }
        worker.start()
    }

    /// Closes the listener and waits for the accept loop to notice. Safe to
    /// call twice, which is what makes it usable from both the happy path and
    /// a `defer`.
    func stop() {
        shutdown(listener, Int32(SHUT_RDWR))
        close(listener)
        let deadline = Date().addingTimeInterval(socketTimeout)
        while Date() < deadline, lock.withLock({ thread?.isFinished == false }) {
            usleep(2000)
        }
    }

    /// Connections the server actually handled, and anything it could not do.
    /// A test that asserts only on the client's trace can pass while the server
    /// never ran, so both of these are checked.
    var connectionsServed: Int { lock.withLock { served } }

    /// Waits for the server to finish accounting for `count` connections.
    /// The counter is incremented after the connection is closed, so a client
    /// that got its whole response can return before the server has recorded
    /// serving it; reading the counter directly was a race in this harness.
    @discardableResult
    func waitForConnections(_ count: Int, timeout: TimeInterval = 5) -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, connectionsServed < count { usleep(2000) }
        return connectionsServed
    }
    var serverFailures: [String] { lock.withLock { failures } }

    private func accept() {
        let expiry = Date().addingTimeInterval(lifetime)
        for behaviour in script {
            guard Date() < expiry else {
                lock.withLock { failures.append("the accept loop ran out of time") }
                return
            }
            let connection = Glibc.accept(listener, nil, nil)
            guard connection >= 0 else {
                // A closed listener is how `stop()` ends this loop, so it is
                // only a failure while the script still expected a connection.
                lock.withLock { failures.append("accept failed: errno \(errno)") }
                return
            }
            var timeout = timeval(tv_sec: Int(socketTimeout), tv_usec: 0)
            setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            _ = readRequest(connection)
            apply(behaviour, to: connection)
            shutdown(connection, Int32(SHUT_RDWR))
            close(connection)
            lock.withLock { served += 1 }
        }
    }

    /// Reads until the blank line that ends the request head. A body is never
    /// needed here, and reading one would mean parsing a length.
    private func readRequest(_ connection: Int32) -> String {
        var text = ""
        var byte: UInt8 = 0
        var consumed = 0
        while consumed < 8192 {
            let got = read(connection, &byte, 1)
            guard got == 1 else { break }
            consumed += 1
            text.append(Character(UnicodeScalar(byte)))
            if text.hasSuffix("\r\n\r\n") { break }
        }
        return text
    }

    private func apply(_ behaviour: ServerBehaviour, to connection: Int32) {
        switch behaviour {
        case let .respond(status, body):
            write(connection, head(status: status, length: body.utf8.count) + body)
        case let .redirect(location):
            write(connection, "HTTP/1.1 302 Found\r\nLocation: \(location)\r\nContent-Length: 0\r\n\r\n")
        case let .truncate(declared, body):
            write(connection, head(status: 200, length: declared) + body)
        case .dropWithoutResponding:
            break
        case let .delay(seconds, status):
            Thread.sleep(forTimeInterval: seconds)
            write(connection, head(status: status, length: 2) + "ok")
        case let .messages(messages, dropAfter):
            // Chunked, so the client can read message boundaries without
            // knowing the total length in advance.
            write(connection, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
            for (index, message) in messages.enumerated() {
                if let dropAfter, index >= dropAfter { return }
                let payload = message + "\n"
                write(connection, String(format: "%x\r\n", payload.utf8.count) + payload + "\r\n")
                usleep(1000)
            }
            write(connection, "0\r\n\r\n")
        }
    }

    private func head(status: Int, length: Int) -> String {
        "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Status")\r\nContent-Length: \(length)\r\n\r\n"
    }

    private func write(_ connection: Int32, _ text: String) {
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let sent = bytes[offset...].withUnsafeBufferPointer { buffer in
                Glibc.write(connection, buffer.baseAddress, buffer.count)
            }
            guard sent > 0 else {
                lock.withLock { failures.append("write failed: errno \(errno)") }
                return
            }
            offset += sent
        }
    }
}

enum TransportError: Error {
    case socket(Int32)
    case bind(Int32)
    case listen(Int32)
    case connect(Int32)
}

// MARK: - A client that instruments itself

/// The outcome of one request, as the client saw it. Separate from the trace,
/// so a test can assert that what the client believed and what it recorded
/// agree — a producer whose trace disagrees with its own return value is the
/// failure mode instrumentation is for.
enum RequestOutcome: Equatable, Sendable {
    case completed(status: Int, bytes: Int)
    case timedOut
    case cancelled
    case truncated(received: Int, declared: Int)
    case connectionDropped
}

/// A minimal HTTP/1.1 client over a POSIX socket that records APEX network
/// events while it works.
///
/// This is the shape `Documentation/experience/instrumentation.md` describes,
/// applied to a transport instead of a gesture: one recorder, a monotonic
/// clock declared by kind, an operation identifier on every event, and a
/// terminal event on every path including the ones nobody wants.
struct InstrumentedTransportClient {
    private(set) var recorder: TraceRecorder
    private let origin = DispatchTime.now().uptimeNanoseconds
    private let port: UInt16

    /// Every field here is the client's own knowledge. `transportSecurity` is
    /// `.cleartext` because that is what this client did; it is not a reading
    /// of anything, and on a real client it would be just as much a claim.
    init(port: UInt16, traceID: String) {
        self.port = port
        recorder = TraceRecorder(
            traceID: traceID,
            producer: TraceProducer(
                name: "apex-local-transport-harness",
                version: "1.0.0",
                notes: ["Records one loopback HTTP scenario. Test target only; no shipped binary contains it."]
            ),
            declaredProvenance: .recorded
        )
    }

    private func now() -> Int64 { Int64(DispatchTime.now().uptimeNanoseconds - origin) }

    mutating func begin(scenario: String, contract: String) {
        recorder.beginScenario(
            id: scenario,
            title: scenario,
            contractID: contract,
            clocks: [ClockDeclaration(
                id: "monotonic",
                kind: .monotonic,
                epochDescription: "this client's start, an arbitrary origin"
            )],
            environment: ScenarioEnvironment(
                platform: "portable",
                deviceClass: "unspecified",
                buildMode: "debug",
                displayRefreshHz: nil,
                reducedMotionEnabled: nil
            )
        )
    }

    mutating func finish() -> InteractionTrace {
        recorder.finish(
            generatedAt: Date(timeIntervalSince1970: 0),
            limitations: [
                "Loopback only: 127.0.0.1 inside a container with no route out. No name was resolved and no handshake performed.",
                "Durations are intervals between two events this client recorded. They are not round-trip times and not comparable with a host-process measurement.",
            ]
        )
    }

    private func attributes(
        method: HTTPMethod? = nil,
        status: Int? = nil,
        endpoint: String? = nil,
        requestBytes: Int? = nil,
        responseBytes: Int? = nil,
        correlationID: String? = nil,
        streamOffset: Int64? = nil,
        redirectTo: String? = nil,
        redirectDepth: Int? = nil,
        queueDepth: Int? = nil,
        queueCapacity: Int? = nil,
        dropReason: QueueDropReason? = nil
    ) -> EventAttributes {
        var network = NetworkAttributes()
        network.method = method
        network.status = status
        network.endpoint = endpoint
        network.scheme = "http"
        network.transportSecurity = .cleartext
        network.correlationID = correlationID
        network.requestBytes = requestBytes
        network.responseBytes = responseBytes
        network.streamOffset = streamOffset
        if redirectTo != nil {
            network.redirectFromScheme = "http"
            network.redirectToScheme = "http"
            network.redirectCrossOrigin = false
            network.credentialForwarded = false
            network.redirectDepth = redirectDepth
        }
        network.queueDepth = queueDepth
        network.queueCapacity = queueCapacity
        network.queueDropReason = dropReason
        var all = EventAttributes()
        all.network = network
        return all
    }

    // MARK: One request

    /// Performs a request and records it. `deadline` is the client's own
    /// budget; `cancelAfter` makes the client abandon the request the way a
    /// user leaving a screen would.
    @discardableResult
    mutating func request(
        path: String,
        operation: String,
        attempt: Int = 1,
        deadline: TimeInterval? = nil,
        cancelAfter: TimeInterval? = nil,
        followRedirect: Bool = false,
        idempotencyKey: String? = nil,
        method: HTTPMethod = .get,
        statusFailure: FailureCategory? = nil
    ) -> RequestOutcome {
        if attempt == 1 {
            recorder.record(.operationStarted, at: now(), operationID: operation, generation: 1,
                            attempt: attempt, idempotencyKey: idempotencyKey)
        }

        guard let connection = try? connect() else {
            recorder.record(
                .operationFailed, at: now(), operationID: operation,
                failureReason: "the socket could not be opened", failureCategory: .unavailable, attempt: attempt
            )
            return .connectionDropped
        }
        defer { close(connection) }
        recorder.record(.connectionEstablished, at: now(), operationID: operation,
                        attributes: attributes(endpoint: path))

        let correlation = "\(operation)-\(attempt)"
        var head = "\(method.rawValue.uppercased()) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n"
        head += "X-Correlation-Id: \(correlation)\r\n"
        if let idempotencyKey { head += "Idempotency-Key: \(idempotencyKey)\r\n" }
        head += "\r\n"
        send(connection, head)
        recorder.record(
            .requestSent, at: now(), operationID: operation, attempt: attempt,
            deadlineNanoseconds: deadline.map { now() + Int64($0 * 1_000_000_000) },
            idempotencyKey: idempotencyKey,
            attributes: attributes(method: method, endpoint: path, requestBytes: head.utf8.count, correlationID: correlation)
        )

        // One budget covers both cases: whichever of the two fires first is the
        // one the client acts on, which is what a real client does too.
        let budget = [deadline, cancelAfter].compactMap { $0 }.min()
        let read = receive(connection, within: budget)

        if read.timedOut {
            if cancelAfter != nil, deadline == nil || cancelAfter! <= deadline! {
                recorder.record(.operationCancelled, at: now(), operationID: operation,
                                failureReason: "the caller abandoned the request", attempt: attempt)
                recorder.record(.connectionClosed, at: now(), operationID: operation,
                                attributes: attributes(endpoint: path))
                return .cancelled
            }
            recorder.record(
                .operationTimedOut, at: now(), operationID: operation,
                failureReason: "no response within the client's deadline",
                failureCategory: .timeout, attempt: attempt
            )
            recorder.record(.connectionClosed, at: now(), operationID: operation,
                            attributes: attributes(endpoint: path))
            return .timedOut
        }

        guard let response = HTTPResponse(raw: read.text) else {
            recorder.record(
                .streamInterrupted, at: now(), operationID: operation,
                failureReason: "the connection closed before a response head arrived", failureCategory: .interrupted
            )
            recorder.record(
                .operationFailed, at: now(), operationID: operation,
                failureReason: "no response", failureCategory: .unavailable, attempt: attempt
            )
            return .connectionDropped
        }

        recorder.record(
            .responseReceived, at: now(), operationID: operation, attempt: attempt,
            attributes: attributes(
                method: method, status: response.status, endpoint: path,
                responseBytes: response.body.utf8.count, correlationID: correlation
            )
        )

        if response.status == 302, let location = response.location {
            recorder.record(
                .redirectFollowed, at: now(), operationID: operation, attempt: attempt,
                attributes: attributes(method: .get, endpoint: location, redirectTo: location, redirectDepth: 1)
            )
            recorder.record(.connectionClosed, at: now(), operationID: operation,
                            attributes: attributes(endpoint: path))
            if followRedirect {
                // Deliberately the same attempt number. A request that follows
                // a redirect is a continuation, not a second try, and recording
                // it as attempt 2 is what made every redirect-following client
                // violate http.retry-after-non-retryable-status in Round 11.
                return request(path: location, operation: operation, attempt: attempt, deadline: deadline)
            }
            return .completed(status: 302, bytes: 0)
        }

        if let declared = response.declaredLength, response.body.utf8.count < declared {
            recorder.record(
                .streamInterrupted, at: now(), operationID: operation,
                failureReason: "the body was shorter than Content-Length declared", failureCategory: .interrupted,
                attributes: attributes(streamOffset: Int64(response.body.utf8.count))
            )
            recorder.record(
                .operationFailed, at: now(), operationID: operation,
                failureReason: "partial response", failureCategory: .interrupted, attempt: attempt
            )
            return .truncated(received: response.body.utf8.count, declared: declared)
        }

        if response.status >= 400 {
            recorder.record(
                .operationFailed, at: now(), operationID: operation,
                failureReason: "the server answered \(response.status)",
                failureCategory: statusFailure ?? .unknown, attempt: attempt
            )
            recorder.record(.connectionClosed, at: now(), operationID: operation,
                            attributes: attributes(endpoint: path))
            return .completed(status: response.status, bytes: response.body.utf8.count)
        }
        recorder.record(.operationCompleted, at: now(), operationID: operation, attempt: attempt)
        recorder.record(.connectionClosed, at: now(), operationID: operation,
                        attributes: attributes(endpoint: path))
        return .completed(status: response.status, bytes: response.body.utf8.count)
    }

    /// Records a retry of `operation`. The failure it follows was recorded by
    /// the request that failed, so this emits only the retry: a producer that
    /// writes its own `operation.failed` here would record the failure twice
    /// and trip terminal reentry.
    mutating func retry(operation: String, attempt: Int, idempotencyKey: String? = nil) {
        recorder.record(.operationRetried, at: now(), operationID: operation,
                        attempt: attempt, idempotencyKey: idempotencyKey)
    }

    /// Records a retry and then nothing: the operation spent an attempt and
    /// reached no terminal event, which is what an exhausted budget with a
    /// silent outcome looks like.
    mutating func recordRetryWithoutTerminal(operation: String, attempt: Int, idempotencyKey: String? = nil) {
        recorder.record(.operationRetried, at: now(), operationID: operation,
                        attempt: attempt, idempotencyKey: idempotencyKey)
    }

    /// Records a commit of `record`. Used to drive duplicate-commit scenarios
    /// where the same logical write settles twice.
    mutating func commit(record: String, key: String?) {
        recorder.record(.persistenceBegan, at: now(), recordID: record, idempotencyKey: key)
        recorder.record(.persistenceCommitted, at: now(), recordID: record, idempotencyKey: key)
    }

    /// Records a message delivered at `offset`, whatever the previous one was.
    /// Lets a test drive an offset that goes backwards over real traffic.
    mutating func deliver(operation: String, offset: Int64) {
        recorder.record(
            .streamMessage, at: now(), operationID: operation, resourceID: operation,
            attributes: attributes(streamOffset: offset)
        )
    }

    // MARK: A stream

    /// Reads newline-delimited messages, recording an offset per message, and
    /// records the interruption when the server stops early.
    @discardableResult
    mutating func stream(
        path: String,
        operation: String,
        expected: Int
    ) -> (delivered: Int, interrupted: Bool) {
        recorder.record(.operationStarted, at: now(), operationID: operation, generation: 1, attempt: 1)
        guard let connection = try? connect() else { return (0, true) }
        defer { close(connection) }

        send(connection, "GET \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
        recorder.record(
            .requestSent, at: now(), operationID: operation, attempt: 1,
            attributes: attributes(method: .get, endpoint: path, correlationID: operation)
        )
        recorder.record(.streamOpened, at: now(), operationID: operation, resourceID: operation,
                        attributes: attributes(endpoint: path, streamOffset: 0))

        let read = receive(connection, within: 5)
        // Split on the newline BYTE, not the Character. In Swift "\r\n" is one
        // extended grapheme cluster, so splitting a String on "\n" skips every
        // CRLF in the chunk framing and finds no messages at all — which is
        // what this did until a dump of the bytes showed three had arrived.
        let delivered = Array(read.text.utf8)
            .split(separator: UInt8(ascii: "\n"))
            .map { String(decoding: $0.filter { $0 != UInt8(ascii: "\r") }, as: UTF8.self) }
            .filter { $0.hasPrefix("msg-") }

        var offset: Int64 = 0
        for message in delivered {
            offset += Int64(message.utf8.count)
            recorder.record(
                .streamMessage, at: now(), operationID: operation, resourceID: operation,
                attributes: attributes(streamOffset: offset)
            )
        }

        let interrupted = delivered.count < expected
        if interrupted {
            recorder.record(
                .streamInterrupted, at: now(), operationID: operation, resourceID: operation,
                failureReason: "the server closed the stream after \(delivered.count) of \(expected) messages",
                failureCategory: .interrupted,
                attributes: attributes(streamOffset: offset)
            )
        } else {
            recorder.record(.streamClosed, at: now(), operationID: operation, resourceID: operation,
                            attributes: attributes(streamOffset: offset))
            recorder.record(.operationCompleted, at: now(), operationID: operation, attempt: 1)
        }
        return (delivered.count, interrupted)
    }

    /// Reconnects and records nothing further: the stream neither resumed nor
    /// closed. A trace that stops here has not said how the stream finished,
    /// which is the case `requireTerminalEvent` exists for — `stream.interrupted`
    /// as the genuinely last event is an ending and correctly passes.
    mutating func reconnectAndStop(operation: String) {
        recorder.record(.streamReconnected, at: now(), operationID: operation, resourceID: operation,
                        attributes: attributes(streamOffset: 0))
    }

    /// Records a reconnection that resumes at the high-water mark. Resuming
    /// *at* the last offset delivered redelivers nothing; resuming behind it
    /// does, which is the distinction Round 11 got wrong in the other
    /// direction.
    mutating func reconnectAndResume(operation: String, atOffset offset: Int64) {
        recorder.record(.streamReconnected, at: now(), operationID: operation, resourceID: operation,
                        attributes: attributes(streamOffset: offset))
        recorder.record(
            .streamResumed, at: now(), operationID: operation, resourceID: operation,
            attributes: attributes(streamOffset: offset)
        )
        recorder.record(.streamClosed, at: now(), operationID: operation, resourceID: operation,
                        attributes: attributes(streamOffset: offset))
        recorder.record(.operationCompleted, at: now(), operationID: operation, attempt: 1)
    }

    // MARK: Backpressure

    /// A bounded outbox. No socket is involved: backpressure is what the client
    /// does when it cannot send, and the events that matter are the enqueue
    /// that names a capacity and the drop that names a reason.
    mutating func enqueue(_ count: Int, capacity: Int, operation: String) -> Int {
        var depth = 0
        var dropped = 0
        for index in 0..<count {
            if depth >= capacity {
                dropped += 1
                recorder.record(
                    .queueDropped, at: now(), operationID: "\(operation).\(index)", resourceID: operation,
                    attributes: attributes(queueDepth: depth, queueCapacity: capacity, dropReason: .capacity)
                )
                continue
            }
            depth += 1
            recorder.record(
                .queueEnqueued, at: now(), operationID: "\(operation).\(index)", resourceID: operation,
                attributes: attributes(queueDepth: depth, queueCapacity: capacity)
            )
        }
        recorder.record(.queueFlushed, at: now(), resourceID: operation,
                        attributes: attributes(queueDepth: 0, queueCapacity: capacity))
        return dropped
    }

    // MARK: Socket plumbing

    private func connect() throws -> Int32 {
        let descriptor = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard descriptor >= 0 else { throw TransportError.socket(errno) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        let joined = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Glibc.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard joined == 0 else {
            close(descriptor)
            throw TransportError.connect(errno)
        }
        return descriptor
    }

    private func send(_ connection: Int32, _ text: String) {
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let sent = bytes[offset...].withUnsafeBufferPointer { Glibc.write(connection, $0.baseAddress, $0.count) }
            guard sent > 0 else { return }
            offset += sent
        }
    }

    /// Reads until the peer closes or `budget` elapses. `timedOut` is true only
    /// when the budget expired with nothing further arriving, so a server that
    /// closes cleanly is never reported as a timeout.
    private func receive(_ connection: Int32, within budget: TimeInterval?) -> (text: String, timedOut: Bool) {
        var seconds = Int(budget ?? 5)
        var microseconds = Int32(((budget ?? 5) - Double(seconds)) * 1_000_000)
        if seconds == 0, microseconds == 0 { microseconds = 1000 }
        var timeout = timeval(tv_sec: seconds, tv_usec: __suseconds_t(microseconds))
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        seconds = 0

        var collected = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var timedOut = false
        while collected.count < 1_000_000 {
            let got = buffer.withUnsafeMutableBufferPointer { Glibc.read(connection, $0.baseAddress, $0.count) }
            if got > 0 {
                collected.append(contentsOf: buffer[0..<got])
                continue
            }
            if got == 0 { break }
            timedOut = errno == EAGAIN || errno == EWOULDBLOCK
            break
        }
        return (String(decoding: collected, as: UTF8.self), timedOut && collected.isEmpty)
    }
}

/// Enough of a response to tell the tests apart. Not a general parser, and not
/// used by anything that ships.
struct HTTPResponse {
    let status: Int
    let body: String
    let declaredLength: Int?
    let location: String?

    init?(raw: String) {
        guard let separator = raw.range(of: "\r\n\r\n") else { return nil }
        let head = String(raw[raw.startIndex..<separator.lowerBound])
        let lines = head.split(separator: "\r\n", omittingEmptySubsequences: true).map(String.init)
        guard let statusLine = lines.first else { return nil }
        let fields = statusLine.split(separator: " ")
        guard fields.count >= 2, let code = Int(fields[1]) else { return nil }
        status = code
        body = String(raw[separator.upperBound...])
        declaredLength = lines
            .first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) }
        location = lines
            .first { $0.lowercased().hasPrefix("location:") }
            .map { String($0.split(separator: ":", maxSplits: 1)[1]).trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: - The tests

/// Serialized: each test binds a port and runs a server thread, and this host
/// has two cores.
@Suite("Local transport, instrumented for real", .serialized)
struct LocalTransportTests {
    /// Verifies one scenario against a contract, the same way `apex experience
    /// validate` does.
    private func verify(_ trace: InteractionTrace, _ contract: ScenarioContract) throws -> ScenarioVerification {
        let scenario = try #require(trace.scenarios.first)
        return LifecycleVerifier.verify(
            scenario: scenario,
            contract: contract,
            limits: .default,
            declaredProvenance: trace.declaredProvenance
        )
    }

    private func contract(
        id: String,
        http: HTTPSemanticsPolicy = HTTPSemanticsPolicy(),
        timeout: TimeoutBudgetPolicy = TimeoutBudgetPolicy(),
        stream: StreamPolicy = StreamPolicy(),
        queue: OfflineQueuePolicy = OfflineQueuePolicy(),
        transport: TransportSecurityPolicy = TransportSecurityPolicy()
    ) -> ScenarioContract {
        ScenarioContract(
            id: id,
            description: id,
            scenarios: [IdentityPattern(id)],
            network: NetworkPolicy(
                http: http,
                timeouts: timeout,
                streams: stream,
                queue: queue,
                security: transport
            )
        )
    }

    // MARK: A clean request

    @Test("A complete request over a real socket validates, and the declared invariants decide on it")
    func cleanRequestValidates() throws {
        let server = try LoopbackServer(script: [.respond(status: 200, body: "hello")])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-clean")
        client.begin(scenario: "transport.clean", contract: "transport.clean")
        let outcome = client.request(path: "/v1/items", operation: "items.fetch", deadline: 5)
        let trace = client.finish()

        #expect(server.serverFailures.isEmpty, "\(server.serverFailures)")
        #expect(server.waitForConnections(1) == 1, "the server must actually have served the request")
        guard case let .completed(status, bytes) = outcome else {
            Issue.record("expected a completed request, got \(outcome)")
            return
        }
        #expect(status == 200)
        #expect(bytes == 5)

        // The trace is structurally valid before any invariant is asked.
        let defects = TraceValidator.validate(trace, limits: TraceLimits.default)
        #expect(defects.isEmpty, "\(defects.map(\.code))")

        let verification = try verify(
            trace,
            contract(
                id: "transport.clean",
                http: HTTPSemanticsPolicy(requireCorrelationID: true, allowedMethods: [.get]),
                transport: TransportSecurityPolicy()
            )
        )
        #expect(verification.violations.isEmpty, "\(verification.violations.map(\.invariantID))")
        #expect(verification.evaluatedInvariants.isEmpty == false, "Evaluated: 0 would be no evidence at all")
    }

    // MARK: Deadlines

    @Test("A server that answers after the client's deadline produces a recorded timeout, not a silent wait")
    func deadlineIsRecorded() throws {
        let server = try LoopbackServer(script: [.delay(seconds: 2.0, status: 200)])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-deadline")
        client.begin(scenario: "transport.deadline", contract: "transport.deadline")
        let outcome = client.request(path: "/v1/slow", operation: "slow.fetch", deadline: 0.25)
        let trace = client.finish()

        #expect(outcome == .timedOut)
        let kinds = trace.scenarios.flatMap(\.events).map(\.kind)
        #expect(kinds.contains(.operationTimedOut), "\(kinds.map(\.rawValue))")
        #expect(kinds.contains(.operationCompleted) == false, "a timed-out operation never completed")

        // The budget the owner declares is what decides. 100 ms is below what
        // the client waited, so the violation is expected; this is the one
        // assertion in the file where a real elapsed duration reaches an
        // invariant.
        let verification = try verify(
            trace,
            contract(
                id: "transport.deadline",
                timeout: TimeoutBudgetPolicy(totalBudgetNanoseconds: 100_000_000)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "timeout.budget-exceeded" },
                "\(verification.violations.map(\.invariantID))")
    }

    @Test("The same trace against a budget it fits inside has no violation, so the budget is what decided")
    func deadlineBudgetIsWhatDecides() throws {
        let server = try LoopbackServer(script: [.delay(seconds: 2.0, status: 200)])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-deadline-ok")
        client.begin(scenario: "transport.deadline", contract: "transport.deadline")
        client.request(path: "/v1/slow", operation: "slow.fetch", deadline: 0.25)
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(id: "transport.deadline", timeout: TimeoutBudgetPolicy(totalBudgetNanoseconds: 60_000_000_000))
        )
        #expect(verification.violations.contains { $0.invariantID == "timeout.budget-exceeded" } == false,
                "\(verification.violations.map(\.invariantID))")
    }

    // MARK: Cancellation

    @Test("A cancelled request records its cancellation, and a response arriving afterwards would be a violation")
    func cancellationIsRecorded() throws {
        let server = try LoopbackServer(script: [.delay(seconds: 2.0, status: 200)])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-cancel")
        client.begin(scenario: "transport.cancel", contract: "transport.cancel")
        let outcome = client.request(path: "/v1/slow", operation: "slow.fetch", cancelAfter: 0.25)
        let trace = client.finish()

        #expect(outcome == .cancelled)
        let kinds = trace.scenarios.flatMap(\.events).map(\.kind)
        #expect(kinds.contains(.operationCancelled))
        #expect(kinds.last == .connectionClosed, "the client closed the socket it abandoned")

        let verification = try verify(
            trace,
            contract(
                id: "transport.cancel",
                timeout: TimeoutBudgetPolicy(requireCancellationPropagation: true)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "timeout.response-after-cancellation" } == false,
                "nothing arrived after the cancellation, so this must not fire: \(verification.violations.map(\.invariantID))")
    }

    // MARK: Redirects

    @Test("Following a redirect over a real socket is a continuation, and no retry invariant fires")
    func redirectIsNotARetry() throws {
        let server = try LoopbackServer(script: [
            .redirect(to: "/v2/items"),
            .respond(status: 200, body: "moved-and-served"),
        ])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-redirect")
        client.begin(scenario: "transport.redirect", contract: "transport.redirect")
        let outcome = client.request(path: "/v1/items", operation: "items.fetch", deadline: 5, followRedirect: true)
        let trace = client.finish()

        #expect(server.waitForConnections(2) == 2, "the redirect was followed over a second connection")
        #expect(outcome == .completed(status: 200, bytes: 16))

        let kinds = trace.scenarios.flatMap(\.events).map(\.kind)
        #expect(kinds.contains(.redirectFollowed))

        // The Round 11 false positive, now driven by real traffic: a 302
        // followed by the request that follows it must not read as a retry of
        // a non-retryable status.
        let verification = try verify(
            trace,
            contract(
                id: "transport.redirect",
                http: HTTPSemanticsPolicy(retryableStatuses: [.serverError], requireCorrelationID: true),
                transport: TransportSecurityPolicy(maximumRedirects: 3)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "http.retry-after-non-retryable-status" } == false,
                "\(verification.violations.map(\.invariantID))")
        #expect(verification.violations.contains { $0.invariantID == "transport.redirect-chain-above-policy" } == false,
                "\(verification.violations.map(\.invariantID))")
    }

    // MARK: Partial responses and dropped connections

    @Test("A body shorter than Content-Length is recorded as an interruption, not as a completed request")
    func partialResponseIsNotACompletion() throws {
        let server = try LoopbackServer(script: [.truncate(declared: 64, body: "only-this-much")])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-partial")
        client.begin(scenario: "transport.partial", contract: "transport.partial")
        let outcome = client.request(path: "/v1/big", operation: "big.fetch", deadline: 5)
        let trace = client.finish()

        #expect(outcome == .truncated(received: 14, declared: 64))
        let kinds = trace.scenarios.flatMap(\.events).map(\.kind)
        #expect(kinds.contains(.streamInterrupted))
        #expect(kinds.contains(.operationFailed))
        #expect(kinds.contains(.operationCompleted) == false, "a truncated body is not a completion")
    }

    @Test("A connection closed before any response head is a dropped connection, with a terminal event recorded")
    func droppedConnectionIsTerminal() throws {
        let server = try LoopbackServer(script: [.dropWithoutResponding])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-drop")
        client.begin(scenario: "transport.drop", contract: "transport.drop")
        let outcome = client.request(path: "/v1/items", operation: "items.fetch", deadline: 5)
        let trace = client.finish()

        #expect(outcome == .connectionDropped)
        let events = trace.scenarios.flatMap(\.events)
        #expect(events.map(\.kind).contains(.operationFailed))
        #expect(events.last?.kind == .operationFailed, "the last recorded event is terminal, which stream.interrupted is not")
    }

    // MARK: Streams, reconnection and resumption

    @Test("A stream dropped mid-delivery, reconnected and resumed at the high-water mark satisfies its contract")
    func streamResumptionAtHighWaterMark() throws {
        let messages = (1...6).map { "msg-\($0)" }
        let server = try LoopbackServer(script: [.messages(messages, dropAfter: 3)])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-stream")
        client.begin(scenario: "transport.stream", contract: "transport.stream")
        let result = client.stream(path: "/v1/live", operation: "live.subscribe", expected: messages.count)
        #expect(result.interrupted, "the server closed after \(result.delivered) messages")
        #expect(result.delivered > 0, "some messages arrived before the drop")

        let highWater = Int64(result.delivered * "msg-1".utf8.count)
        client.reconnectAndResume(operation: "live.subscribe", atOffset: highWater)
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(
                id: "transport.stream",
                stream: StreamPolicy(
                    requireResumptionAfterReconnect: true,
                    requireMonotonicOffsets: true,
                    requireTerminalEvent: true
                )
            )
        )
        // Resuming AT the high-water mark redelivers nothing. The Round 11
        // defect reported it as an offset regression, which made every correct
        // resumption a violation.
        #expect(verification.violations.contains { $0.invariantID == "stream.offset-regression" } == false,
                "\(verification.violations.map(\.invariantID))")
        #expect(verification.violations.contains { $0.invariantID == "stream.resumption-missing" } == false,
                "\(verification.violations.map(\.invariantID))")
        #expect(verification.violations.contains { $0.invariantID == "stream.terminal-missing" } == false,
                "\(verification.violations.map(\.invariantID))")
    }

    @Test("A real drop whose reconnection answers nothing is reported, so the clean case above was not vacuous")
    func streamReconnectionWithoutResumptionIsAViolation() throws {
        let messages = (1...6).map { "msg-\($0)" }
        let server = try LoopbackServer(script: [.messages(messages, dropAfter: 2)])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-stream-abandoned")
        client.begin(scenario: "transport.stream", contract: "transport.stream")
        let result = client.stream(path: "/v1/live", operation: "live.subscribe", expected: messages.count)
        #expect(result.interrupted)
        // Reconnects and stops. An interruption that is genuinely the end of
        // the stream is an ending and passes; a reconnection with nothing
        // after it is the hole Round 11 closed.
        client.reconnectAndStop(operation: "live.subscribe")
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(
                id: "transport.stream",
                stream: StreamPolicy(
                    requireResumptionAfterReconnect: true,
                    requireMonotonicOffsets: true,
                    requireTerminalEvent: true
                )
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "stream.terminal-missing" },
                "the last event is stream.reconnected, which is not an ending: \(verification.violations.map(\.invariantID))")
        #expect(verification.violations.contains { $0.invariantID == "stream.resumption-missing" },
                "the reconnection delivered nothing and resumed nothing: \(verification.violations.map(\.invariantID))")
    }

    @Test("An interruption that is genuinely the last event is an ending, not a missing terminal")
    func interruptionAsLastEventIsTerminal() throws {
        let messages = (1...6).map { "msg-\($0)" }
        let server = try LoopbackServer(script: [.messages(messages, dropAfter: 2)])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-stream-ended")
        client.begin(scenario: "transport.stream", contract: "transport.stream")
        client.stream(path: "/v1/live", operation: "live.subscribe", expected: messages.count)
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(id: "transport.stream", stream: StreamPolicy(requireTerminalEvent: true))
        )
        #expect(verification.violations.contains { $0.invariantID == "stream.terminal-missing" } == false,
                "stream.interrupted is in isStreamTerminal, and a stream that dropped and stopped did say how it ended")
        #expect(verification.evaluatedInvariants.contains("stream.terminal-missing"),
                "and it was evaluated rather than skipped, so this is a pass and not a silence")
    }

    // MARK: Backpressure

    @Test("A bounded outbox drops with a reason and a capacity, and the overflow is accounted for")
    func backpressureIsAccounted() throws {
        var client = InstrumentedTransportClient(port: 1, traceID: "transport-backpressure")
        client.begin(scenario: "transport.queue", contract: "transport.queue")
        let dropped = client.enqueue(10, capacity: 4, operation: "outbox")
        let trace = client.finish()

        #expect(dropped == 6)

        let verification = try verify(
            trace,
            contract(
                id: "transport.queue",
                queue: OfflineQueuePolicy(requireBoundedQueue: true, requireDropReason: true)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "queue.drop-reason-missing" } == false,
                "every drop named .capacity: \(verification.violations.map(\.invariantID))")
        #expect(verification.violations.contains { $0.invariantID == "queue.overflow-unaccounted" } == false,
                "\(verification.violations.map(\.invariantID))")
    }

    // MARK: The harness itself

    @Test("The server really is bound and really serves, so a passing test above cannot be a client talking to nothing")
    func harnessActuallyServes() throws {
        let server = try LoopbackServer(script: [.respond(status: 204, body: "")])
        #expect(server.port > 0, "the kernel assigned an ephemeral port")
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "transport-harness")
        client.begin(scenario: "harness", contract: "harness")
        let outcome = client.request(path: "/", operation: "probe", deadline: 5)
        #expect(outcome == .completed(status: 204, bytes: 0))
        #expect(server.waitForConnections(1) == 1)
        #expect(server.serverFailures.isEmpty, "\(server.serverFailures)")
    }

    @Test("A client pointed at a port nobody is listening on fails rather than reporting success")
    func unservedPortFails() throws {
        // Bound and immediately closed, so the port is almost certainly free
        // and certainly not being served. Guessing a number would be the flake.
        let vacated = try LoopbackServer(script: [])
        let port = vacated.port
        vacated.stop()

        var client = InstrumentedTransportClient(port: port, traceID: "transport-unserved")
        client.begin(scenario: "unserved", contract: "unserved")
        let outcome = client.request(path: "/", operation: "probe", deadline: 1)
        let trace = client.finish()

        #expect(outcome == .connectionDropped)
        #expect(trace.scenarios.flatMap(\.events).map(\.kind).contains(.operationFailed))
    }
}


/// Bounded distributed-correctness scenarios over the same real transport.
///
/// Five properties a distributed client is asked about, driven over a socket
/// rather than over a hand-built trace: duplicate delivery, idempotency,
/// ordering, conflict handling and partition recovery.
///
/// **None of these establishes a distributed guarantee.** Not linearizability,
/// not exactly-once delivery, not partition tolerance. There is one server, one
/// client, one machine and no clock skew. What each one establishes is that the
/// events a client recorded while really doing the thing reach the invariant
/// the owner declared, and that the invariant decides the way the contract
/// says. Whether a server honours an idempotency key is the server's behaviour,
/// which APEX never saw and this test does not test.
@Suite("Distributed correctness, bounded and real", .serialized)
struct DistributedCorrectnessTests {
    private func verify(_ trace: InteractionTrace, _ contract: ScenarioContract) throws -> ScenarioVerification {
        let scenario = try #require(trace.scenarios.first)
        return LifecycleVerifier.verify(
            scenario: scenario,
            contract: contract,
            limits: .default,
            declaredProvenance: trace.declaredProvenance
        )
    }

    private func contract(
        id: String,
        retry: RetryPolicy = RetryPolicy(),
        http: HTTPSemanticsPolicy = HTTPSemanticsPolicy(),
        stream: StreamPolicy = StreamPolicy(),
        records: [PersistenceContract] = []
    ) -> ScenarioContract {
        ScenarioContract(
            id: id,
            description: id,
            scenarios: [IdentityPattern(id)],
            operations: [OperationContract(operations: IdentityPattern("*"), retry: retry)],
            records: records,
            network: NetworkPolicy(http: http, streams: stream)
        )
    }

    // MARK: Idempotency

    @Test("A retried unsafe method carrying the same key over real traffic satisfies the contract")
    func keyedRetryIsSatisfied() throws {
        let server = try LoopbackServer(script: [
            .respond(status: 503, body: "try-again"),
            .respond(status: 201, body: "created"),
        ])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "dist-keyed")
        client.begin(scenario: "dist.keyed", contract: "dist.keyed")
        let key = "charge-7f3a"
        client.request(path: "/v1/charges", operation: "charge.create", attempt: 1,
                       deadline: 5, idempotencyKey: key, method: .post, statusFailure: .unavailable)
        client.retry(operation: "charge.create", attempt: 2, idempotencyKey: key)
        client.request(path: "/v1/charges", operation: "charge.create", attempt: 2,
                       deadline: 5, idempotencyKey: key, method: .post)
        let trace = client.finish()

        #expect(server.waitForConnections(2) == 2)

        let verification = try verify(
            trace,
            contract(
                id: "dist.keyed",
                retry: RetryPolicy(maximumAttempts: 3, retryableFailures: [.unavailable], requireIdempotencyKey: true),
                http: HTTPSemanticsPolicy(requireIdempotencyKeyForUnsafeMethods: true, retryableStatuses: [.serverError])
            )
        )
        #expect(verification.violations.isEmpty, "\(verification.violations.map(\.invariantID))")
        #expect(verification.evaluatedInvariants.contains("reliability.idempotency-key-missing"),
                "evaluated and held, rather than never asked")
    }

    @Test("The same traffic with no key is reported, so the keyed case was not a silence")
    func unkeyedRetryIsAViolation() throws {
        let server = try LoopbackServer(script: [
            .respond(status: 503, body: "try-again"),
            .respond(status: 201, body: "created"),
        ])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "dist-unkeyed")
        client.begin(scenario: "dist.keyed", contract: "dist.keyed")
        client.request(path: "/v1/charges", operation: "charge.create", attempt: 1, deadline: 5,
                       method: .post, statusFailure: .unavailable)
        client.retry(operation: "charge.create", attempt: 2)
        client.request(path: "/v1/charges", operation: "charge.create", attempt: 2, deadline: 5, method: .post)
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(
                id: "dist.keyed",
                retry: RetryPolicy(maximumAttempts: 3, retryableFailures: [.unavailable], requireIdempotencyKey: true),
                http: HTTPSemanticsPolicy(requireIdempotencyKeyForUnsafeMethods: true)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "reliability.idempotency-key-missing" },
                "\(verification.violations.map(\.invariantID))")
        #expect(verification.violations.contains { $0.invariantID == "http.unsafe-method-retried-unkeyed" },
                "a retried POST with no key is the critical one: \(verification.violations.map(\.invariantID))")
    }

    // MARK: Duplicate delivery

    @Test("One logical write that settles twice under one key is a duplicate commit")
    func duplicateCommitIsReported() throws {
        let server = try LoopbackServer(script: [.respond(status: 200, body: "ok")])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "dist-duplicate")
        client.begin(scenario: "dist.duplicate", contract: "dist.duplicate")
        client.request(path: "/v1/sync", operation: "sync.push", deadline: 5, idempotencyKey: "rec-1", method: .put)
        // The server acknowledged once; the client committed twice. Exactly the
        // shape a duplicate delivery leaves behind.
        client.commit(record: "activity-1", key: "rec-1")
        client.commit(record: "activity-1", key: "rec-1")
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(
                id: "dist.duplicate",
                records: [PersistenceContract(records: IdentityPattern("activity-*"), forbidDuplicateCommits: true)]
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "persistence.duplicate-commit" },
                "\(verification.violations.map(\.invariantID))")
    }

    @Test("The same write settling once under the same contract holds")
    func singleCommitHolds() throws {
        var client = InstrumentedTransportClient(port: 1, traceID: "dist-single")
        client.begin(scenario: "dist.duplicate", contract: "dist.duplicate")
        client.commit(record: "activity-1", key: "rec-1")
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(
                id: "dist.duplicate",
                records: [PersistenceContract(records: IdentityPattern("activity-*"), forbidDuplicateCommits: true)]
            )
        )
        #expect(verification.violations.isEmpty, "\(verification.violations.map(\.invariantID))")
        #expect(verification.evaluatedInvariants.contains("persistence.duplicate-commit"))
    }

    // MARK: Ordering

    @Test("An offset that goes backwards over real traffic is an ordering violation")
    func offsetRegressionIsReported() throws {
        let messages = (1...4).map { "msg-\($0)" }
        let server = try LoopbackServer(script: [.messages(messages, dropAfter: nil)])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "dist-order")
        client.begin(scenario: "dist.order", contract: "dist.order")
        let result = client.stream(path: "/v1/live", operation: "live.subscribe", expected: messages.count)
        #expect(result.delivered == messages.count, "all four arrived before the ordering fault was injected")
        // Redelivery behind the high-water mark: the one case that actually
        // repeats data, as distinct from resuming at it.
        client.deliver(operation: "live.subscribe", offset: 5)
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(id: "dist.order", stream: StreamPolicy(requireMonotonicOffsets: true))
        )
        #expect(verification.violations.contains { $0.invariantID == "stream.offset-regression" },
                "\(verification.violations.map(\.invariantID))")
    }

    // MARK: Conflict handling

    @Test("A retry after a conflict the contract did not make retryable is reported")
    func conflictRetryIsReported() throws {
        let server = try LoopbackServer(script: [
            .respond(status: 409, body: "conflict"),
            .respond(status: 200, body: "ok"),
        ])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "dist-conflict")
        client.begin(scenario: "dist.conflict", contract: "dist.conflict")
        client.request(path: "/v1/doc", operation: "doc.save", attempt: 1, deadline: 5,
                       idempotencyKey: "doc-1", method: .put, statusFailure: .conflict)
        client.retry(operation: "doc.save", attempt: 2, idempotencyKey: "doc-1")
        client.request(path: "/v1/doc", operation: "doc.save", attempt: 2, deadline: 5,
                       idempotencyKey: "doc-1", method: .put)
        let trace = client.finish()

        // A conflict is retryable on a collaborative document and not on a
        // payment, which is why the contract decides and FailureCategory's own
        // advisory property never does. This contract says it is not.
        let verification = try verify(
            trace,
            contract(
                id: "dist.conflict",
                retry: RetryPolicy(maximumAttempts: 3, retryableFailures: [.unavailable], requireIdempotencyKey: true),
                http: HTTPSemanticsPolicy(requireIdempotencyKeyForUnsafeMethods: true)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "reliability.retry-after-non-retryable-failure" },
                "\(verification.violations.map(\.invariantID))")
    }

    @Test("The identical traffic under a contract that declares conflict retryable holds")
    func conflictRetryIsAllowedWhenDeclared() throws {
        let server = try LoopbackServer(script: [
            .respond(status: 409, body: "conflict"),
            .respond(status: 200, body: "ok"),
        ])
        server.start()
        defer { server.stop() }

        var client = InstrumentedTransportClient(port: server.port, traceID: "dist-conflict-ok")
        client.begin(scenario: "dist.conflict", contract: "dist.conflict")
        client.request(path: "/v1/doc", operation: "doc.save", attempt: 1, deadline: 5,
                       idempotencyKey: "doc-1", method: .put, statusFailure: .conflict)
        client.retry(operation: "doc.save", attempt: 2, idempotencyKey: "doc-1")
        client.request(path: "/v1/doc", operation: "doc.save", attempt: 2, deadline: 5,
                       idempotencyKey: "doc-1", method: .put)
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(
                id: "dist.conflict",
                retry: RetryPolicy(maximumAttempts: 3, retryableFailures: [.conflict], requireIdempotencyKey: true),
                http: HTTPSemanticsPolicy(requireIdempotencyKeyForUnsafeMethods: true)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "reliability.retry-after-non-retryable-failure" } == false,
                "the contract is what decided, not the category: \(verification.violations.map(\.invariantID))")
    }

    // MARK: Partition recovery

    @Test("A real connection refusal, then a listener, then a successful retry: nothing exhausted silently")
    func partitionRecovers() throws {
        // The partition: a bound-then-closed port, so connect() really is
        // refused. Guessing a free port number would be the flake.
        let vacated = try LoopbackServer(script: [])
        let deadPort = vacated.port
        vacated.stop()

        var client = InstrumentedTransportClient(port: deadPort, traceID: "dist-partition")
        client.begin(scenario: "dist.partition", contract: "dist.partition")
        let refused = client.request(path: "/v1/sync", operation: "sync.push", attempt: 1,
                                     deadline: 1, idempotencyKey: "sync-1", method: .put)
        #expect(refused == .connectionDropped, "the port really refused the connection")

        // The partition heals. A new server, a new port, the same operation and
        // the same key: a second attempt, not a second operation.
        let healed = try LoopbackServer(script: [.respond(status: 200, body: "ok")])
        healed.start()
        defer { healed.stop() }
        var reconnected = InstrumentedTransportClient(port: healed.port, traceID: "dist-partition")
        reconnected.begin(scenario: "dist.partition", contract: "dist.partition")
        reconnected.retry(operation: "sync.push", attempt: 2, idempotencyKey: "sync-1")
        let recovered = reconnected.request(path: "/v1/sync", operation: "sync.push", attempt: 2,
                                            deadline: 5, idempotencyKey: "sync-1", method: .put)
        let trace = reconnected.finish()

        #expect(recovered == .completed(status: 200, bytes: 2))
        #expect(healed.waitForConnections(1) == 1)

        let verification = try verify(
            trace,
            contract(
                id: "dist.partition",
                retry: RetryPolicy(maximumAttempts: 3, retryableFailures: [.unavailable], requireIdempotencyKey: true),
                http: HTTPSemanticsPolicy(requireIdempotencyKeyForUnsafeMethods: true)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "reliability.retry-exhausted-silently" } == false,
                "the retry reached a terminal event: \(verification.violations.map(\.invariantID))")
        #expect(verification.violations.isEmpty, "\(verification.violations.map(\.invariantID))")
    }

    @Test("A partition that never heals, with the budget spent and nothing said, is reported")
    func partitionExhaustedSilentlyIsReported() throws {
        let vacated = try LoopbackServer(script: [])
        let deadPort = vacated.port
        vacated.stop()

        var client = InstrumentedTransportClient(port: deadPort, traceID: "dist-partition-lost")
        client.begin(scenario: "dist.partition", contract: "dist.partition")
        client.request(path: "/v1/sync", operation: "sync.push", attempt: 1, deadline: 1,
                       idempotencyKey: "sync-1", method: .put)
        client.recordRetryWithoutTerminal(operation: "sync.push", attempt: 2, idempotencyKey: "sync-1")
        let trace = client.finish()

        let verification = try verify(
            trace,
            contract(
                id: "dist.partition",
                retry: RetryPolicy(maximumAttempts: 2, retryableFailures: [.unavailable], requireIdempotencyKey: true)
            )
        )
        #expect(verification.violations.contains { $0.invariantID == "reliability.retry-exhausted-silently" },
                "an operation that spent its budget and reported nothing: \(verification.violations.map(\.invariantID))")
    }
}
