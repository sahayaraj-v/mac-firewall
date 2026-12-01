import Foundation
import os.log

struct NetworkMonitorUpdate: Sendable {
    let snapshots: [AppTrafficSnapshot]
    let totalBytesInPerSecond: Double
    let totalBytesOutPerSecond: Double
    let deltaRecords: [UsageDatabase.TrafficDeltaRecord]
    let timestamp: Date
}

/// Streams real-time per-process network usage from macOS `/usr/bin/nettop`,
/// groups traffic by application, and calculates live download/upload speeds.
final class NetworkMonitorService {
    private let logger = Logger(subsystem: "com.macfirewall.app", category: "NetworkMonitorService")
    private let workQueue = DispatchQueue(label: "com.macfirewall.netmonitor", qos: .utility)

    private let resolver: ProcessAppResolver
    private let parser = NettopStreamParser()
    private let deltaTracker = NettopDeltaTracker()

    private var process: Process?
    private var outputPipe: Pipe?
    private var lineBuffer = ""
    private var isRunning = false
    private var samplingIntervalSeconds: Int = 2
    private var lastFrameTimestamp: Date?

    private var sessionTotalsByApp: [String: (inBytes: UInt64, outBytes: UInt64)] = [:]
    private var knownAppsByID: [String: AppIdentity] = [:]
    private var lastSeenByApp: [String: Date] = [:]
    private var activeConnectionsByPid: [Int32: Int] = [:]
    private var lastConnectionSampleDate: Date = .distantPast

    var onUpdate: ((NetworkMonitorUpdate) -> Void)?

    init(resolver: ProcessAppResolver) {
        self.resolver = resolver
    }

    deinit {
        stop()
    }

    func start(intervalSeconds: Int = 2) {
        workQueue.async { [weak self] in
            guard let self else { return }
            self.samplingIntervalSeconds = max(1, min(intervalSeconds, 10))
            if self.isRunning {
                self.restartProcessLocked()
                return
            }
            self.isRunning = true
            self.launchNettopLocked()
        }
    }

    func stop() {
        workQueue.sync {
            isRunning = false
            terminateProcessLocked()
        }
    }

    func updateSamplingInterval(_ seconds: Int) {
        let clamped = max(1, min(seconds, 10))
        workQueue.async { [weak self] in
            guard let self, self.samplingIntervalSeconds != clamped else { return }
            self.samplingIntervalSeconds = clamped
            if self.isRunning {
                self.restartProcessLocked()
            }
        }
    }

    func setGroupHelperProcesses(_ group: Bool) {
        workQueue.async { [weak self] in
            self?.resolver.groupHelperProcessesUnderParentApp = group
            self?.resolver.invalidateCache()
        }
    }

    func resetSessionCounters() {
        workQueue.async { [weak self] in
            self?.sessionTotalsByApp.removeAll()
        }
    }

    // MARK: - Subprocess Management

    private func restartProcessLocked() {
        terminateProcessLocked()
        lineBuffer.removeAll(keepingCapacity: true)
        deltaTracker.reset()
        lastFrameTimestamp = nil
        launchNettopLocked()
    }

    private func terminateProcessLocked() {
        if let pipe = outputPipe {
            pipe.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForReading.close()
        }
        outputPipe = nil

        if let proc = process {
            proc.terminationHandler = nil
            if proc.isRunning {
                proc.terminate()
            }
        }
        process = nil
    }

    private func launchNettopLocked() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        // -P: collapse sockets per process
        // -L 0: stream CSV frames indefinitely
        // -s <N>: sampling interval in seconds
        // -x: exact byte counts (no KiB/MiB suffixes)
        // -J bytes_in,bytes_out: only output required columns
        proc.arguments = [
            "-P",
            "-L", "0",
            "-s", "\(samplingIntervalSeconds)",
            "-x",
            "-J", "bytes_in,bytes_out"
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.workQueue.async {
                self?.handleIncomingDataLocked(data)
            }
        }

        proc.terminationHandler = { [weak self] terminatedProc in
            self?.workQueue.async {
                guard let self, self.isRunning, self.process === terminatedProc else { return }
                self.logger.warning("nettop exited unexpectedly (status=\(terminatedProc.terminationStatus)); restarting in 3s.")
                self.terminateProcessLocked()
                self.workQueue.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                    guard let self, self.isRunning else { return }
                    self.launchNettopLocked()
                }
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.outputPipe = stdoutPipe
            logger.info("Started nettop monitor (interval=\(self.samplingIntervalSeconds)s).")
        } catch {
            logger.error("Failed to launch /usr/bin/nettop: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Parsing & Aggregation

    private func handleIncomingDataLocked(_ data: Data) {
        guard let chunk = String(data: data, encoding: .utf8), !chunk.isEmpty else { return }
        lineBuffer.append(chunk)

        var completeLines: [String] = []
        while let newlineRange = lineBuffer.range(of: "\n") {
            let line = String(lineBuffer[..<newlineRange.lowerBound])
            completeLines.append(line)
            lineBuffer.removeSubrange(..<newlineRange.upperBound)
        }

        guard !completeLines.isEmpty else { return }
        let frames = parser.ingest(lines: completeLines)
        for frame in frames {
            processFrameLocked(frame)
        }
    }

    private func processFrameLocked(_ frame: [NettopProcessSample]) {
        let now = Date()
        let elapsed: Double
        if let last = lastFrameTimestamp {
            elapsed = max(0.5, now.timeIntervalSince(last))
        } else {
            elapsed = Double(samplingIntervalSeconds)
        }
        lastFrameTimestamp = now

        // Refresh per-PID open network socket counts every ~6 seconds without heavy overhead.
        if now.timeIntervalSince(lastConnectionSampleDate) >= 6.0 {
            lastConnectionSampleDate = now
            refreshConnectionCountsAsync()
        }

        let pidDeltas = deltaTracker.process(frame: frame)

        struct AppBucket {
            var identity: AppIdentity
            var deltaIn: UInt64 = 0
            var deltaOut: UInt64 = 0
            var pids: [Int32] = []
            var connections: Int = 0
        }

        var groupedByApp: [String: AppBucket] = [:]
        var totalDeltaIn: UInt64 = 0
        var totalDeltaOut: UInt64 = 0

        for item in pidDeltas {
            let identity = resolver.resolve(pid: item.pid, fallbackName: item.processName)
            let connCount = activeConnectionsByPid[item.pid] ?? 0

            if var existing = groupedByApp[identity.identifier] {
                existing.deltaIn &+= item.deltaBytesIn
                existing.deltaOut &+= item.deltaBytesOut
                existing.pids.append(item.pid)
                existing.connections += connCount
                groupedByApp[identity.identifier] = existing
            } else {
                groupedByApp[identity.identifier] = AppBucket(
                    identity: identity,
                    deltaIn: item.deltaBytesIn,
                    deltaOut: item.deltaBytesOut,
                    pids: [item.pid],
                    connections: connCount
                )
            }

            totalDeltaIn &+= item.deltaBytesIn
            totalDeltaOut &+= item.deltaBytesOut
        }

        var deltaRecords: [UsageDatabase.TrafficDeltaRecord] = []
        deltaRecords.reserveCapacity(groupedByApp.count)

        for (appID, bucket) in groupedByApp {
            knownAppsByID[appID] = bucket.identity
            lastSeenByApp[appID] = now

            var session = sessionTotalsByApp[appID] ?? (0, 0)
            session.inBytes &+= bucket.deltaIn
            session.outBytes &+= bucket.deltaOut
            sessionTotalsByApp[appID] = session

            deltaRecords.append(
                UsageDatabase.TrafficDeltaRecord(
                    app: bucket.identity,
                    bytesIn: bucket.deltaIn,
                    bytesOut: bucket.deltaOut
                )
            )
        }

        var snapshots: [AppTrafficSnapshot] = []
        snapshots.reserveCapacity(knownAppsByID.count)

        for (appID, identity) in knownAppsByID {
            let bucket = groupedByApp[appID]
            let session = sessionTotalsByApp[appID] ?? (0, 0)
            let speedIn = Double(bucket?.deltaIn ?? 0) / elapsed
            let speedOut = Double(bucket?.deltaOut ?? 0) / elapsed

            snapshots.append(
                AppTrafficSnapshot(
                    app: identity,
                    bytesInPerSecond: speedIn,
                    bytesOutPerSecond: speedOut,
                    sessionBytesIn: session.inBytes,
                    sessionBytesOut: session.outBytes,
                    totalHistoricalBytesIn: 0,
                    totalHistoricalBytesOut: 0,
                    activePids: bucket?.pids ?? [],
                    activeConnections: bucket?.connections ?? 0,
                    lastSeen: lastSeenByApp[appID] ?? now
                )
            )
        }

        let update = NetworkMonitorUpdate(
            snapshots: snapshots,
            totalBytesInPerSecond: Double(totalDeltaIn) / elapsed,
            totalBytesOutPerSecond: Double(totalDeltaOut) / elapsed,
            deltaRecords: deltaRecords,
            timestamp: now
        )
        onUpdate?(update)
    }

    private func refreshConnectionCountsAsync() {
        DispatchQueue.global(qos: .background).async { [weak self] in
            let counts = Self.sampleOpenNetworkSocketCounts()
            self?.workQueue.async {
                self?.activeConnectionsByPid = counts
            }
        }
    }

    /// Lightweight one-shot `lsof -i -n -P -F p` to count active network sockets per PID.
    private static func sampleOpenNetworkSocketCounts() -> [Int32: Int] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-i", "-n", "-P", "-F", "pf"]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return [:]
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return [:] }
        var counts: [Int32: Int] = [:]
        var currentPid: Int32?

        for line in output.split(separator: "\n") {
            if line.hasPrefix("p"), let pid = Int32(line.dropFirst()) {
                currentPid = pid
            } else if line.hasPrefix("f"), let pid = currentPid {
                counts[pid, default: 0] += 1
            }
        }
        return counts
    }
}
