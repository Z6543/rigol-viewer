import Foundation
import Network
import os

enum ScopeError: LocalizedError {
    case timedOut
    case closedByPeer
    case badBlockHeader
    case badReply(String, String)
    case undecodableImage

    var errorDescription: String? {
        switch self {
        case .timedOut: "No answer from the oscilloscope."
        case .undecodableImage: "The screenshot is not a readable image (check the capture command)."
        case .closedByPeer: "The oscilloscope closed the connection."
        case .badBlockHeader: "Unexpected reply: not an IEEE 488.2 binary block."
        case let .badReply(query, reply): "Unexpected reply to \(query): \(reply.prefix(40))"
        }
    }

    /// Human-readable text for any error thrown while talking to the scope.
    static func describe(_ error: Error) -> String {
        if let error = error as? NWError {
            switch error {
            case .posix(let code): return String(cString: strerror(code.rawValue))
            case .dns(let code): return "Could not resolve host (DNS error \(code))."
            default: return error.debugDescription
            }
        }
        return error.localizedDescription
    }
}

/// Resumes a continuation at most once; NWConnection state callbacks can fire repeatedly.
private final class OnceContinuation<T: Sendable>: Sendable {
    private let pending: OSAllocatedUnfairLock<CheckedContinuation<T, Error>?>

    init(_ continuation: CheckedContinuation<T, Error>) {
        pending = OSAllocatedUnfairLock(initialState: continuation)
    }

    func resume(with result: Result<T, Error>) {
        let continuation = pending.withLock { value in
            defer { value = nil }
            return value
        }
        continuation?.resume(with: result)
    }
}

/// SCPI over a raw TCP socket — Rigol scopes listen on port 5555.
actor SCPIConnection {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "rigolviewer.scpi")
    private let timeout: TimeInterval
    private var buffer = Data()

    init(host: String, port: UInt16, timeout: TimeInterval = 10) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = Int(timeout)
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? 5555,
            using: NWParameters(tls: nil, tcp: tcp)
        )
        self.timeout = timeout
    }

    /// Tears the socket down; any pending read or write fails immediately.
    nonisolated func cancel() {
        connection.cancel()
    }

    func open() async throws {
        let connection = connection
        let queue = queue
        try await guarded {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let once = OnceContinuation(continuation)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: once.resume(with: .success(()))
                    case .failed(let error), .waiting(let error): once.resume(with: .failure(error))
                    case .cancelled: once.resume(with: .failure(CancellationError()))
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        }
    }

    func send(_ command: String) async throws {
        let connection = connection
        let payload = Data((command + "\n").utf8)
        try await guarded {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: payload, completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                })
            }
        }
    }

    /// Sends a query and returns its newline-terminated text reply.
    func query(_ command: String) async throws -> String {
        try await send(command)
        return try await guarded {
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    buffer = Data(buffer[buffer.index(after: newline)...])
                    // Blank lines are the terminators of earlier binary blocks, not replies.
                    if !line.isEmpty { return line }
                    continue
                }
                try await receiveChunk()
            }
        }
    }

    /// Reads one IEEE 488.2 definite-length block (`#<n><length><payload>`) and returns the payload.
    func readBlock() async throws -> Data {
        try await guarded {
            // Skip stray bytes, e.g. the newline that terminated the previous block.
            while true {
                if let hash = buffer.firstIndex(of: UInt8(ascii: "#")) {
                    if hash != buffer.startIndex { buffer = Data(buffer[hash...]) }
                    break
                }
                buffer.removeAll(keepingCapacity: true)
                try await receiveChunk()
            }
            let prefix = try await take(2)
            guard let digits = Int(String(decoding: prefix.dropFirst(), as: UTF8.self)), digits > 0
            else { throw ScopeError.badBlockHeader }
            let lengthField = try await take(digits)
            guard let length = Int(String(decoding: lengthField, as: UTF8.self))
            else { throw ScopeError.badBlockHeader }
            return try await take(length)
        }
    }

    private func take(_ count: Int) async throws -> Data {
        while buffer.count < count { try await receiveChunk() }
        let head = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return head
    }

    private func receiveChunk() async throws {
        let connection = connection
        let chunk: Data = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(throwing: ScopeError.closedByPeer)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
        buffer.append(chunk)
    }

    /// Runs `body`, cancelling the socket if it takes longer than `timeout`.
    private func guarded<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        let fired = OSAllocatedUnfairLock(initialState: false)
        let connection = connection
        let watchdog = DispatchWorkItem {
            fired.withLock { $0 = true }
            connection.cancel()
        }
        queue.asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer { watchdog.cancel() }
        do {
            return try await body()
        } catch {
            if fired.withLock({ $0 }) { throw ScopeError.timedOut }
            throw error
        }
    }
}
