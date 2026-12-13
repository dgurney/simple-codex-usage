import Foundation

struct UsageLimit: Equatable {
	let title: String
	let menuBarLabel: String?
	let utilization: Double
	let resetsAt: Date?
}

/// The result of account/rateLimits/read. Codex may put a weekly window in either slot.
struct Usage: Decodable {
	private struct Window: Decodable {
		let usedPercent: Double
		let windowDurationMins: Int?
		let resetsAt: Date?

		func limit(scope: String?, fallback: String) -> UsageLimit {
			let label: String
			let title: String
			switch windowDurationMins {
			case 300:
				(label, title) = ("5h", "Current session")
			case 10080:
				(label, title) = ("7d", "Current week")
			case let minutes? where minutes > 0:
				if minutes.isMultiple(of: 1440) {
					label = "\(minutes / 1440)d"
				} else if minutes.isMultiple(of: 60) {
					label = "\(minutes / 60)h"
				} else {
					label = "\(minutes)m"
				}
				title = "\(label) limit"
			default:
				(label, title) = (fallback, "\(fallback) limit")
			}
			return UsageLimit(
				title: scope.map { "\(title) (\($0))" } ?? title,
				menuBarLabel: scope == nil ? label : nil,
				utilization: usedPercent,
				resetsAt: resetsAt)
		}
	}

	private struct Snapshot: Decodable {
		struct SpendLimit: Decodable {
			let limit: String
			let remainingPercent: Double
			let resetsAt: Date
		}

		let limitId: String?
		let limitName: String?
		let planType: String?
		let primary: Window?
		let secondary: Window?
		let individualLimit: SpendLimit?

		func limits(scope: String?) -> [UsageLimit] {
			var limits = [
				primary?.limit(scope: scope, fallback: "Primary"),
				secondary?.limit(scope: scope, fallback: "Secondary"),
			].compactMap { $0 }
			if let cap = individualLimit, cap.limit != "unlimited" {
				limits.append(UsageLimit(
					title: scope.map { "Spending limit (\($0))" } ?? "Spending limit",
					menuBarLabel: scope == nil && limits.isEmpty ? "Spend" : nil,
					utilization: 100 - cap.remainingPercent,
					resetsAt: cap.resetsAt))
			}
			return limits
		}
	}

	private let rateLimits: Snapshot
	private let rateLimitsByLimitId: [String: Snapshot]?
	let rateLimitResetCredits: ResetCredits?
	let accountId: String?

	private var main: Snapshot { rateLimitsByLimitId?["codex"] ?? rateLimits }

	var planName: String? {
		Self.planName(for: main.planType) ?? Self.planName(for: rateLimits.planType)
	}

	// Codex plan identifiers differ from the subscription names shown in ChatGPT.
	private static func planName(for plan: String?) -> String? {
		switch plan {
		case "free": "ChatGPT Free"
		case "go": "ChatGPT Go"
		case "plus": "ChatGPT Plus"
		case "prolite": "ChatGPT Pro 100"
		case "pro": "ChatGPT Pro 200"
		case "promax": "ChatGPT Pro 500"
		case "team", "business": "ChatGPT Business"
		case "self_serve_business_prolite": "ChatGPT Business (Premium seat)"
		case "self_serve_business_usage_based": "ChatGPT Business (Codex seat)"
		case "enterprise", "ent26", "hc_consumption", "law", "finserv",
			"enterprise_cbp_automation", "enterprise_cbp_usage_based": "ChatGPT Enterprise"
		case "edu": "ChatGPT Edu"
		case "edu_plus": "ChatGPT Edu Plus"
		case "edu_pro": "ChatGPT Edu Pro"
		case "sci": "ChatGPT for Academic Researchers"
		case "sci_plus": "ChatGPT for Academic Researchers Plus"
		default: nil
		}
	}

	var limits: [UsageLimit] {
		var limits = main.limits(scope: nil)
		for (id, snapshot) in (rateLimitsByLimitId ?? [:]).sorted(by: { $0.key < $1.key })
			where id != "codex" && id != main.limitId {
			limits += snapshot.limits(scope: snapshot.limitName ?? id)
		}
		return limits
	}
}

struct ResetCredit: Decodable, Equatable {
	let id: String
	let resetType: String
	let status: String
	let expiresAt: Date?
	let title: String?
	let description: String?

	func isAvailable(at now: Date) -> Bool {
		status == "available" && resetType == "codexRateLimits" && (expiresAt ?? .distantFuture) > now
	}

	var details: String? {
		let expiry = expiresAt.map { "Expires \($0.formatted(date: .abbreviated, time: .shortened))" }
		let lines = [description, expiry].compactMap { $0 }
		return lines.isEmpty ? nil : lines.joined(separator: "\n")
	}
}

struct ResetCredits: Decodable {
	// The server may omit or cap the list. Only availableCount is the total.
	let availableCount: Int
	let credits: [ResetCredit]?

	func available(at now: Date) -> [ResetCredit] {
		guard availableCount > 0 else { return [] }
		return (credits ?? []).filter { $0.isAvailable(at: now) }.sorted {
			($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture)
		}
	}

	func canUse(_ id: String?, at now: Date) -> Bool {
		guard let id else { return availableCount > 0 && credits == nil }
		return available(at: now).contains { $0.id == id }
	}
}

enum ResetOutcome: String, Decodable, CaseIterable {
	case reset, nothingToReset, noCredit, alreadyRedeemed

	var message: String {
		switch self {
		case .reset: "Codex usage limits reset."
		case .nothingToReset: "There was no usage to reset."
		case .noCredit: "No banked reset is available."
		case .alreadyRedeemed: "This banked reset has already been used."
		}
	}
}
