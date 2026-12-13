import Foundation

enum UsageError: LocalizedError, Equatable {
	case missingCLI
	case notSignedIn
	case disconnected
	case timedOut
	case server(String)
	case resetUnavailable
	case accountChanged

	var errorDescription: String? {
		switch self {
		case .missingCLI:
			"Couldn't run Codex. Install the Codex CLI and make sure it's on your PATH."
		case .notSignedIn:
			"Run codex login in Terminal and sign in with ChatGPT to see your usage."
		case .disconnected:
			"The Codex app server stopped before replying."
		case .timedOut:
			"The Codex app server took too long to reply."
		case .server(let message):
			message
		case .resetUnavailable:
			"This banked reset is no longer available."
		case .accountChanged:
			"The Codex account changed. Check the updated usage before using a reset."
		}
	}
}

struct AppServer {
	// Finder doesn't inherit the terminal's PATH. Let the login shell locate Codex.
	var executable = URL(filePath: String(cString: getpwuid(getuid())!.pointee.pw_shell))
	var arguments = ["-l", "-i", "-c", "exec codex app-server"]
	var timeout: TimeInterval = 30

	func readUsage() async throws -> Usage {
		try await withConnection { try $0.readUsage() }
	}

	func consumeReset(accountId: String?, creditId: String?) async throws -> ResetOutcome {
		try await withConnection { connection in
			// A user may have switched accounts or spent the reset since opening the menu.
			let current = try connection.readUsage()
			guard current.accountId == accountId else { throw UsageError.accountChanged }
			guard current.rateLimitResetCredits?.canUse(creditId, at: .now) == true else {
				throw UsageError.resetUnavailable
			}

			struct Response: Decodable { let outcome: ResetOutcome }
			var params = ["idempotencyKey": UUID().uuidString]
			params["creditId"] = creditId
			let result: Response = try connection.request("account/rateLimitResetCredit/consume", params: params)
			return result.outcome
		}
	}

	// Run blocking pipe I/O off both the main thread and Swift's cooperative thread pool.
	private func withConnection<T: Sendable>(
		_ body: @escaping @Sendable (Connection) throws -> T
	) async throws -> T {
		try await withCheckedThrowingContinuation { continuation in
			DispatchQueue.global(qos: .utility).async {
				continuation.resume(with: Result {
					let connection = try Connection(server: self)
					defer { connection.close() }
					try connection.initialize()
					return try body(connection)
				})
			}
		}
	}
}

private struct Reply<Value: Decodable>: Decodable {
	struct Failure: Decodable { let message: String }
	let id: Int?
	let result: Value?
	let error: Failure?
}

private final class Connection {
	private let process = Process()
	private let input = Pipe()
	private let output = Pipe()
	private let decoder = JSONDecoder()
	private let timeout: TimeInterval
	private var nextID = 1
	private var buffer = Data()

	init(server: AppServer) throws {
		timeout = server.timeout
		decoder.dateDecodingStrategy = .secondsSince1970
		process.executableURL = server.executable
		process.arguments = server.arguments
		process.currentDirectoryURL = .homeDirectory
		process.standardInput = input
		process.standardOutput = output
		process.standardError = FileHandle.nullDevice
		// If Codex exits during a write, report the error instead of terminating the app.
		_ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
		try process.run()
	}

	func close() {
		try? input.fileHandleForWriting.close()
		// Normally Codex exits on EOF. Bound the lifetime of a stalled server too.
		DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [process] in
			if process.isRunning { process.terminate() }
		}
	}

	func initialize() throws {
		struct Initialized: Decodable {}
		let _: Initialized = try request("initialize", params: [
			"clientInfo": ["name": "simple_codex_usage", "title": "Codex Usage", "version": "0.1.0"]
		])
		try send(["method": "initialized"])
	}

	func readUsage() throws -> Usage {
		try request("account/rateLimits/read", params: [:])
	}

	func request<T: Decodable>(_ method: String, params: [String: Any]) throws -> T {
		let id = nextID
		nextID += 1
		try send(["method": method, "id": id, "params": params])
		let deadline = ProcessInfo.processInfo.systemUptime + timeout
		while true {
			let line = try readLine(until: deadline)
			// Ignore shell startup output and app-server notifications.
			guard line.first == UInt8(ascii: "{") else { continue }
			let reply = try decoder.decode(Reply<T>.self, from: line)
			guard reply.id == id else { continue }
			if let error = reply.error {
				if error.message.contains("account authentication required to read rate limits") {
					throw UsageError.notSignedIn
				}
				throw UsageError.server(error.message)
			}
			guard let result = reply.result else { throw UsageError.disconnected }
			return result
		}
	}

	private func send(_ message: [String: Any]) throws {
		var data = try JSONSerialization.data(withJSONObject: message)
		data.append(0x0A)
		try input.fileHandleForWriting.write(contentsOf: data)
	}

	private func readLine(until deadline: TimeInterval) throws -> Data {
		let handle = output.fileHandleForReading
		var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
		while true {
			if let end = buffer.firstIndex(of: 0x0A) {
				let line = buffer[..<end]
				buffer.removeSubrange(...end)
				return line
			}
			let remaining = deadline - ProcessInfo.processInfo.systemUptime
			guard remaining > 0 else { throw UsageError.timedOut }
			let ready = poll(&descriptor, 1, Int32(remaining * 1000))
			if ready == 0 { throw UsageError.timedOut }
			if ready < 0 && errno == EINTR { continue }
			// FileHandle.read(upToCount:) may wait for a full buffer on a pipe.
			var bytes = [UInt8](repeating: 0, count: 8192)
			let count = ready > 0 ? Darwin.read(descriptor.fd, &bytes, bytes.count) : -1
			guard count > 0 else {
				if !process.isRunning && [126, 127].contains(process.terminationStatus) {
					throw UsageError.missingCLI
				}
				throw UsageError.disconnected
			}
			buffer.append(contentsOf: bytes.prefix(count))
		}
	}
}
