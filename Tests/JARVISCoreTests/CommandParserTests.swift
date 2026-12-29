import XCTest
@testable import JARVISCore

final class CommandParserTests: XCTestCase {
    private var calendar: Calendar!
    private var parser: CommandParser!
    /// Wednesday 11 November 2026, 14:30 UTC.
    private var now: Date!

    override func setUp() {
        super.setUp()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        calendar = cal
        parser = CommandParser(calendar: cal)
        now = date(2026, 11, 11, 14, 30)
    }

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // MARK: - Simple commands

    func testEmptyInput() {
        XCTAssertEqual(parser.parse("   ", now: now), .empty)
        XCTAssertEqual(parser.parse("?!", now: now), .empty)
    }

    func testHelp() {
        XCTAssertEqual(parser.parse("help", now: now), .help)
        XCTAssertEqual(parser.parse("Jarvis, what can you do?", now: now), .help)
        XCTAssertEqual(parser.parse("Help please", now: now), .help)
    }

    func testBriefing() {
        XCTAssertEqual(parser.parse("Good morning", now: now), .briefing)
        XCTAssertEqual(parser.parse("show me my briefing", now: now), .briefing)
        XCTAssertEqual(parser.parse("Briefing.", now: now), .briefing)
    }

    func testGreetingAndThanks() {
        XCTAssertEqual(parser.parse("hello", now: now), .greeting)
        XCTAssertEqual(parser.parse("Hey Jarvis", now: now), .greeting)
        XCTAssertEqual(parser.parse("thank you", now: now), .thanks)
        XCTAssertEqual(parser.parse("Thanks Jarvis!", now: now), .thanks)
    }

    func testSettings() {
        XCTAssertEqual(parser.parse("settings", now: now), .settings)
        XCTAssertEqual(parser.parse("open preferences", now: now), .settings)
    }

    func testOpenSections() {
        XCTAssertEqual(parser.parse("open fitness", now: now), .open(.fitness))
        XCTAssertEqual(parser.parse("Show me the nutrition tab", now: now), .open(.nutrition))
        XCTAssertEqual(parser.parse("go to my calendar", now: now), .open(.calendar))
        XCTAssertEqual(parser.parse("switch to today", now: now), .open(.today))
    }

    func testUnknown() {
        XCTAssertEqual(parser.parse("make me a sandwich", now: now), .unknown("make me a sandwich"))
    }

    // MARK: - Relative reminders

    func testReminderInMinutesAtEnd() {
        XCTAssertEqual(
            parser.parse("remind me to stretch in 20 minutes", now: now),
            .remind(text: "stretch", at: now.addingTimeInterval(20 * 60))
        )
    }

    func testReminderInHoursAtStart() {
        XCTAssertEqual(
            parser.parse("Remind me in 2 hours to call Mom.", now: now),
            .remind(text: "call Mom", at: now.addingTimeInterval(2 * 3600))
        )
    }

    func testReminderShortUnits() {
        XCTAssertEqual(
            parser.parse("remind me in 5 min to drink water", now: now),
            .remind(text: "drink water", at: now.addingTimeInterval(5 * 60))
        )
        XCTAssertEqual(
            parser.parse("remind me to eat in 1 hr", now: now),
            .remind(text: "eat", at: now.addingTimeInterval(3600))
        )
    }

    func testReminderOutOfRange() {
        XCTAssertEqual(parser.parse("remind me in 0 minutes to x", now: now), .remindMissingTime)
        XCTAssertEqual(parser.parse("remind me in 20000 hours to x", now: now), .remindMissingTime)
    }

    func testReminderInSeconds() {
        XCTAssertEqual(
            parser.parse("remind me in 10 seconds to stretch", now: now),
            .remind(text: "stretch", at: now.addingTimeInterval(10))
        )
        XCTAssertEqual(
            parser.parse("remind me to stretch in 10 seconds", now: now),
            .remind(text: "stretch", at: now.addingTimeInterval(10))
        )
        XCTAssertEqual(
            parser.parse("remind me to drink water in 30 secs", now: now),
            .remind(text: "drink water", at: now.addingTimeInterval(30))
        )
        XCTAssertEqual(
            parser.parse("remind me in 45s to check the oven", now: now),
            .remind(text: "check the oven", at: now.addingTimeInterval(45))
        )
        XCTAssertEqual(
            parser.parse("remind me in 1 second to blink", now: now),
            .remind(text: "blink", at: now.addingTimeInterval(1))
        )
    }

    func testReminderWithoutTask() {
        XCTAssertEqual(parser.parse("remind me in 10 seconds", now: now),
                       .remind(text: "", at: now.addingTimeInterval(10)))
        XCTAssertEqual(parser.parse("set a reminder for 5 minutes", now: now),
                       .remind(text: "", at: now.addingTimeInterval(300)))
        XCTAssertEqual(parser.parse("remind me at 5pm", now: now),
                       .remind(text: "", at: date(2026, 11, 11, 17, 0)))
    }

    func testEverydayDurations() {
        let cases: [(String, TimeInterval)] = [
            ("remind me in a minute to stretch", 60),
            ("remind me in half a minute to stretch", 30),
            ("remind me in a minute and a half to stretch", 90),
            ("remind me in half an hour to stretch", 1800),
            ("remind me in a half hour to stretch", 1800),
            ("remind me in a quarter of an hour to stretch", 900),
            ("remind me in an hour to stretch", 3600),
            ("remind me in an hour and a half to stretch", 5400),
            ("remind me in 1 hour and 30 minutes to stretch", 5400),
            ("remind me in 1 hour 30 minutes to stretch", 5400),
            ("remind me in 1h30m to stretch", 5400),
            ("remind me in 2.5 hours to stretch", 9000),
            ("remind me in 2 and a half hours to stretch", 9000),
            ("remind me in 1 minute 30 seconds to stretch", 90),
            ("remind me in ten seconds to stretch", 10),
            ("remind me in twenty five minutes to stretch", 1500),
            ("remind me in twenty-one minutes to stretch", 1260),
            ("remind me in a couple of minutes to stretch", 120),
            ("remind me in a few minutes to stretch", 180),
            ("remind me in 2 days to stretch", 2 * 86400),
            ("remind me in a week to stretch", 7 * 86400),
            ("remind me to stretch in 90 seconds", 90),
            ("remind me after 10 seconds to stretch", 10),
            ("set a reminder for 10 seconds to stretch", 10),
            ("set a reminder to stretch in 10 seconds", 10),
        ]
        for (input, seconds) in cases {
            XCTAssertEqual(parser.parse(input, now: now),
                           .remind(text: "stretch", at: now.addingTimeInterval(seconds)), input)
        }
    }

    func testTaskContainingIn() {
        XCTAssertEqual(
            parser.parse("remind me to check in with Mom in 10 minutes", now: now),
            .remind(text: "check in with Mom", at: now.addingTimeInterval(600))
        )
        XCTAssertEqual(parser.parse("remind me to put the clothes in the dryer", now: now), .remindMissingTime)
    }

    func testParseDuration() {
        XCTAssertEqual(CommandParser.parseDuration("10 seconds"), 10)
        XCTAssertEqual(CommandParser.parseDuration("2 hours, 15 minutes"), 8100)
        XCTAssertNil(CommandParser.parseDuration("the morning"))
        XCTAssertNil(CommandParser.parseDuration("10"))
        XCTAssertNil(CommandParser.parseDuration("seconds"))
        XCTAssertNil(CommandParser.parseDuration("0 seconds"))
    }

    func testSecondsOutOfRange() {
        XCTAssertEqual(parser.parse("remind me in 0 seconds to x", now: now), .remindMissingTime)
        XCTAssertEqual(parser.parse("remind me in 8 days to x", now: now), .remindMissingTime)
    }

    // MARK: - Clock-time reminders

    func testReminderAtTimeFirst() {
        XCTAssertEqual(
            parser.parse("remind me at 5pm to go to the gym", now: now),
            .remind(text: "go to the gym", at: date(2026, 11, 11, 17, 0))
        )
    }

    func testReminderAtTimeLast() {
        XCTAssertEqual(
            parser.parse("remind me to look at the stars at 9:15 pm", now: now),
            .remind(text: "look at the stars", at: date(2026, 11, 11, 21, 15))
        )
    }

    func testAmbiguousHourPicksNextOccurrence() {
        // 14:30 now: "at 3" means 15:00 today.
        XCTAssertEqual(
            parser.parse("remind me to drink water at 3", now: now),
            .remind(text: "drink water", at: date(2026, 11, 11, 15, 0))
        )
        // "at 1" (13:00 and 01:00 both passed) means 01:00 tomorrow.
        XCTAssertEqual(
            parser.parse("remind me to sleep at 1", now: now),
            .remind(text: "sleep", at: date(2026, 11, 12, 1, 0))
        )
    }

    func testPastTimeRollsToTomorrow() {
        XCTAssertEqual(
            parser.parse("remind me at 9am to stretch", now: now),
            .remind(text: "stretch", at: date(2026, 11, 12, 9, 0))
        )
    }

    func testTomorrow() {
        XCTAssertEqual(
            parser.parse("remind me to call mom tomorrow at 9am", now: now),
            .remind(text: "call mom", at: date(2026, 11, 12, 9, 0))
        )
        XCTAssertEqual(
            parser.parse("remind me tomorrow at 9:15 to stretch", now: now),
            .remind(text: "stretch", at: date(2026, 11, 12, 9, 15))
        )
    }

    func testTwentyFourHourClock() {
        XCTAssertEqual(
            parser.parse("remind me at 18:45 to cook", now: now),
            .remind(text: "cook", at: date(2026, 11, 11, 18, 45))
        )
    }

    func testNoonAndMidnight() {
        XCTAssertEqual(
            parser.parse("remind me at 12pm to eat", now: now),
            .remind(text: "eat", at: date(2026, 11, 12, 12, 0))
        )
        XCTAssertEqual(
            parser.parse("remind me at 12am to sleep", now: now),
            .remind(text: "sleep", at: date(2026, 11, 12, 0, 0))
        )
    }

    func testInvalidTimes() {
        XCTAssertEqual(parser.parse("remind me at 25 to x", now: now), .remindMissingTime)
        XCTAssertEqual(parser.parse("remind me at 13pm to x", now: now), .remindMissingTime)
        XCTAssertEqual(parser.parse("remind me at 5:75 to x", now: now), .remindMissingTime)
    }

    func testReminderWithoutTime() {
        XCTAssertEqual(parser.parse("remind me to stretch", now: now), .remindMissingTime)
    }

    func testClockWords() {
        XCTAssertEqual(parser.parse("remind me at 5 o'clock to stretch", now: now),
                       .remind(text: "stretch", at: date(2026, 11, 11, 17, 0)))
        XCTAssertEqual(parser.parse("set a reminder for 5pm to stretch", now: now),
                       .remind(text: "stretch", at: date(2026, 11, 11, 17, 0)))
        XCTAssertEqual(parser.parse("remind me to stretch at noon", now: now),
                       .remind(text: "stretch", at: date(2026, 11, 12, 12, 0)))
    }

    func testAboutPhrasing() {
        XCTAssertEqual(
            parser.parse("remind me about the meeting at 4pm", now: now),
            .remind(text: "about the meeting", at: date(2026, 11, 11, 16, 0))
        )
    }
}
