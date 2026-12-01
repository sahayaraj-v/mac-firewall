import XCTest
@testable import MacFirewall

final class NettopParserTests: XCTestCase {
    func testParsesHeaderWithoutTimeColumn() {
        let output = """
        ,bytes_in,bytes_out,
        Safari.1234,1048576,204800,
        com.apple.WebKit.Networking.5678,9000,4500,
        """

        let samples = NettopStreamParser.parseSnapshot(output)
        XCTAssertEqual(samples.count, 2)

        XCTAssertEqual(samples[0].processName, "Safari")
        XCTAssertEqual(samples[0].pid, 1234)
        XCTAssertEqual(samples[0].cumulativeBytesIn, 1_048_576)
        XCTAssertEqual(samples[0].cumulativeBytesOut, 204_800)

        XCTAssertEqual(samples[1].processName, "com.apple.WebKit.Networking")
        XCTAssertEqual(samples[1].pid, 5678)
        XCTAssertEqual(samples[1].cumulativeBytesIn, 9_000)
        XCTAssertEqual(samples[1].cumulativeBytesOut, 4_500)
    }

    func testParsesHeaderWithLeadingTimeColumn() {
        let output = """
        time,,bytes_in,bytes_out,
        12:00:01.000000,Google Chrome H.4321,50000,12000,
        12:00:01.000000,Slack.9876,1024,512,
        """

        let samples = NettopStreamParser.parseSnapshot(output)
        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples[0].processName, "Google Chrome H")
        XCTAssertEqual(samples[0].pid, 4321)
        XCTAssertEqual(samples[0].cumulativeBytesIn, 50_000)
        XCTAssertEqual(samples[1].processName, "Slack")
        XCTAssertEqual(samples[1].pid, 9876)
    }

    func testStreamingMultipleFrames() {
        let parser = NettopStreamParser()
        let lines = [
            ",bytes_in,bytes_out,",
            "Safari.100,1000,500,",
            ",bytes_in,bytes_out,",
            "Safari.100,2500,800,",
            "curl.200,300,100,"
        ]

        let completed = parser.ingest(lines: lines)
        XCTAssertEqual(completed.count, 1)
        XCTAssertEqual(completed[0].count, 1)
        XCTAssertEqual(completed[0][0].cumulativeBytesIn, 1000)

        let finalFrame = parser.flush()
        XCTAssertEqual(finalFrame.count, 2)
        XCTAssertEqual(finalFrame[0].cumulativeBytesIn, 2500)
        XCTAssertEqual(finalFrame[1].pid, 200)
    }

    func testDeltaTrackerEstablishesBaselineThenCalculatesDeltas() {
        let tracker = NettopDeltaTracker()

        // First frame establishes baseline (0 deltas)
        let frame1 = [
            NettopProcessSample(processName: "Safari", pid: 100, cumulativeBytesIn: 10_000, cumulativeBytesOut: 2_000)
        ]
        let deltas1 = tracker.process(frame: frame1)
        XCTAssertEqual(deltas1.count, 1)
        XCTAssertEqual(deltas1[0].deltaBytesIn, 0)
        XCTAssertEqual(deltas1[0].deltaBytesOut, 0)

        // Second frame reports exact delta + newly spawned process
        let frame2 = [
            NettopProcessSample(processName: "Safari", pid: 100, cumulativeBytesIn: 15_500, cumulativeBytesOut: 2_800),
            NettopProcessSample(processName: "curl", pid: 200, cumulativeBytesIn: 4_000, cumulativeBytesOut: 500)
        ]
        let deltas2 = tracker.process(frame: frame2)
        XCTAssertEqual(deltas2.count, 2)
        XCTAssertEqual(deltas2[0].deltaBytesIn, 5_500)
        XCTAssertEqual(deltas2[0].deltaBytesOut, 800)
        XCTAssertEqual(deltas2[1].deltaBytesIn, 4_000)
        XCTAssertEqual(deltas2[1].deltaBytesOut, 500)
    }
}
