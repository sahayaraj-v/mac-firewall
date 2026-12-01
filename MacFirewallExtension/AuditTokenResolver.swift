import Darwin
import Foundation
import Security

@_silgen_name("proc_pidpath")
private func darwin_proc_pidpath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer?, _ buffersize: UInt32) -> Int32

struct ResolvedFlowApp: Sendable {
    let appIdentifier: String
    let appName: String
    let executablePath: String?
    let pid: Int32?
}

/// Resolves an `NEFilterFlow`'s audit token and `sourceAppIdentifier` into an application identity.
enum AuditTokenResolver {
    private static let maxPathSize = Int(MAXPATHLEN) * 4

    static func resolve(auditTokenData: Data?, fallbackSourceIdentifier: String?) -> ResolvedFlowApp {
        var pid: Int32?
        var executablePath: String?
        var signingIdentifier: String?

        if let tokenData = auditTokenData, tokenData.count == MemoryLayout<audit_token_t>.size {
            let token: audit_token_t = tokenData.withUnsafeBytes { rawBuffer in
                rawBuffer.load(as: audit_token_t.self)
            }
            // In XNU's audit_token_t (val[8]), val.5 is the process ID (pid_t).
            let extractedPid = Int32(bitPattern: token.val.5)
            if extractedPid > 0 {
                pid = extractedPid
                executablePath = pathForPID(extractedPid)
            }
            signingIdentifier = codeSigningIdentifier(forAuditTokenData: tokenData)
        }

        // Attempt to walk up to the enclosing `.app` bundle (so helper processes match their parent app).
        if let execPath = executablePath,
           let parentBundle = enclosingAppBundle(forExecutablePath: execPath) {
            let bundleID = parentBundle.bundleIdentifier
            let displayName = (parentBundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (parentBundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? parentBundle.bundleURL.deletingPathExtension().lastPathComponent
            let identifier = bundleID ?? parentBundle.bundlePath
            return ResolvedFlowApp(
                appIdentifier: identifier,
                appName: displayName,
                executablePath: execPath,
                pid: pid
            )
        }

        let normalizedSource = normalizeSourceAppIdentifier(fallbackSourceIdentifier)
        let identifier = normalizedSource ?? signingIdentifier ?? executablePath ?? "unknown.process"
        let appName: String
        if let execPath = executablePath {
            appName = URL(fileURLWithPath: execPath).lastPathComponent
        } else if let source = normalizedSource {
            appName = source.split(separator: ".").last.map(String.init) ?? source
        } else {
            appName = "Unknown Process"
        }

        return ResolvedFlowApp(
            appIdentifier: identifier,
            appName: appName,
            executablePath: executablePath,
            pid: pid
        )
    }

    private static func pathForPID(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: maxPathSize)
        let length = darwin_proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func codeSigningIdentifier(forAuditTokenData tokenData: Data) -> String? {
        var guestCode: SecCode?
        let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        let status = SecCodeCopyGuestWithAttributes(nil, attributes, [], &guestCode)
        guard status == errSecSuccess, let code = guestCode else { return nil }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let resolvedStaticCode = staticCode else {
            return nil
        }

        var infoCF: CFDictionary?
        let flags = SecCSFlags(rawValue: UInt32(kSecCSSigningInformation))
        guard SecCodeCopySigningInformation(resolvedStaticCode, flags, &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else {
            return nil
        }

        return info[kSecCodeInfoIdentifier as String] as? String
    }

    /// Strips Apple's `<TeamID>.` prefix from `NEFilterFlow.sourceAppIdentifier` if present.
    private static func normalizeSourceAppIdentifier(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        // Format is often `.com.apple.Safari` or `ABCDE12345.com.example.App`.
        if raw.hasPrefix(".") {
            return String(raw.dropFirst())
        }
        let parts = raw.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2 && parts[0].count == 10 && parts[0].allSatisfy({ $0.isUppercase || $0.isNumber }) {
            return String(parts[1])
        }
        return raw
    }

    /// Finds the outermost `.app` bundle containing `execPath` (grouping embedded helper apps under their host app).
    private static func enclosingAppBundle(forExecutablePath execPath: String) -> Bundle? {
        var url = URL(fileURLWithPath: execPath)
        var outermostAppURL: URL?

        while url.path != "/" {
            if url.pathExtension.lowercased() == "app" {
                outermostAppURL = url
            }
            url.deleteLastPathComponent()
        }

        guard let appURL = outermostAppURL else { return nil }
        return Bundle(url: appURL)
    }
}
