import XCTest
@testable import MacFirewall

final class ByteFormatterTests: XCTestCase {
    func testByteCounts() {
        XCTAssertEqual(ByteFormatter.string(fromByteCount: 0), "0 B")
        XCTAssertEqual(ByteFormatter.string(fromByteCount: 512), "512 B")
        XCTAssertEqual(ByteFormatter.string(fromByteCount: 1024), "1.00 KB")
        XCTAssertEqual(ByteFormatter.string(fromByteCount: 1_572_864), "1.50 MB")
    }

    func testSpeedFormatting() {
        XCTAssertEqual(ByteFormatter.speedString(fromBytesPerSecond: 0), "0 B/s")
        XCTAssertEqual(ByteFormatter.speedString(fromBytesPerSecond: 2048), "2.00 KB/s")
        XCTAssertEqual(ByteFormatter.compactSpeedString(fromBytesPerSecond: 2_621_440), "2.5M")
    }
}
