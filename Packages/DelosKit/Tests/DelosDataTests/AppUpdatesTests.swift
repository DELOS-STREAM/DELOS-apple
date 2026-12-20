import Foundation
import Testing
@testable import DelosData

// The Mac update's own decisions (AppUpdates.swift), with the cases of DELOS for Android's ReleaseParserTest.kt and
// UpdateScheduleTest.kt. The version order and the download's checks are Sparkle's.

@Suite struct ReleaseNotesTests {
    @Test func markdownLosesItsMarksAndStopsAfterThreeLines() {
        let notes = "<!-- hidden -->\n# DELOS 1.8\n\n**Bold** and *soft* with [a link](https://x) and `code`\n* one\n- two"
        #expect(ReleaseNotes.summary(notes) == "DELOS 1.8\nBold and soft with a link and code\n• one")
        #expect(ReleaseNotes.summary(String(repeating: "x", count: 200)).count == ReleaseNotes.maxLineChars)
    }

    @Test func htmlNotesGiveTheSameSummary() {
        let html = "<h2>DELOS 1.8</h2><ul><li>Faster &amp; <b>smoother</b></li><li>Second</li><li>Third</li></ul>"
        #expect(ReleaseNotes.summary(html: html) == "DELOS 1.8\n• Faster & smoother\n• Second")
    }
}

@Suite struct UpdateScheduleTests {
    @Test func checksAtOnceThenEveryQuarterHour() {
        #expect(UpdateSchedule.nextCheckIn(now: 1_000, last: 0) == 0)
        #expect(UpdateSchedule.nextCheckIn(now: 61_000, last: 1_000) == UpdateSchedule.recheckWhileOpenMs - 60_000)
        #expect(UpdateSchedule.nextCheckIn(now: 1_000 + UpdateSchedule.recheckWhileOpenMs, last: 1_000) == 0)
        // The clock went back
        #expect(UpdateSchedule.nextCheckIn(now: 500, last: 1_000) == 0)
    }

    @Test func laterHidesOnlyThatVersionForThreeDays() {
        let until = UpdateSchedule.laterUntil(1_000)
        #expect(UpdateSchedule.hidden(now: 2_000, tag: "1.8.0", laterTag: "1.8.0", laterUntil: until))
        #expect(!UpdateSchedule.hidden(now: 2_000, tag: "1.8.1", laterTag: "1.8.0", laterUntil: until))
        #expect(!UpdateSchedule.hidden(now: until, tag: "1.8.0", laterTag: "1.8.0", laterUntil: until))
        // A clock set back does not hide it for longer than three days
        #expect(!UpdateSchedule.hidden(now: 0, tag: "1.8.0", laterTag: "1.8.0", laterUntil: UpdateSchedule.laterMs + 10))
    }

    @Test func theSettingIsOnUntilTurnedOffAndLaterIsKept() {
        let store = UpdateStore(suiteName: "delos.tests.\(UUID().uuidString)")
        #expect(store.enabled)
        store.enabled = false
        #expect(!store.enabled)
        store.later(tag: "1.8.0", until: 42)
        #expect(store.laterTag == "1.8.0")
        #expect(store.laterUntil == 42)
    }
}
