import Foundation
import Testing

@testable import CodexUsage

private func decodeUsage(_ json: String) throws -> Usage {
	let decoder = JSONDecoder()
	decoder.dateDecodingStrategy = .secondsSince1970
	return try decoder.decode(Usage.self, from: Data(json.utf8))
}

@Test func weeklyOnly() throws {
	let usage = try decodeUsage("""
		{
			"rateLimits": {
				"limitId": "codex", "planType": "prolite",
				"primary": {"usedPercent": 38, "windowDurationMins": 10080, "resetsAt": 1797678134},
				"secondary": null
			},
			"rateLimitsByLimitId": null,
			"rateLimitResetCredits": {"availableCount": 0, "credits": []}
		}
		""")
	#expect(usage.planName == "ChatGPT Pro 100")
	#expect(usage.limits == [
		UsageLimit(
			title: "Current week", menuBarLabel: "7d", utilization: 38,
			resetsAt: Date(timeIntervalSince1970: 1797678134))
	])
	#expect(usage.rateLimitResetCredits?.availableCount == 0)
}

@Test(arguments: [
	("free", "Free"),
	("go", "Go"),
	("plus", "Plus"),
	("prolite", "Pro 100"),
	("pro", "Pro 200"),
	("promax", "Pro 500"),
	("team", "Business"),
	("business", "Business"),
	("self_serve_business_prolite", "Business (Premium seat)"),
	("self_serve_business_usage_based", "Business (Codex seat)"),
	("enterprise", "Enterprise"),
	("ent26", "Enterprise"),
	("hc_consumption", "Enterprise"),
	("law", "Enterprise"),
	("finserv", "Enterprise"),
	("enterprise_cbp_automation", "Enterprise"),
	("enterprise_cbp_usage_based", "Enterprise"),
	("edu", "Edu"),
	("edu_plus", "Edu Plus"),
	("edu_pro", "Edu Pro"),
	("sci", "for Academic Researchers"),
	("sci_plus", "for Academic Researchers Plus"),
])
func subscriptionNames(identifier: String, name: String) throws {
	let usage = try decodeUsage(#"{"rateLimits":{},"rateLimitsByLimitId":{"codex":{"planType":"\#(identifier)"}}}"#)
	#expect(usage.planName == "ChatGPT \(name)")
}

@Test func multipleBuckets() throws {
	let usage = try decodeUsage("""
		{
			"rateLimits": {"planType": "plus", "primary": {"usedPercent": 11, "windowDurationMins": 300}},
			"rateLimitsByLimitId": {
				"codex": {
					"planType": "unknown",
					"primary": {"usedPercent": 11, "windowDurationMins": 300, "resetsAt": null},
					"secondary": {"usedPercent": 60, "windowDurationMins": 10080}
				},
				"review": {"limitName": "Code review", "secondary": {"usedPercent": 1, "windowDurationMins": 10080}},
				"extra": {"primary": {"usedPercent": 5, "windowDurationMins": 1440}}
			}
		}
		""")
	#expect(usage.planName == "ChatGPT Plus")
	#expect(usage.limits.map(\.title) == ["Current session", "Current week", "1d limit (extra)", "Current week (Code review)"])
	#expect(usage.limits.compactMap(\.menuBarLabel) == ["5h", "7d"])
	#expect(usage.limits.map(\.utilization) == [11, 60, 5, 1])
	#expect(usage.rateLimitResetCredits == nil)
}

@Test func unknownPlanAndDuration() throws {
	let usage = try decodeUsage(#"{"rateLimits":{"planType":"unknown","primary":{"usedPercent":5}}}"#)
	#expect(usage.planName == nil)
	#expect(try decodeUsage(#"{"rateLimits":{"planType":"future_internal_id"}}"#).planName == nil)
	#expect(usage.limits.first?.title == "Primary limit")
	#expect(try decodeUsage(#"{"rateLimits":{}}"#).limits.isEmpty)
}

@Test func individualSpendingLimit() throws {
	let usage = try decodeUsage("""
		{"rateLimits":{"individualLimit":{"limit":"30","remainingPercent":25,"resetsAt":1797678134}},
		 "rateLimitsByLimitId":{"review":{"individualLimit":{"limit":"unlimited","remainingPercent":100,"resetsAt":0}}}}
		""")
	#expect(usage.limits == [
		UsageLimit(
			title: "Spending limit", menuBarLabel: "Spend", utilization: 75,
			resetsAt: Date(timeIntervalSince1970: 1797678134))
	])
}

@Test func bankedResets() throws {
	let now = Date(timeIntervalSince1970: 200)
	let usage = try decodeUsage("""
		{
			"rateLimits": {},
			"rateLimitResetCredits": {
				"availableCount": 10,
				"credits": [
					{"id":"no-expiry", "resetType":"codexRateLimits", "status":"available", "expiresAt":null},
					{"id":"expired", "resetType":"codexRateLimits", "status":"available", "expiresAt":200},
					{"id":"pending", "resetType":"codexRateLimits", "status":"redeeming"},
					{"id":"used", "resetType":"codexRateLimits", "status":"redeemed"},
					{"id":"unsupported", "resetType":"unknown", "status":"available"},
					{"id":"first", "resetType":"codexRateLimits", "status":"available", "expiresAt":300,
					 "title":"Bonus reset", "description":"One-time reset"}
				]
			}
		}
		""")
	let resets = try #require(usage.rateLimitResetCredits)
	#expect(resets.availableCount == 10)
	let available = resets.available(at: now)
	#expect(available.map(\.id) == ["first", "no-expiry"])
	#expect(available.first?.title == "Bonus reset")
	#expect(available.first?.details?.hasPrefix("One-time reset\nExpires ") == true)
	#expect(!resets.canUse("expired", at: now))
	#expect(!resets.canUse(nil, at: now))
	#expect(!ResetCredits(availableCount: 0, credits: available).canUse("first", at: now))
	#expect(!ResetCredits(availableCount: 1, credits: []).canUse(nil, at: now))
	#expect(ResetCredits(availableCount: 1, credits: nil).canUse(nil, at: now))
}

@Test func openAIStatus() throws {
	let summary = Data(#"{"status":{"indicator":"none","description":"All Systems Operational"}}"#.utf8)
	#expect(try parseServiceStatus(summary) == ServiceStatus(
		indicator: .operational, description: "All Systems Operational", incidents: []))
	let degraded = Data("""
		{"status":{"indicator":"minor","description":"Degraded"},"incidents":[{"name":"Elevated errors"}]}
		""".utf8)
	#expect(try parseServiceStatus(degraded).incidents == ["Elevated errors"])
}
