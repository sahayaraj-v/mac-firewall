import XCTest
@testable import MacFirewall

final class UsageDatabaseTests: XCTestCase {
    func testRecordsAndAggregatesPerAppTrafficHistory() throws {
        let db = try UsageDatabase(path: ":memory:")
        let safari = AppIdentity(
            identifier: "com.apple.Safari",
            name: "Safari",
            bundleIdentifier: "com.apple.Safari",
            executablePath: "/Applications/Safari.app/Contents/MacOS/Safari",
            bundlePath: "/Applications/Safari.app",
            isSystemApp: false
        )
        let slack = AppIdentity(
            identifier: "com.tinyspeck.slackmacgap",
            name: "Slack",
            bundleIdentifier: "com.tinyspeck.slackmacgap",
            isSystemApp: false
        )

        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)

        db.recordTrafficBatch([
            .init(app: safari, bytesIn: 1000, bytesOut: 200),
            .init(app: slack, bytesIn: 500, bytesOut: 100)
        ], at: baseTime)

        // Same minute bucket -> should aggregate
        db.recordTrafficBatch([
            .init(app: safari, bytesIn: 3000, bytesOut: 400)
        ], at: baseTime.addingTimeInterval(15))

        let summaries = db.fetchAppSummaries(range: .allTime, referenceDate: baseTime.addingTimeInterval(120))
        XCTAssertEqual(summaries.count, 2)
        XCTAssertEqual(summaries[0].appIdentifier, "com.apple.Safari")
        XCTAssertEqual(summaries[0].totalBytesIn, 4000)
        XCTAssertEqual(summaries[0].totalBytesOut, 600)

        XCTAssertEqual(summaries[1].appIdentifier, "com.tinyspeck.slackmacgap")
        XCTAssertEqual(summaries[1].totalBytesIn, 500)
        XCTAssertEqual(summaries[1].totalBytesOut, 100)

        let csv = db.exportUsageCSV(range: .allTime, referenceDate: baseTime.addingTimeInterval(120))
        XCTAssertTrue(csv.contains("Safari,com.apple.Safari,4000,600,4600"))
    }

    func testFirewallRulesCRUD() throws {
        let db = try UsageDatabase(path: ":memory:")
        let rule = FirewallRule(
            appIdentifier: "com.example.App",
            appName: "Example App",
            action: .block,
            direction: .outbound,
            notes: "Test rule"
        )

        db.upsertRule(rule)
        var fetched = db.fetchRules()
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].action, .block)
        XCTAssertEqual(fetched[0].direction, .outbound)

        var updated = rule
        updated.action = .allow
        updated.direction = .both
        db.upsertRule(updated)

        fetched = db.fetchRules()
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].action, .allow)
        XCTAssertEqual(fetched[0].direction, .both)

        db.deleteRule(appIdentifier: "com.example.App")
        XCTAssertTrue(db.fetchRules().isEmpty)
    }
}
