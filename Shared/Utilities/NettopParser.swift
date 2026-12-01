import Foundation

/// A single raw process traffic sample parsed from `nettop -P -x -J bytes_in,bytes_out`.
public struct NettopProcessSample: Equatable, Hashable, Sendable {
    public let processName: String
    public let pid: Int32
    public let cumulativeBytesIn: UInt64
    public let cumulativeBytesOut: UInt64

    public init(
        processName: String,
        pid: Int32,
        cumulativeBytesIn: UInt64,
        cumulativeBytesOut: UInt64
    ) {
        self.processName = processName
        self.pid = pid
        self.cumulativeBytesIn = cumulativeBytesIn
        self.cumulativeBytesOut = cumulativeBytesOut
    }
}

/// Delta bytes transferred for a PID between two consecutive `nettop` frames.
public struct NettopProcessDelta: Equatable, Hashable, Sendable {
    public let processName: String
    public let pid: Int32
    public let deltaBytesIn: UInt64
    public let deltaBytesOut: UInt64

    public init(
        processName: String,
        pid: Int32,
        deltaBytesIn: UInt64,
        deltaBytesOut: UInt64
    ) {
        self.processName = processName
        self.pid = pid
        self.deltaBytesIn = deltaBytesIn
        self.deltaBytesOut = deltaBytesOut
    }
}

/// Stateful streaming parser for macOS `nettop` CSV output.
///
/// Supports both `nettop -P -L 1 -x -J bytes_in,bytes_out` and continuous
/// `nettop -P -L 0 -s 2 -x -J bytes_in,bytes_out` output across macOS versions
/// (whether or not a leading `time` column is included in the header).
public final class NettopStreamParser {
    private var processColumnIndex: Int = 0
    private var bytesInColumnIndex: Int = 1
    private var bytesOutColumnIndex: Int = 2
    private var hasSeenHeader: Bool = false
    private var currentFrame: [NettopProcessSample] = []

    public init() {}

    /// Feeds a chunk of lines and returns any completed frames.
    /// A frame completes whenever a new header line arrives after sample rows.
    public func ingest(lines: [String]) -> [[NettopProcessSample]] {
        var completedFrames: [[NettopProcessSample]] = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if isHeaderLine(line) {
                if hasSeenHeader && !currentFrame.isEmpty {
                    completedFrames.append(currentFrame)
                    currentFrame.removeAll(keepingCapacity: true)
                }
                configureColumns(fromHeader: line)
                hasSeenHeader = true
                continue
            }

            guard hasSeenHeader else { continue }
            if let sample = parseSampleLine(line) {
                currentFrame.append(sample)
            }
        }

        return completedFrames
    }

    /// Flushes any buffered samples (useful for single-shot `-L 1` output or EOF).
    public func flush() -> [NettopProcessSample] {
        let frame = currentFrame
        currentFrame.removeAll(keepingCapacity: true)
        return frame
    }

    /// Convenience helper to parse a complete single-shot `nettop -L 1` output string.
    public static func parseSnapshot(_ output: String) -> [NettopProcessSample] {
        let parser = NettopStreamParser()
        let lines = output.components(separatedBy: .newlines)
        var frames = parser.ingest(lines: lines)
        let trailing = parser.flush()
        if !trailing.isEmpty {
            frames.append(trailing)
        }
        return frames.last ?? []
    }

    private func isHeaderLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("bytes_in") && lower.contains("bytes_out")
    }

    private func configureColumns(fromHeader line: String) {
        let columns = line.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }

        if let inIdx = columns.firstIndex(of: "bytes_in") {
            bytesInColumnIndex = inIdx
        }
        if let outIdx = columns.firstIndex(of: "bytes_out") {
            bytesOutColumnIndex = outIdx
        }

        // On macOS Sonoma/Sequoia, header is typically `time,,bytes_in,bytes_out,` (process at index 1)
        // or `,bytes_in,bytes_out,` (process at index 0).
        if columns.first == "time" {
            processColumnIndex = 1
        } else {
            processColumnIndex = max(0, bytesInColumnIndex - 1)
        }
    }

    private func parseSampleLine(_ line: String) -> NettopProcessSample? {
        let fields = line.split(separator: ",", omittingEmptySubsequences: false)
        let requiredMax = max(processColumnIndex, max(bytesInColumnIndex, bytesOutColumnIndex))
        guard fields.count > requiredMax else { return nil }

        let processField = fields[processColumnIndex].trimmingCharacters(in: .whitespaces)
        guard !processField.isEmpty else { return nil }

        // Process identifier is formatted as `<name>.<pid>`; process name itself may contain dots.
        guard let lastDot = processField.lastIndex(of: ".") else { return nil }
        let pidSubstring = processField[processField.index(after: lastDot)...]
        guard let pid = Int32(pidSubstring), pid > 0 else { return nil }

        let processName = String(processField[..<lastDot]).trimmingCharacters(in: .whitespaces)
        guard !processName.isEmpty else { return nil }

        let bytesInStr = fields[bytesInColumnIndex].trimmingCharacters(in: .whitespaces)
        let bytesOutStr = fields[bytesOutColumnIndex].trimmingCharacters(in: .whitespaces)
        guard let bytesIn = UInt64(bytesInStr), let bytesOut = UInt64(bytesOutStr) else {
            return nil
        }

        return NettopProcessSample(
            processName: processName,
            pid: pid,
            cumulativeBytesIn: bytesIn,
            cumulativeBytesOut: bytesOut
        )
    }
}

/// Converts cumulative per-PID `nettop` counters into non-negative per-interval deltas.
public final class NettopDeltaTracker {
    private struct CounterState {
        var bytesIn: UInt64
        var bytesOut: UInt64
    }

    private var previousByPid: [Int32: CounterState] = [:]
    private var hasEstablishedBaseline = false

    public init() {}

    /// Computes traffic deltas for a newly received `nettop` frame.
    ///
    /// On the very first frame after startup, establishes baselines for existing processes
    /// (reporting 0 delta) so historical kernel counters do not appear as an artificial spike.
    public func process(frame: [NettopProcessSample]) -> [NettopProcessDelta] {
        var deltas: [NettopProcessDelta] = []
        deltas.reserveCapacity(frame.count)

        var seenPids = Set<Int32>()
        seenPids.reserveCapacity(frame.count)

        for sample in frame {
            seenPids.insert(sample.pid)

            let deltaIn: UInt64
            let deltaOut: UInt64

            if let previous = previousByPid[sample.pid] {
                deltaIn = sample.cumulativeBytesIn >= previous.bytesIn
                    ? (sample.cumulativeBytesIn - previous.bytesIn)
                    : sample.cumulativeBytesIn
                deltaOut = sample.cumulativeBytesOut >= previous.bytesOut
                    ? (sample.cumulativeBytesOut - previous.bytesOut)
                    : sample.cumulativeBytesOut
            } else if !hasEstablishedBaseline {
                // First sample: establish baseline without counting pre-launch cumulative traffic.
                deltaIn = 0
                deltaOut = 0
            } else {
                // Newly launched process observed after baseline: count its traffic since spawn.
                deltaIn = sample.cumulativeBytesIn
                deltaOut = sample.cumulativeBytesOut
            }

            previousByPid[sample.pid] = CounterState(
                bytesIn: sample.cumulativeBytesIn,
                bytesOut: sample.cumulativeBytesOut
            )

            deltas.append(
                NettopProcessDelta(
                    processName: sample.processName,
                    pid: sample.pid,
                    deltaBytesIn: deltaIn,
                    deltaBytesOut: deltaOut
                )
            )
        }

        // Prune exited PIDs so recycled PIDs start clean.
        if !previousByPid.isEmpty {
            previousByPid = previousByPid.filter { seenPids.contains($0.key) }
        }
        hasEstablishedBaseline = true

        return deltas
    }

    public func reset() {
        previousByPid.removeAll()
        hasEstablishedBaseline = false
    }
}
