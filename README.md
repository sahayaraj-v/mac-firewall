# MacFirewall

A native macOS (SwiftUI + NetworkExtension) application that monitors live per-application network bandwidth, records historical usage in SQLite, blocks or allows apps at the kernel socket layer, and runs quietly in the background minimized to the macOS menu bar.

> [!NOTE]
> **Vibecoded Project Disclaimer:** This app was largely **vibecoded** (built with AI assistance). It is an experimental, hobbyist project provided **as-is** without warranty. Because it interacts with macOS networking and System Extensions, please review the source code before trusting it in security-critical or production environments. Bug reports, audits, and PRs are welcome!

---

## Features

- **Per-Application Live Network Usage**
  - Streams live download and upload speeds (`bytes_in` / `bytes_out`) per process from macOS `nettop` and resolves every PID to its parent `.app` bundle, bundle identifier, executable path, and native app icon.
  - Optionally groups helper processes (e.g., Chrome renderers, WebKit networking, Electron helpers) under their parent application.
  - Displays active socket connection counts per app.
- **Usage History & Analytics (SQLite)**
  - Persists minute-bucketed per-app bandwidth locally to `~/Library/Application Support/MacFirewall/usage.sqlite` (WAL mode, zero external dependencies).
  - Interactive Swift Charts timelines across **1H**, **24H**, **7D**, **30D**, and **All Time**, filterable by individual app.
  - Per-application usage breakdown, configurable retention period (7–365 days), and one-click **CSV Export**.
- **Per-App Firewall (`NEFilterDataProvider` System Extension)**
  - Kernel-connected `NetworkExtension` System Extension (`MacFirewallExtension`) inspects TCP/UDP flows via `sourceAppAuditToken` and enforces **Allow / Block** rules per application (Inbound, Outbound, or Both).
  - Supports **Allow by Default (Blocklist)** and **Block by Default (Allowlist)** policies, with an optional safety guard for essential macOS daemons (`mDNSResponder`, `configd`, `trustd`).
  - Real-time **Activity Log** streaming blocked and allowed connection decisions from the extension over XPC.
- **Background Operation & Menu Bar Mode**
  - Lives in the macOS menu bar with customizable display (**Shield Icon + Live Speed**, **Shield Icon Only**, or **Live Speed Only**).
  - Left-click opens a quick popover with live throughput sparkline, top active apps, and 1-click Allow/Block buttons; right-click opens quick actions.
  - Closing the main window (`×` or `⇧⌘M`) hides the window and switches the app to `.accessory` mode (removed from the Dock) while continuing to monitor and filter in the background.
  - Built-in **Launch at Login** via `SMAppService`.

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│                         MacFirewall.app (Host)                          │
│                                                                         │
│  SwiftUI UI (MainWindow + NSStatusItem Menu Bar Popover)                │
│     │                                                                   │
│  AppState (@MainActor ObservableObject)                                 │
│     ├── NetworkMonitorService (/usr/bin/nettop + lsof + proc_pidpath)   │
│     ├── UsageDatabase (SQLite3 WAL: apps, usage_samples, rules, events) │
│     ├── SystemExtensionManager (OSSystemExtensionManager + NEFilterMgr) │
│     ├── FirewallIPCClient (NSXPCConnection) ◄───────────────────────┐   │
│     └── LaunchAtLoginManager (SMAppService)                         │   │
└─────────────────────────────────────────────────────────────────────┼───┘
                                                                      │ XPC
┌─────────────────────────────────────────────────────────────────────▼───┐
│               MacFirewallExtension.systemextension (SYSX)               │
│                                                                         │
│  FilterDataProvider (NEFilterDataProvider)                              │
│     ├── AuditTokenResolver (audit_token_t -> PID -> .app Bundle / Sec)  │
│     ├── FirewallRuleEngine (Shared rule evaluator)                      │
│     └── IPCServer (NSXPCListener)                                       │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Requirements

- **macOS 14.0+ (Sonoma / Sequoia)**
- **Xcode 15.4+ or Xcode 16+**
- **For Full Kernel-Level Firewall Blocking:** A paid Apple Developer Program account (required by macOS to sign `com.apple.developer.system-extension.install` and `com.apple.developer.networking.networkextension` entitlements).
- **For Local Monitoring & History (No Paid Account Needed):** Use the included **`MacFirewall (Local Dev)`** scheme for ad-hoc local builds with zero signing configuration!

---

## Quick Start

### Option A: Immediate Local Run (No Apple Developer Account Required)

1. Open `MacFirewall.xcodeproj` in Xcode.
2. Select the **`MacFirewall (Local Dev)`** scheme in Xcode's top scheme selector.
3. Press **⌘R** to build and run.

In Local Dev mode, live per-app network monitoring, SQLite usage history charts, CSV export, rule management, and menu bar background mode all run immediately.

### Option B: Full Kernel Firewall Mode (System Extension Enabled)

1. Open `Config/Signing.xcconfig` (or create a gitignored `Config/Local.xcconfig`) and set your Apple Developer Team ID and unique bundle identifier:
   ```xcconfig
   DEVELOPMENT_TEAM = YOUR_TEAM_ID
   APP_BUNDLE_ID = com.yourdomain.macfirewall
   ```
2. Open `MacFirewall.xcodeproj` in Xcode and select the **`MacFirewall`** scheme.
3. Build and archive/run the app (note: macOS requires apps that install System Extensions to be launched from `/Applications` — copy `MacFirewall.app` into `/Applications` before activating the extension).
4. In MacFirewall, click **Activate Firewall Extension** (in Overview, Firewall Rules, or Settings).
5. Approve the system extension in **System Settings → Privacy & Security** and allow the Network Filter prompt.

---

## Running Unit Tests

In Xcode, select either scheme (`MacFirewall (Local Dev)` or `MacFirewall`) and press **⌘U** to run `MacFirewallTests` covering:
- `NettopParserTests` (CSV header variants, dotted process names, streaming frames, baseline/delta tracking)
- `FirewallRuleEngineTests` (blocklist/allowlist evaluation, directional rules, essential daemon protection, disabled bypass)
- `UsageDatabaseTests` (SQLite minute-bucket aggregation, summaries, CSV export, rules CRUD)
- `ByteFormatterTests` (byte counts, speeds, compact menu bar labels)

---

## Building a `.dmg` Installer

### Local macOS Build
Run the build script on any Mac with Xcode installed:

```bash
# Ad-hoc Universal Binary (arm64 + x86_64) without an Apple Developer account:
./scripts/build_dmg.sh --test

# Signed Release build (after setting DEVELOPMENT_TEAM in Config/Signing.xcconfig):
./scripts/build_dmg.sh --configuration Release --test
```

This generates `dist/MacFirewall.dmg` (with a drag-to-`Applications` layout) and `dist/MacFirewall.dmg.sha256`.

### GitHub Actions (`macos-15`)
The workflow in `.github/workflows/build-dmg.yml` automatically builds, runs `MacFirewallTests`, and uploads `MacFirewall.dmg` as a downloadable workflow artifact on pushes, PRs, or manual dispatch.

---

## Regenerating the Xcode Project

`MacFirewall.xcodeproj` is already checked in and ready to open. If you add or remove source files, regenerate it with either:

```bash
python3 scripts/generate_xcodeproj.py
```

or with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
xcodegen generate
```
