import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

@_silgen_name("proc_pidpath")
private func app_proc_pidpath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer?, _ buffersize: UInt32) -> Int32

/// Resolves numeric PIDs into full `AppIdentity` metadata and caches native macOS application icons.
final class ProcessAppResolver {
    private static let maxPathSize = Int(MAXPATHLEN) * 4

    private let lock = NSLock()
    private var pidCache: [Int32: (identity: AppIdentity, cachedAt: Date)] = [:]
    private let cacheTTL: TimeInterval = 30
    var groupHelperProcessesUnderParentApp: Bool = true

    func resolve(pid: Int32, fallbackName: String) -> AppIdentity {
        let now = Date()
        lock.lock()
        if let entry = pidCache[pid], now.timeIntervalSince(entry.cachedAt) < cacheTTL {
            lock.unlock()
            return entry.identity
        }
        let shouldGroupHelpers = groupHelperProcessesUnderParentApp
        lock.unlock()

        let identity = performResolve(pid: pid, fallbackName: fallbackName, groupHelpers: shouldGroupHelpers)

        lock.lock()
        pidCache[pid] = (identity, now)
        if pidCache.count > 1024 {
            pidCache = pidCache.filter { now.timeIntervalSince($0.value.cachedAt) < cacheTTL }
        }
        lock.unlock()

        return identity
    }

    func invalidateCache() {
        lock.lock()
        pidCache.removeAll()
        lock.unlock()
    }

    /// Resolves an `AppIdentity` directly from a `.app` bundle or executable URL picked by the user.
    static func resolve(appURL: URL) -> AppIdentity {
        if let bundle = Bundle(url: appURL), appURL.pathExtension.lowercased() == "app" {
            let bundleID = bundle.bundleIdentifier
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
            let execPath = bundle.executablePath
            let isSystem = appURL.path.hasPrefix("/System/")
            return AppIdentity(
                identifier: bundleID ?? appURL.path,
                name: name,
                bundleIdentifier: bundleID,
                executablePath: execPath,
                bundlePath: appURL.path,
                isSystemApp: isSystem
            )
        }

        let path = appURL.path
        return AppIdentity(
            identifier: path,
            name: appURL.lastPathComponent,
            bundleIdentifier: nil,
            executablePath: path,
            bundlePath: nil,
            isSystemApp: path.hasPrefix("/System/") || path.hasPrefix("/usr/")
        )
    }

    // MARK: - Private Resolution

    private func performResolve(pid: Int32, fallbackName: String, groupHelpers: Bool) -> AppIdentity {
        let execPath = executablePath(forPID: pid)

        // 1. Try enclosing `.app` bundle (either outermost to group helpers, or innermost for exact helper).
        if let execPath, let bundle = appBundle(forExecutablePath: execPath, outermost: groupHelpers) {
            let bundleID = bundle.bundleIdentifier
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? bundle.bundleURL.deletingPathExtension().lastPathComponent
            let isSystem = bundle.bundlePath.hasPrefix("/System/")
            return AppIdentity(
                identifier: bundleID ?? bundle.bundlePath,
                name: name,
                bundleIdentifier: bundleID,
                executablePath: execPath,
                bundlePath: bundle.bundlePath,
                isSystemApp: isSystem
            )
        }

        // 2. Try NSRunningApplication for GUI apps whose path may not have resolved.
        if let runningApp = NSRunningApplication(processIdentifier: pid) {
            let bundleURL = runningApp.bundleURL
            let bundleID = runningApp.bundleIdentifier
            let name = runningApp.localizedName ?? fallbackName
            let resolvedExec = execPath ?? runningApp.executableURL?.path
            let isSystem = (bundleURL?.path.hasPrefix("/System/") ?? false)
                || (resolvedExec?.hasPrefix("/System/") ?? false)
            return AppIdentity(
                identifier: bundleID ?? resolvedExec ?? fallbackName,
                name: name,
                bundleIdentifier: bundleID,
                executablePath: resolvedExec,
                bundlePath: bundleURL?.path,
                isSystemApp: isSystem
            )
        }

        // 3. Fall back to executable binary / daemon name.
        if let execPath {
            let binaryName = URL(fileURLWithPath: execPath).lastPathComponent
            let isSystem = execPath.hasPrefix("/System/")
                || execPath.hasPrefix("/usr/")
                || execPath.hasPrefix("/sbin/")
                || execPath.hasPrefix("/bin/")
                || execPath.hasPrefix("/Library/Apple/")
            return AppIdentity(
                identifier: execPath,
                name: binaryName.isEmpty ? fallbackName : binaryName,
                bundleIdentifier: nil,
                executablePath: execPath,
                bundlePath: nil,
                isSystemApp: isSystem
            )
        }

        return AppIdentity(
            identifier: fallbackName,
            name: fallbackName,
            bundleIdentifier: nil,
            executablePath: nil,
            bundlePath: nil,
            isSystemApp: true
        )
    }

    private func executablePath(forPID pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Self.maxPathSize)
        let length = app_proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private func appBundle(forExecutablePath execPath: String, outermost: Bool) -> Bundle? {
        var url = URL(fileURLWithPath: execPath)
        var matchedAppURL: URL?

        while url.path != "/" {
            if url.pathExtension.lowercased() == "app" {
                matchedAppURL = url
                if !outermost {
                    break
                }
            }
            url.deleteLastPathComponent()
        }

        guard let appURL = matchedAppURL else { return nil }
        return Bundle(url: appURL)
    }
}

/// Thread-safe in-memory cache for macOS application icons loaded via `NSWorkspace`.
final class AppIconCache {
    static let shared = AppIconCache()

    private let cache = NSCache<NSString, NSImage>()
    private let genericAppIcon: NSImage
    private let daemonIcon: NSImage

    private init() {
        cache.countLimit = 256
        self.genericAppIcon = NSWorkspace.shared.icon(for: .applicationBundle)
        self.daemonIcon = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: "Background Process")
            ?? NSWorkspace.shared.icon(for: .unixExecutable)
    }

    func icon(forPath path: String?, isSystemDaemon: Bool = false) -> NSImage {
        guard let path, !path.isEmpty else {
            return isSystemDaemon ? daemonIcon : genericAppIcon
        }

        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let image: NSImage
        if FileManager.default.fileExists(atPath: path) {
            image = NSWorkspace.shared.icon(forFile: path)
        } else {
            image = isSystemDaemon ? daemonIcon : genericAppIcon
        }
        cache.setObject(image, forKey: key)
        return image
    }
}
