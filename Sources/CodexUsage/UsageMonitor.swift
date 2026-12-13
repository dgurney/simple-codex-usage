import Foundation
import os

private let refreshInterval: TimeInterval = 5 * 60
private let refreshOnOpenAfter: TimeInterval = 60
private let httpTimeout: TimeInterval = 15
private let logger = Logger(subsystem: "dev.gurney.codex-usage", category: "usage")

struct Fetched<Value> {
	let value: Value
	let date: Date
}

/// Keeps the usage limits and OpenAI status up to date.
@MainActor
final class UsageMonitor {
	private(set) var usage: Fetched<Usage>?
	/// Why the latest usage refresh failed.
	private(set) var error: (any Error)?
	private(set) var isResetting = false
	private(set) var serviceStatus: Fetched<ServiceStatus>?
	/// Why the latest status check failed.
	private(set) var serviceError: (any Error)?

	/// Called whenever any of the above changes.
	var onChange: () -> Void = {}

	private let session: URLSession
	private(set) var isRefreshing = false
	private let server: AppServer
	private var isCheckingService = false

	init(server: AppServer = AppServer()) {
		self.server = server
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = httpTimeout
		session = URLSession(configuration: configuration)
	}

	func start() {
		Task { await refresh() }
		refreshServiceStatus()
		let timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { _ in
			Task { @MainActor in
				self.refreshServiceStatus()
				await self.refresh()
			}
		}
		timer.tolerance = 30
	}

	/// Refreshes whatever was last fetched more than a minute ago.
	func refreshIfStale() {
		if isStale(usage?.date) {
			Task { await refresh() }
		}
		if isStale(serviceStatus?.date) {
			refreshServiceStatus()
		}
	}

	private func isStale(_ date: Date?) -> Bool {
		guard let date else {
			return true
		}
		return Date.now.timeIntervalSince(date) > refreshOnOpenAfter
	}

	func refresh() async {
		guard !isRefreshing, !isResetting else { return }
		isRefreshing = true
		onChange()
		await readUsage()
		isRefreshing = false
		onChange()
	}

	private func readUsage() async {
		do {
			usage = Fetched(value: try await server.readUsage(), date: .now)
			error = nil
		} catch {
			logger.error("Couldn't fetch usage: \(String(describing: error))")
			self.error = error
		}
	}

	var canReset: Bool {
		usage != nil && error == nil && !isResetting && !isRefreshing
	}

	func useReset(accountId: String?, creditId: String?) async throws -> ResetOutcome {
		guard canReset else { throw UsageError.resetUnavailable }
		isResetting = true
		onChange()
		defer {
			isResetting = false
			onChange()
		}
		// A lost reply can still mean a reset was spent. Never retry a consume request.
		let result: Result<ResetOutcome, any Error>
		do {
			result = .success(try await server.consumeReset(accountId: accountId, creditId: creditId))
		} catch {
			result = .failure(error)
		}
		await readUsage()
		return try result.get()
	}

	private func refreshServiceStatus() {
		guard UserDefaults.standard.showsOpenAIStatus, !isCheckingService else {
			return
		}
		isCheckingService = true
		Task {
			do {
				serviceStatus = Fetched(value: try await fetchServiceStatus(session: session), date: .now)
				serviceError = nil
			} catch {
				logger.error("Couldn't check OpenAI status: \(String(describing: error), privacy: .public)")
				serviceError = error
			}
			isCheckingService = false
			onChange()
		}
	}
}
