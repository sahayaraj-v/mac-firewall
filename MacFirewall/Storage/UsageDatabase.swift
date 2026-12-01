import Foundation
import SQLite3

private let SQLITE_TRANSIENT_PTR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum UsageDatabaseError: LocalizedError {
    case openFailed(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open usage database: \(msg)"
        case .executionFailed(let msg): return "Database operation failed: \(msg)"
        }
    }
}

/// Thread-safe SQLite3 persistence layer for per-application network usage history,
/// firewall rules, and firewall activity logs.
public final class UsageDatabase {
    private let queue = DispatchQueue(label: "com.macfirewall.database", qos: .utility)
    private var db: OpaquePointer?
    public let databasePath: String

    public init(path: String? = nil) throws {
        let resolvedPath: String
        if let path {
            resolvedPath = path
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let directory = appSupport.appendingPathComponent("MacFirewall", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            resolvedPath = directory.appendingPathComponent("usage.sqlite").path
        }

        self.databasePath = resolvedPath

        var pointer: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(resolvedPath, &pointer, flags, nil)
        guard result == SQLITE_OK, let openedDB = pointer else {
            let message = pointer.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            sqlite3_close(pointer)
            throw UsageDatabaseError.openFailed(message)
        }

        self.db = openedDB
        try configureAndMigrate()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    // MARK: - Setup & Schema

    private func configureAndMigrate() throws {
        try queue.sync {
            try executeRaw("PRAGMA journal_mode = WAL;")
            try executeRaw("PRAGMA synchronous = NORMAL;")
            try executeRaw("PRAGMA foreign_keys = ON;")

            let schemaSQL = """
            CREATE TABLE IF NOT EXISTS apps (
                identifier TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                bundle_identifier TEXT,
                executable_path TEXT,
                bundle_path TEXT,
                is_system_app INTEGER NOT NULL DEFAULT 0,
                first_seen REAL NOT NULL,
                last_seen REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS usage_samples (
                bucket_ts INTEGER NOT NULL,
                app_identifier TEXT NOT NULL,
                bytes_in INTEGER NOT NULL DEFAULT 0,
                bytes_out INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (bucket_ts, app_identifier)
            );

            CREATE INDEX IF NOT EXISTS idx_usage_samples_app_ts
                ON usage_samples (app_identifier, bucket_ts);

            CREATE INDEX IF NOT EXISTS idx_usage_samples_ts
                ON usage_samples (bucket_ts);

            CREATE TABLE IF NOT EXISTS firewall_rules (
                id TEXT PRIMARY KEY,
                app_identifier TEXT NOT NULL UNIQUE,
                app_name TEXT NOT NULL,
                executable_path TEXT,
                action TEXT NOT NULL,
                direction TEXT NOT NULL,
                is_enabled INTEGER NOT NULL DEFAULT 1,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                notes TEXT NOT NULL DEFAULT ''
            );

            CREATE TABLE IF NOT EXISTS firewall_events (
                id TEXT PRIMARY KEY,
                timestamp REAL NOT NULL,
                app_identifier TEXT NOT NULL,
                app_name TEXT NOT NULL,
                executable_path TEXT,
                remote_host TEXT NOT NULL,
                remote_port INTEGER NOT NULL,
                protocol TEXT NOT NULL,
                direction TEXT NOT NULL,
                action TEXT NOT NULL,
                bytes_in INTEGER NOT NULL DEFAULT 0,
                bytes_out INTEGER NOT NULL DEFAULT 0
            );

            CREATE INDEX IF NOT EXISTS idx_firewall_events_ts
                ON firewall_events (timestamp DESC);
            """

            try executeRaw(schemaSQL)
        }
    }

    // MARK: - Traffic Recording

    public struct TrafficDeltaRecord: Sendable {
        public let app: AppIdentity
        public let bytesIn: UInt64
        public let bytesOut: UInt64

        public init(app: AppIdentity, bytesIn: UInt64, bytesOut: UInt64) {
            self.app = app
            self.bytesIn = bytesIn
            self.bytesOut = bytesOut
        }
    }

    /// Persists a batch of per-app byte deltas into 1-minute aggregated buckets in a single transaction.
    public func recordTrafficBatch(_ records: [TrafficDeltaRecord], at timestamp: Date = Date()) {
        guard !records.isEmpty else { return }

        queue.sync {
            guard let db else { return }
            let now = timestamp.timeIntervalSince1970
            let bucketTs = Int64(floor(now / 60.0)) * 60

            guard sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil) == SQLITE_OK else {
                return
            }

            let upsertAppSQL = """
            INSERT INTO apps (identifier, name, bundle_identifier, executable_path, bundle_path, is_system_app, first_seen, last_seen)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
            ON CONFLICT(identifier) DO UPDATE SET
                name = excluded.name,
                bundle_identifier = COALESCE(excluded.bundle_identifier, apps.bundle_identifier),
                executable_path = COALESCE(excluded.executable_path, apps.executable_path),
                bundle_path = COALESCE(excluded.bundle_path, apps.bundle_path),
                is_system_app = excluded.is_system_app,
                last_seen = MAX(apps.last_seen, excluded.last_seen);
            """

            let upsertSampleSQL = """
            INSERT INTO usage_samples (bucket_ts, app_identifier, bytes_in, bytes_out)
            VALUES (?1, ?2, ?3, ?4)
            ON CONFLICT(bucket_ts, app_identifier) DO UPDATE SET
                bytes_in = usage_samples.bytes_in + excluded.bytes_in,
                bytes_out = usage_samples.bytes_out + excluded.bytes_out;
            """

            var appStmt: OpaquePointer?
            var sampleStmt: OpaquePointer?
            defer {
                sqlite3_finalize(appStmt)
                sqlite3_finalize(sampleStmt)
            }

            guard sqlite3_prepare_v2(db, upsertAppSQL, -1, &appStmt, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, upsertSampleSQL, -1, &sampleStmt, nil) == SQLITE_OK else {
                sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
                return
            }

            for record in records {
                sqlite3_reset(appStmt)
                sqlite3_clear_bindings(appStmt)

                bindText(appStmt, index: 1, value: record.app.identifier)
                bindText(appStmt, index: 2, value: record.app.name)
                bindOptionalText(appStmt, index: 3, value: record.app.bundleIdentifier)
                bindOptionalText(appStmt, index: 4, value: record.app.executablePath)
                bindOptionalText(appStmt, index: 5, value: record.app.bundlePath)
                sqlite3_bind_int(appStmt, 6, record.app.isSystemApp ? 1 : 0)
                sqlite3_bind_double(appStmt, 7, now)
                sqlite3_bind_double(appStmt, 8, now)
                sqlite3_step(appStmt)

                if record.bytesIn > 0 || record.bytesOut > 0 {
                    sqlite3_reset(sampleStmt)
                    sqlite3_clear_bindings(sampleStmt)

                    sqlite3_bind_int64(sampleStmt, 1, bucketTs)
                    bindText(sampleStmt, index: 2, value: record.app.identifier)
                    sqlite3_bind_int64(sampleStmt, 3, Int64(bitPattern: min(record.bytesIn, UInt64(Int64.max))))
                    sqlite3_bind_int64(sampleStmt, 4, Int64(bitPattern: min(record.bytesOut, UInt64(Int64.max))))
                    sqlite3_step(sampleStmt)
                }
            }

            sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        }
    }

    // MARK: - Usage Queries

    public func fetchTimeSeries(
        range: HistoryTimeRange,
        appIdentifier: String? = nil,
        referenceDate: Date = Date()
    ) -> [UsageHistoryBucket] {
        queue.sync {
            guard let db else { return [] }
            let bucketWidth = range.bucketIntervalSeconds
            let startTs: Int64 = range.startDate(relativeTo: referenceDate).map { Int64($0.timeIntervalSince1970) } ?? 0

            let sql: String
            if appIdentifier != nil {
                sql = """
                SELECT (bucket_ts / ?1) * ?1 AS grouped_ts,
                       SUM(bytes_in) AS sum_in,
                       SUM(bytes_out) AS sum_out
                FROM usage_samples
                WHERE bucket_ts >= ?2 AND app_identifier = ?3
                GROUP BY grouped_ts
                ORDER BY grouped_ts ASC;
                """
            } else {
                sql = """
                SELECT (bucket_ts / ?1) * ?1 AS grouped_ts,
                       SUM(bytes_in) AS sum_in,
                       SUM(bytes_out) AS sum_out
                FROM usage_samples
                WHERE bucket_ts >= ?2
                GROUP BY grouped_ts
                ORDER BY grouped_ts ASC;
                """
            }

            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

            sqlite3_bind_int64(stmt, 1, bucketWidth)
            sqlite3_bind_int64(stmt, 2, startTs)
            if let appIdentifier {
                bindText(stmt, index: 3, value: appIdentifier)
            }

            var results: [UsageHistoryBucket] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let ts = sqlite3_column_int64(stmt, 0)
                let bytesIn = UInt64(max(0, sqlite3_column_int64(stmt, 1)))
                let bytesOut = UInt64(max(0, sqlite3_column_int64(stmt, 2)))
                results.append(
                    UsageHistoryBucket(
                        timestamp: Date(timeIntervalSince1970: TimeInterval(ts)),
                        appIdentifier: appIdentifier,
                        bytesIn: bytesIn,
                        bytesOut: bytesOut
                    )
                )
            }
            return results
        }
    }

    public func fetchAppSummaries(
        range: HistoryTimeRange,
        referenceDate: Date = Date()
    ) -> [AppUsageSummary] {
        queue.sync {
            guard let db else { return [] }
            let startTs: Int64 = range.startDate(relativeTo: referenceDate).map { Int64($0.timeIntervalSince1970) } ?? 0

            let sql = """
            SELECT a.identifier,
                   a.name,
                   a.bundle_path,
                   a.executable_path,
                   a.is_system_app,
                   COALESCE(SUM(u.bytes_in), 0) AS total_in,
                   COALESCE(SUM(u.bytes_out), 0) AS total_out,
                   a.first_seen,
                   a.last_seen
            FROM apps a
            LEFT JOIN usage_samples u
                ON u.app_identifier = a.identifier AND u.bucket_ts >= ?1
            GROUP BY a.identifier
            HAVING total_in > 0 OR total_out > 0
            ORDER BY (total_in + total_out) DESC;
            """

            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

            sqlite3_bind_int64(stmt, 1, startTs)

            var results: [AppUsageSummary] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let identifier = columnText(stmt, index: 0),
                      let name = columnText(stmt, index: 1) else {
                    continue
                }
                let bundlePath = columnText(stmt, index: 2)
                let execPath = columnText(stmt, index: 3)
                let isSystem = sqlite3_column_int(stmt, 4) != 0
                let totalIn = UInt64(max(0, sqlite3_column_int64(stmt, 5)))
                let totalOut = UInt64(max(0, sqlite3_column_int64(stmt, 6)))
                let firstSeen = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
                let lastSeen = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))

                results.append(
                    AppUsageSummary(
                        appIdentifier: identifier,
                        appName: name,
                        bundlePath: bundlePath,
                        executablePath: execPath,
                        isSystemApp: isSystem,
                        totalBytesIn: totalIn,
                        totalBytesOut: totalOut,
                        firstSeen: firstSeen,
                        lastSeen: lastSeen
                    )
                )
            }
            return results
        }
    }

    public func fetchAllKnownApps() -> [AppIdentity] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT identifier, name, bundle_identifier, executable_path, bundle_path, is_system_app
            FROM apps
            ORDER BY last_seen DESC;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

            var apps: [AppIdentity] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let identifier = columnText(stmt, index: 0),
                      let name = columnText(stmt, index: 1) else { continue }
                apps.append(
                    AppIdentity(
                        identifier: identifier,
                        name: name,
                        bundleIdentifier: columnText(stmt, index: 2),
                        executablePath: columnText(stmt, index: 3),
                        bundlePath: columnText(stmt, index: 4),
                        isSystemApp: sqlite3_column_int(stmt, 5) != 0
                    )
                )
            }
            return apps
        }
    }

    public func fetchAllTimeTotalsByApp() -> [String: (bytesIn: UInt64, bytesOut: UInt64)] {
        queue.sync {
            guard let db else { return [:] }
            let sql = """
            SELECT app_identifier, SUM(bytes_in), SUM(bytes_out)
            FROM usage_samples
            GROUP BY app_identifier;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }

            var totals: [String: (UInt64, UInt64)] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let appID = columnText(stmt, index: 0) else { continue }
                let bytesIn = UInt64(max(0, sqlite3_column_int64(stmt, 1)))
                let bytesOut = UInt64(max(0, sqlite3_column_int64(stmt, 2)))
                totals[appID] = (bytesIn, bytesOut)
            }
            return totals
        }
    }

    public func fetchTotalUsage(since date: Date) -> (bytesIn: UInt64, bytesOut: UInt64) {
        queue.sync {
            guard let db else { return (0, 0) }
            let startTs = Int64(date.timeIntervalSince1970)
            let sql = """
            SELECT COALESCE(SUM(bytes_in), 0), COALESCE(SUM(bytes_out), 0)
            FROM usage_samples
            WHERE bucket_ts >= ?1;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return (0, 0) }
            sqlite3_bind_int64(stmt, 1, startTs)

            if sqlite3_step(stmt) == SQLITE_ROW {
                let bytesIn = UInt64(max(0, sqlite3_column_int64(stmt, 0)))
                let bytesOut = UInt64(max(0, sqlite3_column_int64(stmt, 1)))
                return (bytesIn, bytesOut)
            }
            return (0, 0)
        }
    }

    // MARK: - Firewall Rules

    public func fetchRules() -> [FirewallRule] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT id, app_identifier, app_name, executable_path, action, direction, is_enabled, created_at, updated_at, notes
            FROM firewall_rules
            ORDER BY updated_at DESC;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

            var rules: [FirewallRule] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idStr = columnText(stmt, index: 0),
                      let uuid = UUID(uuidString: idStr),
                      let appID = columnText(stmt, index: 1),
                      let appName = columnText(stmt, index: 2),
                      let actionStr = columnText(stmt, index: 4),
                      let action = RuleAction(rawValue: actionStr),
                      let dirStr = columnText(stmt, index: 5),
                      let direction = RuleDirection(rawValue: dirStr) else {
                    continue
                }
                let execPath = columnText(stmt, index: 3)
                let isEnabled = sqlite3_column_int(stmt, 6) != 0
                let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
                let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
                let notes = columnText(stmt, index: 9) ?? ""

                rules.append(
                    FirewallRule(
                        id: uuid,
                        appIdentifier: appID,
                        appName: appName,
                        executablePath: execPath,
                        action: action,
                        direction: direction,
                        isEnabled: isEnabled,
                        createdAt: createdAt,
                        updatedAt: updatedAt,
                        notes: notes
                    )
                )
            }
            return rules
        }
    }

    public func upsertRule(_ rule: FirewallRule) {
        queue.sync {
            guard let db else { return }
            let sql = """
            INSERT INTO firewall_rules (id, app_identifier, app_name, executable_path, action, direction, is_enabled, created_at, updated_at, notes)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
            ON CONFLICT(app_identifier) DO UPDATE SET
                app_name = excluded.app_name,
                executable_path = COALESCE(excluded.executable_path, firewall_rules.executable_path),
                action = excluded.action,
                direction = excluded.direction,
                is_enabled = excluded.is_enabled,
                updated_at = excluded.updated_at,
                notes = excluded.notes;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }

            bindText(stmt, index: 1, value: rule.id.uuidString)
            bindText(stmt, index: 2, value: rule.appIdentifier)
            bindText(stmt, index: 3, value: rule.appName)
            bindOptionalText(stmt, index: 4, value: rule.executablePath)
            bindText(stmt, index: 5, value: rule.action.rawValue)
            bindText(stmt, index: 6, value: rule.direction.rawValue)
            sqlite3_bind_int(stmt, 7, rule.isEnabled ? 1 : 0)
            sqlite3_bind_double(stmt, 8, rule.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 9, rule.updatedAt.timeIntervalSince1970)
            bindText(stmt, index: 10, value: rule.notes)
            sqlite3_step(stmt)
        }
    }

    public func deleteRule(appIdentifier: String) {
        queue.sync {
            guard let db else { return }
            let sql = "DELETE FROM firewall_rules WHERE app_identifier = ?1;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            bindText(stmt, index: 1, value: appIdentifier)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Firewall Events

    public func recordFirewallEvent(_ event: FirewallEvent) {
        queue.sync {
            guard let db else { return }
            let sql = """
            INSERT OR REPLACE INTO firewall_events
                (id, timestamp, app_identifier, app_name, executable_path, remote_host, remote_port, protocol, direction, action, bytes_in, bytes_out)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12);
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }

            bindText(stmt, index: 1, value: event.id.uuidString)
            sqlite3_bind_double(stmt, 2, event.timestamp.timeIntervalSince1970)
            bindText(stmt, index: 3, value: event.appIdentifier)
            bindText(stmt, index: 4, value: event.appName)
            bindOptionalText(stmt, index: 5, value: event.executablePath)
            bindText(stmt, index: 6, value: event.remoteHost)
            sqlite3_bind_int(stmt, 7, Int32(event.remotePort))
            bindText(stmt, index: 8, value: event.protocolName)
            bindText(stmt, index: 9, value: event.direction.rawValue)
            bindText(stmt, index: 10, value: event.action.rawValue)
            sqlite3_bind_int64(stmt, 11, Int64(bitPattern: min(event.bytesIn, UInt64(Int64.max))))
            sqlite3_bind_int64(stmt, 12, Int64(bitPattern: min(event.bytesOut, UInt64(Int64.max))))
            sqlite3_step(stmt)
        }
    }

    public func fetchFirewallEvents(limit: Int = 250, appIdentifier: String? = nil) -> [FirewallEvent] {
        queue.sync {
            guard let db else { return [] }
            let sql: String
            if appIdentifier != nil {
                sql = """
                SELECT id, timestamp, app_identifier, app_name, executable_path, remote_host, remote_port, protocol, direction, action, bytes_in, bytes_out
                FROM firewall_events
                WHERE app_identifier = ?1
                ORDER BY timestamp DESC
                LIMIT ?2;
                """
            } else {
                sql = """
                SELECT id, timestamp, app_identifier, app_name, executable_path, remote_host, remote_port, protocol, direction, action, bytes_in, bytes_out
                FROM firewall_events
                ORDER BY timestamp DESC
                LIMIT ?1;
                """
            }

            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

            if let appIdentifier {
                bindText(stmt, index: 1, value: appIdentifier)
                sqlite3_bind_int(stmt, 2, Int32(limit))
            } else {
                sqlite3_bind_int(stmt, 1, Int32(limit))
            }

            var events: [FirewallEvent] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idStr = columnText(stmt, index: 0),
                      let uuid = UUID(uuidString: idStr),
                      let appID = columnText(stmt, index: 2),
                      let appName = columnText(stmt, index: 3),
                      let remoteHost = columnText(stmt, index: 5),
                      let proto = columnText(stmt, index: 7),
                      let dirStr = columnText(stmt, index: 8),
                      let direction = RuleDirection(rawValue: dirStr),
                      let actStr = columnText(stmt, index: 9),
                      let action = RuleAction(rawValue: actStr) else {
                    continue
                }
                events.append(
                    FirewallEvent(
                        id: uuid,
                        timestamp: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                        appIdentifier: appID,
                        appName: appName,
                        executablePath: columnText(stmt, index: 4),
                        remoteHost: remoteHost,
                        remotePort: Int(sqlite3_column_int(stmt, 6)),
                        protocolName: proto,
                        direction: direction,
                        action: action,
                        bytesIn: UInt64(max(0, sqlite3_column_int64(stmt, 10))),
                        bytesOut: UInt64(max(0, sqlite3_column_int64(stmt, 11)))
                    )
                )
            }
            return events
        }
    }

    public func clearFirewallEvents() {
        queue.sync {
            _ = try? executeRaw("DELETE FROM firewall_events;")
        }
    }

    // MARK: - Maintenance & Export

    public func pruneHistory(olderThanDays days: Int, referenceDate: Date = Date()) {
        guard days > 0 else { return }
        let cutoff = referenceDate.addingTimeInterval(-TimeInterval(days) * 86400).timeIntervalSince1970

        queue.sync {
            guard let db else { return }
            var stmt1: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM usage_samples WHERE bucket_ts < ?1;", -1, &stmt1, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt1, 1, Int64(cutoff))
                sqlite3_step(stmt1)
            }
            sqlite3_finalize(stmt1)

            var stmt2: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM firewall_events WHERE timestamp < ?1;", -1, &stmt2, nil) == SQLITE_OK {
                sqlite3_bind_double(stmt2, 1, cutoff)
                sqlite3_step(stmt2)
            }
            sqlite3_finalize(stmt2)
        }
    }

    public func clearAllUsageHistory() {
        queue.sync {
            _ = try? executeRaw("DELETE FROM usage_samples;")
            _ = try? executeRaw("VACUUM;")
        }
    }

    public func databaseFileSizeBytes() -> UInt64 {
        guard databasePath != ":memory:",
              let attrs = try? FileManager.default.attributesOfItem(atPath: databasePath),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.uint64Value
    }

    public func exportUsageCSV(range: HistoryTimeRange, referenceDate: Date = Date()) -> String {
        let summaries = fetchAppSummaries(range: range, referenceDate: referenceDate)
        let iso = ISO8601DateFormatter()
        var lines = ["App Name,App Identifier,Downloaded (Bytes),Uploaded (Bytes),Total (Bytes),First Seen,Last Seen"]
        for item in summaries {
            let escapedName = csvEscape(item.appName)
            let escapedID = csvEscape(item.appIdentifier)
            lines.append(
                "\(escapedName),\(escapedID),\(item.totalBytesIn),\(item.totalBytesOut),\(item.totalBytes),\(iso.string(from: item.firstSeen)),\(iso.string(from: item.lastSeen))"
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Private SQLite Helpers

    private func executeRaw(_ sql: String) throws {
        guard let db else { return }
        var errMsg: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if code != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? "SQLite error \(code)"
            sqlite3_free(errMsg)
            throw UsageDatabaseError.executionFailed(message)
        }
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, (value as NSString).utf8String, -1, SQLITE_TRANSIENT_PTR)
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value {
            bindText(stmt, index: index, value: value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }

    private func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return value
    }
}
