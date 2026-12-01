import Foundation

public enum ByteFormatter {
    private static let units = ["B", "KB", "MB", "GB", "TB", "PB"]
    private static let compactUnits = ["B", "K", "M", "G", "T", "P"]

    /// Formats a byte count into a clean human-readable string (e.g. "1.42 GB", "842 KB").
    public static func string(fromByteCount bytes: UInt64) -> String {
        format(value: Double(bytes), units: units, suffix: "")
    }

    /// Formats a byte rate into a human-readable speed string (e.g. "2.4 MB/s", "0 B/s").
    public static func speedString(fromBytesPerSecond bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 0.5 else {
            return "0 B/s"
        }
        return format(value: bytesPerSecond, units: units, suffix: "/s")
    }

    /// Compact format tailored for the macOS menu bar (e.g. "2.4M", "84K", "0B").
    public static func compactSpeedString(fromBytesPerSecond bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 1 else {
            return "0B"
        }
        var value = bytesPerSecond
        var unitIndex = 0
        while value >= 1024 && unitIndex < compactUnits.count - 1 {
            value /= 1024
            unitIndex += 1
        }
        if unitIndex == 0 {
            return String(format: "%.0f%@", value, compactUnits[unitIndex])
        } else if value >= 100 {
            return String(format: "%.0f%@", value, compactUnits[unitIndex])
        } else if value >= 10 {
            return String(format: "%.1f%@", value, compactUnits[unitIndex])
        } else {
            return String(format: "%.1f%@", value, compactUnits[unitIndex])
        }
    }

    private static func format(value rawValue: Double, units: [String], suffix: String) -> String {
        var value = max(0, rawValue)
        var unitIndex = 0
        while value >= 1024 && unitIndex < units.count - 1 {
            value /= 1024
            unitIndex += 1
        }

        if unitIndex == 0 {
            return String(format: "%.0f %@%@", value, units[unitIndex], suffix)
        } else if value >= 100 {
            return String(format: "%.0f %@%@", value, units[unitIndex], suffix)
        } else if value >= 10 {
            return String(format: "%.1f %@%@", value, units[unitIndex], suffix)
        } else {
            return String(format: "%.2f %@%@", value, units[unitIndex], suffix)
        }
    }
}
