import Foundation
import Testing

@testable import CodexUsage

private let minute: TimeInterval = 60
private let hour = 60 * minute
private let day = 24 * hour
// Tuesday
private let now = date("2026-09-29T14:00:00Z")
private let utc = TimeZone.gmt
private let us = Locale(identifier: "en_US")
private let uk = Locale(identifier: "en_GB")

private func date(_ text: String) -> Date {
	try! Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains(".")).parse(text)
}

@Test func durations() {
	#expect(formatDuration(42 * minute) == "42m")
	#expect(formatDuration(30) == "1m", "rounds partial minutes up")
	#expect(formatDuration(2 * hour + 14 * minute) == "2h 14m")
	#expect(formatDuration(3 * day + 5 * hour + 59 * minute) == "3d 5h")
}

@Test func clockTimes() {
	#expect(formatClockTime(now + 4 * hour + 30 * minute, now: now, locale: uk, timeZone: utc) == "18:30")
	#expect(formatClockTime(now + 4 * hour + 30 * minute, now: now, locale: us, timeZone: utc) == "6:30\u{202F}PM")
	#expect(formatClockTime(now + 3 * day, now: now, locale: uk, timeZone: utc) == "Fri 14:00")
	#expect(formatClockTime(now + 10 * hour + minute, now: now, locale: uk, timeZone: utc) == "Wed 00:01")
	#expect(
		formatClockTime(now + 8 * hour, now: now, locale: uk, timeZone: TimeZone(identifier: "Europe/Helsinki")!)
			== "Wed 01:00",
		"days are compared in the given time zone")
}

@Test func resets() {
	#expect(formatReset(now + 2 * hour, now: now, locale: uk, timeZone: utc) == "Resets in 2h 0m (16:00)")
	#expect(formatReset(now - minute, now: now) == "Resetting now")
	#expect(formatReset(nil, now: now) == "No reset scheduled")
}

@Test func percentagesAndLevels() {
	#expect(percentLeft(37.4) == 63)
	#expect(percentLeft(112) == 0, "usage past the limit")
	#expect(UsageLevel(percentLeft: 26) == .normal)
	#expect(UsageLevel(percentLeft: 25) == .warning)
	#expect(UsageLevel(percentLeft: 10) == .critical)
}
