import XCTest
@testable import MacFirewall

final class FirewallRuleEngineTests: XCTestCase {
    func testAllowByDefaultBlocksExplicitlyBlockedApp() {
        let rule = FirewallRule(
            appIdentifier: "com.example.ChattyApp",
            appName: "ChattyApp",
            executablePath: "/Applications/ChattyApp.app/Contents/MacOS/ChattyApp",
            action: .block,
            direction: .both
        )

        let config = FirewallConfigurationPayload(
            isFirewallEnabled: true,
            defaultPolicy: .allowByDefault,
            rules: [rule]
        )
        let engine = FirewallRuleEngine(configuration: config)

        let blockedDecision = engine.evaluate(appIdentifier: "com.example.ChattyApp", direction: .outbound)
        XCTAssertEqual(blockedDecision.action, .block)
        XCTAssertEqual(blockedDecision.matchedRuleID, rule.id)

        let allowedDecision = engine.evaluate(appIdentifier: "com.apple.Safari", direction: .outbound)
        XCTAssertEqual(allowedDecision.action, .allow)
        XCTAssertNil(allowedDecision.matchedRuleID)
    }

    func testDirectionSpecificRuleOnlyMatchesConfiguredDirection() {
        let outboundBlock = FirewallRule(
            appIdentifier: "com.example.Tool",
            appName: "Tool",
            action: .block,
            direction: .outbound
        )
        let engine = FirewallRuleEngine(
            configuration: FirewallConfigurationPayload(
                isFirewallEnabled: true,
                defaultPolicy: .allowByDefault,
                rules: [outboundBlock]
            )
        )

        XCTAssertEqual(engine.evaluate(appIdentifier: "com.example.Tool", direction: .outbound).action, .block)
        XCTAssertEqual(engine.evaluate(appIdentifier: "com.example.Tool", direction: .inbound).action, .allow)
    }

    func testDisabledFirewallAllowsEverything() {
        let blockRule = FirewallRule(
            appIdentifier: "com.example.Blocked",
            appName: "Blocked",
            action: .block
        )
        let engine = FirewallRuleEngine(
            configuration: FirewallConfigurationPayload(
                isFirewallEnabled: false,
                defaultPolicy: .blockByDefault,
                rules: [blockRule]
            )
        )

        XCTAssertEqual(engine.evaluate(appIdentifier: "com.example.Blocked", direction: .outbound).action, .allow)
        XCTAssertEqual(engine.evaluate(appIdentifier: "com.unknown.App", direction: .outbound).action, .allow)
    }

    func testEssentialSystemDaemonProtectedInBlockByDefaultMode() {
        let engine = FirewallRuleEngine(
            configuration: FirewallConfigurationPayload(
                isFirewallEnabled: true,
                defaultPolicy: .blockByDefault,
                protectEssentialSystemProcesses: true,
                rules: []
            )
        )

        XCTAssertEqual(engine.evaluate(appIdentifier: "com.apple.mDNSResponder", direction: .outbound).action, .allow)
        XCTAssertEqual(engine.evaluate(appIdentifier: "com.random.ThirdParty", direction: .outbound).action, .block)
    }
}
