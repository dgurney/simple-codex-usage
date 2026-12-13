import Foundation
import Testing

@testable import CodexUsage

/// A local stdio peer. It never invokes Codex or touches the signed-in account.
private func server(_ script: String, timeout: TimeInterval = 3) -> AppServer {
	let handshake = #"""
		set -eu
		receive() {
			IFS= read -r request
			[ "$(printf '%s' "$request" | /usr/bin/plutil -extract method raw -o - -)" = "$1" ] || exit 1
		}
		receive initialize
		echo 'login shell output'
		echo '{"id":1,"result":{}}'
		receive initialized
		receive account/rateLimits/read
		echo '{"method":"account/rateLimits/updated","params":{}}'
		"""#
	return AppServer(executable: URL(filePath: "/bin/sh"), arguments: ["-c", handshake + "\n" + script], timeout: timeout)
}

private let resetReply = #"""
	echo '{"id":2,"result":{"accountId":"account","rateLimits":{},"rateLimitResetCredits":{"availableCount":1,"credits":[{"id":"bonus","status":"available","resetType":"codexRateLimits"}]}}}'
	"""#

@Test func readsFragmentedReply() async throws {
	let usage = try await server(#"""
		printf '{"id":2,"res'
		sleep 0.05
		echo 'ult":{"rateLimits":{"planType":"plus"}}}'
		IFS= read -r extra && exit 1
		"""#).readUsage()
	#expect(usage.planName == "ChatGPT Plus")
}

@Test(arguments: ResetOutcome.allCases)
func consumesSelectedReset(outcome: ResetOutcome) async throws {
	let client = server(resetReply + "\n" + #"""
		receive account/rateLimitResetCredit/consume
		[ "$(printf '%s' "$request" | /usr/bin/plutil -extract params.creditId raw -o - -)" = bonus ]
		key=$(printf '%s' "$request" | /usr/bin/plutil -extract params.idempotencyKey raw -o - -)
		printf '%s' "$key" | grep -Eq '^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$'
		echo '{"id":3,"result":{"outcome":"\#(outcome.rawValue)"}}'
		"""#)
	let result = try await client.consumeReset(accountId: "account", creditId: "bonus")
	#expect(result == outcome)
}

@Test func serverSelectsWhenOnlyCountIsKnown() async throws {
	let client = server(#"""
		echo '{"id":2,"result":{"rateLimits":{},"rateLimitResetCredits":{"availableCount":2,"credits":null}}}'
		receive account/rateLimitResetCredit/consume
		case "$request" in *creditId*) exit 1;; esac
		echo '{"id":3,"result":{"outcome":"reset"}}'
		"""#)
	#expect(try await client.consumeReset(accountId: nil, creditId: nil) == .reset)
}

@Test func refusesStaleSelection() async {
	await #expect(throws: UsageError.accountChanged) {
		try await server(resetReply).consumeReset(accountId: "other", creditId: "bonus")
	}
	await #expect(throws: UsageError.resetUnavailable) {
		try await server(resetReply).consumeReset(accountId: "account", creditId: "spent")
	}
}

@Test func serverFailures() async {
	await #expect(throws: UsageError.notSignedIn) {
		try await server(#"echo '{"id":2,"error":{"message":"codex account authentication required to read rate limits"}}'"#).readUsage()
	}
	await #expect(throws: UsageError.server("Sign in with ChatGPT")) {
		try await server(#"echo '{"id":2,"error":{"code":-32000,"message":"Sign in with ChatGPT"}}'"#).readUsage()
	}
	await #expect(throws: UsageError.disconnected) {
		try await server("exit 1").readUsage()
	}
	await #expect(throws: UsageError.timedOut) {
		try await server("read -r extra", timeout: 0.5).readUsage()
	}
}

@MainActor
@Test(arguments: [true, false])
func refreshesAfterResetEvenIfReplyIsLost(reply: Bool) async throws {
	let spent = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
	defer { try? FileManager.default.removeItem(at: spent) }
	let client = server(#"""
		if [ -f "\#(spent.path)" ]; then
			echo '{"id":2,"result":{"accountId":"account","rateLimits":{},"rateLimitResetCredits":{"availableCount":0}}}'
			exit 0
		fi
		\#(resetReply)
		receive account/rateLimitResetCredit/consume
		touch "\#(spent.path)"
		\#(reply ? "echo '{\"id\":3,\"result\":{\"outcome\":\"reset\"}}'" : "exit 1")
		"""#)
	let monitor = UsageMonitor(server: client)
	await monitor.refresh()
	#expect(monitor.usage?.value.rateLimitResetCredits?.availableCount == 1)
	var sawReset = false
	monitor.onChange = { [weak monitor] in
		if let monitor, monitor.isResetting {
			#expect(!monitor.canReset)
			sawReset = true
		}
	}
	if reply {
		#expect(try await monitor.useReset(accountId: "account", creditId: "bonus") == .reset)
	} else {
		await #expect(throws: UsageError.disconnected) {
			try await monitor.useReset(accountId: "account", creditId: "bonus")
		}
	}
	#expect(sawReset)
	#expect(!monitor.isResetting)
	#expect(monitor.usage?.value.rateLimitResetCredits?.availableCount == 0)
}
