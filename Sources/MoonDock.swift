import AppKit
import CoreGraphics
import Carbon
import ApplicationServices
import ServiceManagement

let moonlightID = "com.moonlight-stream.Moonlight"
let stopNotification = Notification.Name("de.mlemors.Moonlight4K.stop")
let returnNotification = Notification.Name("de.mlemors.Moonlight4K.return")
let resolutionNotification = Notification.Name("de.mlemors.Moonlight4K.resolution")
let endStreamNotification = Notification.Name("de.mlemors.Moonlight4K.endStream")
let mainWindowNotification = Notification.Name("de.mlemors.Moonlight4K.mainWindow")
let permissionNotification = Notification.Name("de.mlemors.Moonlight4K.requestShortcutPermission")
let profileNotification = Notification.Name("de.mlemors.Moonlight4K.profile")

/// A named set of Moonlight stream settings that can be switched with one click.
struct StreamProfile {
    let id: String
    var name: String
    var settings: [String: Any]
}

/// Moonlight preference keys a profile controls. Everything else (hosts, pairing, input) is never touched.
let profileKeys = ["width", "height", "fps", "bitrate", "unlockbitrate", "autoadjustbitrate", "yuv444", "hdr",
                   "videocfg", "videodec", "vsync", "framepacing", "windowmode"]

/// The two profiles a fresh install starts with.
func builtInProfiles() -> [StreamProfile] {
    [
        // The tuned LAN settings: 4K, 120 fps, 350 Mbit/s, 4:4:4, borderless fullscreen, lowest latency.
        StreamProfile(id: "gaming", name: L("Gaming"),
            settings: ["width": 3840, "height": 2160, "fps": 120, "bitrate": 350000, "unlockbitrate": true,
                       "autoadjustbitrate": true, "yuv444": true, "hdr": false, "videocfg": 2, "videodec": 0,
                       "vsync": false, "framepacing": false, "windowmode": 1]),
        // Remote-desktop use: a window, modest bandwidth, steady frames; fine over Wi-Fi.
        StreamProfile(id: "screen", name: L("Screen"),
            settings: ["width": 1920, "height": 1080, "fps": 60, "bitrate": 20000, "unlockbitrate": true,
                       "autoadjustbitrate": true, "yuv444": false, "hdr": false, "videocfg": 2, "videodec": 0,
                       "vsync": true, "framepacing": false, "windowmode": 2]),
    ]
}

/// All profiles, in menu order. They live in MoonDock's own preferences.
func loadProfiles() -> [StreamProfile] {
    if let stored = UserDefaults.standard.array(forKey: "streamProfiles") as? [[String: Any]] {
        let loaded = stored.compactMap { entry -> StreamProfile? in
            guard let id = entry["id"] as? String, let name = entry["name"] as? String,
                  let settings = entry["settings"] as? [String: Any],
                  profileKeys.allSatisfy({ settings[$0] != nil }) else { return nil }
            return StreamProfile(id: id, name: name, settings: settings)
        }
        if !loaded.isEmpty { return loaded }
    }
    // First start (or an unreadable list): the two built-ins, keeping settings saved by the earlier two-profile version.
    return builtInProfiles().map { profile in
        var profile = profile
        if let saved = UserDefaults.standard.dictionary(forKey: "profile.\(profile.id)"),
           profileKeys.allSatisfy({ saved[$0] != nil }) { profile.settings = saved }
        return profile
    }
}

func storeProfiles(_ profiles: [StreamProfile]) {
    UserDefaults.standard.set(profiles.map { ["id": $0.id, "name": $0.name, "settings": $0.settings] as [String: Any] },
        forKey: "streamProfiles")
}

/// Finds a profile by id or by name (case-insensitive), for the command line.
func findProfile(_ query: String, in profiles: [StreamProfile]) -> StreamProfile? {
    profiles.first(where: { $0.id == query })
        ?? profiles.first(where: { $0.name.compare(query, options: .caseInsensitive) == .orderedSame })
}

/// Menu title: the profile name plus its resolution and frame rate, for example "Gaming – 4K, 120 fps".
func profileMenuTitle(_ profile: StreamProfile) -> String {
    let height = (profile.settings["height"] as? NSNumber)?.intValue ?? 0
    let fps = (profile.settings["fps"] as? NSNumber)?.intValue ?? 0
    let windowed = (profile.settings["windowmode"] as? NSNumber)?.intValue == 2 ? ", " + L("windowed") : ""
    return "\(profile.name) – \(height == 2160 ? "4K" : "\(height)p"), \(fps) fps\(windowed)"
}

func currentMoonlightSettings() -> [String: Any] {
    var result: [String: Any] = [:]
    for key in profileKeys {
        if let value = CFPreferencesCopyAppValue(key as CFString, moonlightID as CFString) { result[key] = value }
    }
    return result
}

func settingsMatch(_ a: [String: Any], _ b: [String: Any]) -> Bool {
    profileKeys.allSatisfy { key in
        guard let x = a[key] as? NSNumber, let y = b[key] as? NSNumber else { return false }
        return x.intValue == y.intValue
    }
}

/// Writes the profile into Moonlight's preferences. Moonlight must not be running,
/// otherwise it overwrites the values again when it quits.
func writeMoonlightSettings(_ settings: [String: Any]) {
    for key in profileKeys {
        guard let value = settings[key] as? NSNumber else { continue }
        let stored: CFPropertyList = CFGetTypeID(value) == CFBooleanGetTypeID() ? value : NSNumber(value: value.intValue)
        CFPreferencesSetValue(key as CFString, stored, moonlightID as CFString,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
    CFPreferencesAppSynchronize(moonlightID as CFString)
}

/// Moonlight's window modes in the order of its `windowmode` values (0, 1, 2).
let windowModes = ["fullscreen", "borderless", "windowed"]

func currentWindowMode() -> Int? {
    CFPreferencesAppSynchronize(moonlightID as CFString)
    let value = CFPreferencesCopyAppValue("windowmode" as CFString, moonlightID as CFString) as? NSNumber
    return value.map { $0.intValue }.flatMap { windowModes.indices.contains($0) ? $0 : nil }
}

// UI text keys are the English strings; translations live in Resources/*.lproj.
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

func makeMenuIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
        NSColor.black.setStroke()
        NSColor.black.setFill()
        let frame = NSBezierPath(roundedRect: NSRect(x: 1, y: 2, width: 18, height: 14),
                                 xRadius: 2.2, yRadius: 2.2)
        frame.lineWidth = 1.6
        frame.stroke()

        // Crescent inside the screen. Clip the cutout to the outer disk so
        // the icon remains a clean alpha template in both menu-bar appearances.
        NSGraphicsContext.saveGraphicsState()
        let crescent = NSBezierPath(ovalIn: NSRect(x: 5.6, y: 4.6, width: 8.8, height: 8.8))
        crescent.addClip()
        crescent.append(NSBezierPath(ovalIn: NSRect(x: 8.1, y: 7.0, width: 8.35, height: 8.35)))
        crescent.windingRule = .evenOdd
        crescent.fill()
        NSGraphicsContext.restoreGraphicsState()
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "MoonDock"
    return image
}

/// Where Moonlight is installed: wherever macOS finds the bundle identifier
/// (/Applications, ~/Applications, ...), falling back to /Applications.
func moonlightAppURL() -> URL {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: moonlightID)
        ?? URL(fileURLWithPath: "/Applications/Moonlight.app")
}

/// Moonlight's `stream` command gives up on a host that is already online. A build
/// with that fixed, installed next to Moonlight, is used for starting streams.
func moonlightStreamAppURL() -> URL {
    let patched = URL(fileURLWithPath: "/Applications/Moonlight Direct.app")
    return FileManager.default.fileExists(atPath: patched.path) ? patched : moonlightAppURL()
}

func moonlightExecutableURL() -> URL {
    let app = moonlightAppURL()
    return Bundle(url: app)?.executableURL ?? app.appendingPathComponent("Contents/MacOS/Moonlight")
}

func runningMoonlight() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: moonlightID).filter { !$0.isTerminated }
}

func moonlightIsStreaming(_ app: NSRunningApplication) -> Bool {
    func inspect(_ arguments: [String]) -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        } catch { return "" }
    }
    let pid = String(app.processIdentifier)
    // Main-window discovery only binds mDNS sockets. Connected UDP sockets
    // belong to the streaming transport; no keyboard or mouse input is read.
    let sockets = inspect(["-nP", "-a", "-p", pid, "-iUDP", "-Fn"])
    if sockets.split(separator: "\n").contains(where: { $0.hasPrefix("n") && $0.contains("->") }) { return true }
    // The process-owned log also distinguishes live streams from the main UI,
    // including transports whose UDP sockets are unconnected.
    let files = inspect(["-nP", "-p", pid, "-Fn"])
    for line in files.split(separator: "\n") where line.hasPrefix("n/") {
        let url = URL(fileURLWithPath: String(line.dropFirst()))
        guard url.lastPathComponent.hasPrefix("Moonlight-"), url.pathExtension == "log",
              let handle = try? FileHandle(forReadingFrom: url) else { continue }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { continue }
        try? handle.seek(toOffset: size > 262144 ? size - 262144 : 0)
        let data = (try? handle.readToEnd()) ?? Data()
        let log = String(decoding: data, as: UTF8.self)
        let start = log.range(of: "Starting video stream...", options: .backwards)
            ?? log.range(of: "Initializing video stream...", options: .backwards)
        let stop = log.range(of: "Stopping video stream...", options: .backwards)
            ?? log.range(of: "Cleaning up video stream...", options: .backwards)
        if let start = start {
            guard let stop = stop else { return true }
            if start.lowerBound > stop.lowerBound { return true }
        }
    }
    // When the stream state cannot be established, favor raising the existing
    // app rather than closing a window unnecessarily.
    return false
}

func describe(_ mode: CGDisplayMode) -> [String: Any] {
    ["width": mode.width, "height": mode.height, "pixelWidth": mode.pixelWidth,
     "pixelHeight": mode.pixelHeight, "hz": mode.refreshRate, "modeID": mode.ioDisplayModeID]
}

func displayPlan() throws -> (CGDirectDisplayID, CGDisplayMode, CGDisplayMode?) {
    let display = CGMainDisplayID()
    guard let original = CGDisplayCopyDisplayMode(display) else {
        throw NSError(domain: "Moonlight4K", code: 1, userInfo: [NSLocalizedDescriptionKey:
            L("The current display mode could not be read.")])
    }
    // A 4K mode is an optional menu action, never a launch requirement.
    let native = resolutionChoices(for: display).first(where: { $0.key == "native4k" })?.mode
    return (display, original, native)
}

struct ResolutionChoice {
    let key: String
    let title: String
    let mode: CGDisplayMode
}

/// The refresh rate the menu offers: 120 Hz when the display has it, otherwise
/// the highest rate among its 4K-class modes (for example 60 Hz on a plain 4K monitor).
func streamRefreshRate(of modes: [CGDisplayMode]) -> Double {
    if modes.contains(where: { abs($0.refreshRate - 120) < 1 }) { return 120 }
    let fourK = modes.filter { $0.pixelWidth >= 3840 }
    return (fourK.isEmpty ? modes : fourK).map { $0.refreshRate }.max() ?? 120
}

func resolutionChoices(for display: CGDirectDisplayID) -> [ResolutionChoice] {
    // Keep the built-in display untouched; MoonDock still launches normally.
    guard CGDisplayIsBuiltin(display) == 0 else { return [] }
    let modes = CGDisplayCopyAllDisplayModes(display,
        [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary) as? [CGDisplayMode] ?? []
    let rate = streamRefreshRate(of: modes)
    let atRate = modes.filter { abs($0.refreshRate - rate) < 1 }
    var result: [ResolutionChoice] = []
    if let standard = atRate.first(where: { $0.width == 2560 && $0.height == 1440
        && $0.pixelWidth == 5120 && $0.pixelHeight == 2880 }) {
        result.append(ResolutionChoice(key: "hidpi:2560x1440",
            title: L("Default – 2560 × 1440 (HiDPI)"), mode: standard))
    }
    if let native = atRate.first(where: { $0.width == 3840 && $0.height == 2160
        && $0.pixelWidth == 3840 && $0.pixelHeight == 2160 }) {
        result.append(ResolutionChoice(key: "native4k", title: L("Native 4K – 3840 × 2160"), mode: native))
    }
    for width in [1920, 2048, 2304, 3008, 3200, 3360] {
        if let mode = atRate.first(where: { $0.width == width && $0.height * 16 == width * 9
            && $0.pixelWidth == width * 2 && $0.pixelHeight == $0.height * 2 }) {
            result.append(ResolutionChoice(key: "hidpi:\(mode.width)x\(mode.height)",
                title: "\(mode.width) × \(mode.height) – HiDPI", mode: mode))
        }
    }
    return result
}

func sameMode(_ a: CGDisplayMode, _ b: CGDisplayMode) -> Bool {
    a.width == b.width && a.height == b.height && a.pixelWidth == b.pixelWidth
        && a.pixelHeight == b.pixelHeight && abs(a.refreshRate - b.refreshRate) < 1
}

func apply(_ mode: CGDisplayMode, to display: CGDirectDisplayID) throws {
    var config: CGDisplayConfigRef?
    let start = CGBeginDisplayConfiguration(&config)
    guard start == .success, let config = config else {
        throw NSError(domain: "Moonlight4K", code: Int(start.rawValue),
            userInfo: [NSLocalizedDescriptionKey: L("The display configuration could not be opened.")])
    }
    let result = CGConfigureDisplayWithDisplayMode(config, display, mode, nil)
    guard result == .success else {
        CGCancelDisplayConfiguration(config)
        throw NSError(domain: "Moonlight4K", code: Int(result.rawValue),
            userInfo: [NSLocalizedDescriptionKey: L("The display mode could not be set.")])
    }
    // Menu changes belong to this launcher. macOS also rolls them back
    // if this process crashes; startup itself never changes the display.
    let completed = CGCompleteDisplayConfiguration(config, .forAppOnly)
    guard completed == .success else {
        throw NSError(domain: "Moonlight4K", code: Int(completed.rawValue),
            userInfo: [NSLocalizedDescriptionKey: L("macOS rejected the display change.")])
    }
}

if CommandLine.arguments.contains("--inspect") {
    do {
        let (display, original, native) = try displayPlan()
        let data = try JSONSerialization.data(withJSONObject:
            ["display": display, "current": describe(original), "target": native.map { describe($0) } as Any? ?? NSNull(),
             "moonlightRunning": !runningMoonlight().isEmpty,
             "frontmostBundle": NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""], options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if CommandLine.arguments.contains("--list-resolutions") {
    let modes = resolutionChoices(for: CGMainDisplayID()).map { choice -> [String: Any] in
        ["key": choice.key, "title": choice.title, "mode": describe(choice.mode)]
    }
    let data = try JSONSerialization.data(withJSONObject: modes, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    exit(0)
}
if let index = CommandLine.arguments.firstIndex(of: "--resolution"), index + 1 < CommandLine.arguments.count {
    let key = CommandLine.arguments[index + 1]
    guard resolutionChoices(for: CGMainDisplayID()).contains(where: { $0.key == key }) else {
        fputs(L("This HiDPI/4K mode is not available.") + "\n", stderr); exit(1)
    }
    DistributedNotificationCenter.default().postNotificationName(resolutionNotification, object: key,
        userInfo: nil, deliverImmediately: true)
    exit(0)
}
if CommandLine.arguments.contains("--list-profiles") {
    let current = currentMoonlightSettings()
    for profile in loadProfiles() {
        print("\(profile.name)\(settingsMatch(current, profile.settings) ? " (active)" : "")")
    }
    exit(0)
}
if let index = CommandLine.arguments.firstIndex(of: "--profile"), index + 1 < CommandLine.arguments.count {
    let query = CommandLine.arguments[index + 1]
    let profiles = loadProfiles()
    guard let profile = findProfile(query, in: profiles) else {
        fputs("Unknown profile. Available: " + profiles.map { $0.name }.joined(separator: ", ") + "\n", stderr); exit(1)
    }
    DistributedNotificationCenter.default().postNotificationName(profileNotification, object: profile.id,
        userInfo: nil, deliverImmediately: true)
    exit(0)
}
if CommandLine.arguments.contains("--stop") {
    DistributedNotificationCenter.default().postNotificationName(stopNotification, object: nil,
        userInfo: nil, deliverImmediately: true)
    exit(0)
}
if CommandLine.arguments.contains("--return") {
    DistributedNotificationCenter.default().postNotificationName(returnNotification, object: nil,
        userInfo: nil, deliverImmediately: true)
    exit(0)
}
if CommandLine.arguments.contains("--moonlight-state") {
    for app in runningMoonlight() {
        print("pid=\(app.processIdentifier) streaming=\(moonlightIsStreaming(app)) hidden=\(app.isHidden)")
    }
    exit(0)
}
if CommandLine.arguments.contains("--end-stream") {
    DistributedNotificationCenter.default().postNotificationName(endStreamNotification, object: nil,
        userInfo: nil, deliverImmediately: true)
    exit(0)
}
if CommandLine.arguments.contains("--main-window") {
    DistributedNotificationCenter.default().postNotificationName(mainWindowNotification, object: nil,
        userInfo: nil, deliverImmediately: true)
    exit(0)
}
if CommandLine.arguments.contains("--hotkey-status") {
    print("Last Option-Command-Tab registration status: \(UserDefaults.standard.integer(forKey: "returnHotKeyStatus"))")
    print("Pre-capture shortcut filter ready: \(UserDefaults.standard.bool(forKey: "shortcutFilterReady"))")
    exit(0)
}
if CommandLine.arguments.contains("--request-shortcut-permission") {
    DistributedNotificationCenter.default().postNotificationName(permissionNotification, object: nil,
        userInfo: nil, deliverImmediately: true)
    exit(0)
}

final class Launcher: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item: NSStatusItem?
    var timer: Timer?
    var display: CGDirectDisplayID?
    var initialMode: CGDisplayMode?
    var didChangeResolution = false
    var displayUUID: CFUUID?
    var finishing = false
    var stopping = false
    var launching = false
    var returningToMain = false
    var mainWindowOpening = false
    var pendingResolutionKey: String?
    var resolutionApplying = false
    var resolutionMenu: NSMenu?
    var openMenuItem: NSMenuItem?
    var endStreamMenuItem: NSMenuItem?
    let windowModeMenu = NSMenu()
    var returnHotKey: EventHotKeyRef?
    var returnEventHandler: EventHandlerRef?
    var previousMacApp: NSRunningApplication?
    var shortcutTap: CFMachPort?
    var shortcutTapSource: CFRunLoopSource?
    var moonlightFocused = false
    var swallowTabUp = false
    var nextPermissionCheck = Date.distantPast
    var streamingCached = false
    var streamingRefreshing = false
    var nextStreamingRefresh = Date.distantPast
    var systemIsQuitting = false
    var alertVisible = false
    var attachedToRunningMoonlight = false
    var loginItem: NSMenuItem?
    var pendingProfileKey: String?
    var profileMenu: NSMenu?

    func message(_ title: String, _ text: String) {
        // The timer runs in the common modes, so a second error must not stack another alert.
        guard !alertVisible else { NSLog("MoonDock: %@ – %@", title, text); return }
        alertVisible = true
        defer { alertVisible = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Runs lsof and reads the Moonlight log off the main thread, then reports on the main thread.
    func queryStreaming(_ completion: @escaping (Bool) -> Void) {
        let apps = runningMoonlight()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let streaming = apps.contains(where: { moonlightIsStreaming($0) })
            DispatchQueue.main.async {
                self?.streamingCached = streaming
                completion(streaming)
            }
        }
    }

    /// Refreshes the cached stream state in the background; the menu reads the cache.
    func refreshStreamingState() {
        guard !streamingRefreshing else { return }
        guard !runningMoonlight().isEmpty else { streamingCached = false; return }
        streamingRefreshing = true
        queryStreaming { [weak self] _ in
            self?.streamingRefreshing = false
            self?.refreshWorkflowMenu()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        previousMacApp = NSWorkspace.shared.frontmostApplication
        // Moonlight may already own a window or a stream. MoonDock then attaches to it:
        // startup never changes the display, and nothing is launched or closed.
        attachedToRunningMoonlight = !runningMoonlight().isEmpty
        do {
            let (id, before, _) = try displayPlan()
            initialMode = before
            display = id; displayUUID = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
        } catch {
            message(L("MoonDock could not start"), error.localizedDescription)
            NSApp.terminate(nil); return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item?.button?.title = ""
        item?.button?.image = makeMenuIcon()
        item?.button?.imagePosition = .imageOnly
        item?.button?.imageScaling = .scaleProportionallyDown
        item?.button?.setAccessibilityLabel("MoonDock")
        item?.button?.toolTip = L("MoonDock – a manually selected resolution is restored on quit")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        let start = NSMenuItem(title: L("Start Stream"), action: #selector(startOrShowStream), keyEquivalent: "")
        start.target = self; menu.addItem(start)
        openMenuItem = start
        // Holding Option swaps in Moonlight's own window, for pairing and settings.
        start.keyEquivalentModifierMask = []
        let window = NSMenuItem(title: L("Open Moonlight"), action: #selector(showMainWindow), keyEquivalent: "")
        window.target = self
        window.keyEquivalentModifierMask = [.option]
        window.isAlternate = true
        menu.addItem(window)
        let endStream = NSMenuItem(title: L("End Stream"), action: #selector(endCurrentStream), keyEquivalent: "")
        endStream.target = self
        endStream.isEnabled = false
        endStream.toolTip = L("Disconnect the stream. MoonDock and the current Mac resolution stay as they are.")
        endStreamMenuItem = endStream
        menu.addItem(endStream)
        menu.addItem(.separator())
        let profiles = NSMenuItem(title: L("Stream Profile"), action: nil, keyEquivalent: "")
        let profilesMenu = NSMenu(title: L("Stream Profile"))
        profilesMenu.autoenablesItems = false
        profiles.submenu = profilesMenu
        profileMenu = profilesMenu
        menu.addItem(profiles)
        refreshProfileMenu()
        let modes = NSMenuItem(title: L("Window Mode"), action: nil, keyEquivalent: "")
        windowModeMenu.autoenablesItems = false
        for (title, mode) in [(L("Borderless"), 1), (L("Windowed"), 2)] {
            let option = NSMenuItem(title: title, action: #selector(selectWindowMode(_:)), keyEquivalent: "")
            option.target = self
            option.tag = mode
            windowModeMenu.addItem(option)
        }
        modes.submenu = windowModeMenu
        menu.addItem(modes)
        let resolutions = NSMenuItem(title: L("Mac Resolution"), action: nil, keyEquivalent: "")
        let choicesMenu = NSMenu(title: L("Mac Resolution"))
        choicesMenu.autoenablesItems = false
        choicesMenu.delegate = self
        if let display = display {
            for (index, choice) in resolutionChoices(for: display).enumerated() {
                if index > 0 && choice.key.hasPrefix("hidpi:") && choice.key != "hidpi:2560x1440"
                    && !choicesMenu.items.contains(where: { $0.isSeparatorItem }) {
                    choicesMenu.addItem(.separator())
                }
                let option = NSMenuItem(title: choice.title, action: #selector(selectResolution(_:)), keyEquivalent: "")
                option.target = self
                option.representedObject = choice.key
                option.toolTip = String(format: L("%@ Hz. Mac interface: %@; rendered internally: %@. The stream is disconnected before switching."),
                    String(Int(choice.mode.refreshRate.rounded())),
                    "\(choice.mode.width) × \(choice.mode.height)", "\(choice.mode.pixelWidth) × \(choice.mode.pixelHeight)")
                choicesMenu.addItem(option)
            }
        }
        if choicesMenu.items.isEmpty {
            let unavailable = NSMenuItem(title: L("No supported external display modes"), action: nil, keyEquivalent: "")
            unavailable.isEnabled = false
            choicesMenu.addItem(unavailable)
        }
        resolutions.submenu = choicesMenu
        resolutionMenu = choicesMenu
        menu.addItem(resolutions)
        refreshResolutionMenu()
        menu.addItem(.separator())
        let login = NSMenuItem(title: L("Launch at Login"), action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        loginItem = login
        menu.addItem(login)
        refreshLoginItem()
        let about = NSMenuItem(title: L("About MoonDock"), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(.separator())
        let stop = NSMenuItem(title: L("Quit MoonDock"), action: #selector(stopMoonlight), keyEquivalent: "")
        stop.target = self
        stop.toolTip = L("Close Moonlight and MoonDock and restore a Mac resolution changed in this menu.")
        menu.addItem(stop)
        item?.menu = menu
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(stopMoonlight),
            name: stopNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(returnToMac),
            name: returnNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(requestShortcutPermission),
            name: permissionNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showMainWindow),
            name: mainWindowNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(requestResolution(_:)),
            name: resolutionNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(requestProfile(_:)),
            name: profileNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(endCurrentStream),
            name: endStreamNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(moonlightTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemWillPowerOff(_:)),
            name: NSWorkspace.willPowerOffNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeAppChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        moonlightFocused = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == moonlightID
        registerReturnShortcut()
        installShortcutFilter()
        // Common modes keep the timer running while an alert or the menu is open.
        let tick = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
        // Starting MoonDock never opens Moonlight by itself. Only an explicit
        // `--desktop <host>` launch starts a stream; otherwise use the menu.
        guard !attachedToRunningMoonlight else { refreshStreamingState(); return }
        if let index = CommandLine.arguments.firstIndex(of: "--desktop"), index + 1 < CommandLine.arguments.count {
            launching = true
            let host = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self = self, !self.finishing else { return }
                guard !self.stopping else { self.launching = false; return }
                let process = Process()
                process.executableURL = moonlightExecutableURL()
                process.arguments = ["stream", host, "Desktop"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do { try process.run(); self.launching = false }
                catch {
                    self.launching = false
                    self.message(L("Moonlight could not be opened"), error.localizedDescription)
                }
            }
        }
    }

    func registerReturnShortcut() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let install = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event = event, let userData = userData else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard result == noErr, key.signature == 0x4D4C344B, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Launcher>.fromOpaque(userData).takeUnretainedValue().returnToMac()
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &returnEventHandler)
        guard install == noErr else {
            UserDefaults.standard.set(Int(install), forKey: "returnHotKeyStatus")
            message(L("Return to Mac"), L("The keyboard shortcut could not be set up. The MoonDock menu remains available."))
            return
        }
        let result = RegisterEventHotKey(UInt32(kVK_Tab), UInt32(cmdKey | optionKey),
            EventHotKeyID(signature: 0x4D4C344B, id: 1), GetApplicationEventTarget(), 0, &returnHotKey)
        UserDefaults.standard.set(Int(result), forKey: "returnHotKeyStatus")
        if result != noErr {
            message(L("Return to Mac"), String(format: L("⌥⌘Tab could not be registered (code %d). You can still use the MoonDock menu."), result))
        }
    }

    @objc func returnToMac() {
        for app in runningMoonlight() { _ = app.hide() }
        if let previous = previousMacApp, !previous.isTerminated,
           previous.bundleIdentifier != moonlightID, previous.bundleIdentifier != Bundle.main.bundleIdentifier {
            previous.activate(options: [.activateAllWindows])
        } else {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?
                .activate(options: [.activateAllWindows])
        }
    }

    @objc func activeAppChanged(_ notification: Notification) {
        moonlightFocused = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == moonlightID
        updateShortcutTap()
    }

    @objc func requestShortcutPermission() {
        // Standard macOS consent request. No permission database is modified.
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func installShortcutFilter() {
        UserDefaults.standard.set(false, forKey: "shortcutFilterReady")
        guard AXIsProcessTrusted() else { return }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        shortcutTap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, userData in
                guard let userData = userData else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<Launcher>.fromOpaque(userData).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    // Only ever re-enable here: disabling raises tapDisabledByUserInput again,
                    // which would call this branch in an endless loop.
                    if let tap = owner.shortcutTap, owner.moonlightFocused || owner.swallowTabUp {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                // Only inspect Tab and its modifier flags. No characters or input history
                // are retained, logged, or forwarded by this helper.
                guard event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Tab) else {
                    return Unmanaged.passUnretained(event)
                }
                if type == .keyUp && owner.swallowTabUp {
                    owner.swallowTabUp = false
                    DispatchQueue.main.async { owner.updateShortcutTap() }
                    return nil
                }
                let flags = event.flags
                if type == .keyDown && owner.moonlightFocused && flags.contains(.maskCommand)
                    && flags.contains(.maskAlternate) && !flags.contains(.maskControl) && !flags.contains(.maskShift) {
                    owner.swallowTabUp = true
                    if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                        DispatchQueue.main.async { owner.returnToMac() }
                    }
                    return nil
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap = shortcutTap else { return }
        shortcutTapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source = shortcutTapSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            UserDefaults.standard.set(true, forKey: "shortcutFilterReady")
            updateShortcutTap()
        }
    }

    /// The tap only sees keystrokes while Moonlight is in front (plus the Tab release
    /// that still has to be swallowed after the shortcut hid Moonlight).
    func updateShortcutTap() {
        guard let tap = shortcutTap else { return }
        CGEvent.tapEnable(tap: tap, enable: moonlightFocused || swallowTabUp)
    }

    func refreshWindowModeMenu() {
        let current = currentWindowMode()
        for option in windowModeMenu.items { option.state = option.tag == current ? .on : .off }
    }

    /// Takes effect with the next stream start.
    @objc func selectWindowMode(_ sender: NSMenuItem) {
        writeMoonlightSettings(["windowmode": NSNumber(value: sender.tag)])
        refreshWindowModeMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshWindowModeMenu()
        refreshResolutionMenu()
        refreshProfileMenu()
        refreshWorkflowMenu()
        refreshLoginItem()
        // lsof and the log read happen in the background; the menu updates when they finish.
        refreshStreamingState()
    }

    func refreshWorkflowMenu() {
        let streaming = streamingCached && !runningMoonlight().isEmpty
        let available = !returningToMain && !stopping && !finishing && !launching
        openMenuItem?.title = streaming ? L("Show Stream") : L("Start Stream")
        openMenuItem?.isEnabled = available
        endStreamMenuItem?.isEnabled = available && streaming
    }

    func refreshResolutionMenu() {
        guard let display = display, let current = CGDisplayCopyDisplayMode(display), let menu = resolutionMenu else { return }
        let choices = resolutionChoices(for: display)
        for option in menu.items {
            guard let key = option.representedObject as? String,
                  let choice = choices.first(where: { $0.key == key }) else { continue }
            option.state = sameMode(current, choice.mode) ? .on : .off
            option.isEnabled = !returningToMain && !stopping && !finishing
        }
    }

    /// Rebuilds the profile submenu: the profiles (active one checked), then save, rename and delete actions.
    func refreshProfileMenu() {
        guard let menu = profileMenu else { return }
        let profiles = loadProfiles()
        let current = currentMoonlightSettings()
        let idle = !returningToMain && !stopping && !finishing
        menu.removeAllItems()
        for profile in profiles {
            let option = NSMenuItem(title: profileMenuTitle(profile), action: #selector(selectProfile(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = profile.id
            option.state = settingsMatch(current, profile.settings) ? .on : .off
            option.isEnabled = idle
            option.toolTip = L("Moonlight restarts to apply the profile; a running stream is disconnected.")
            menu.addItem(option)
        }
        menu.addItem(.separator())
        func submenu(_ title: String, action: Selector, enabled: Bool = true, extra: (NSMenu) -> Void = { _ in }) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let sub = NSMenu(title: title)
            sub.autoenablesItems = false
            for profile in profiles {
                let option = NSMenuItem(title: profile.name, action: action, keyEquivalent: "")
                option.target = self
                option.representedObject = profile.id
                sub.addItem(option)
            }
            extra(sub)
            item.submenu = sub
            item.isEnabled = enabled
            menu.addItem(item)
        }
        submenu(L("Save Current Moonlight Settings As"), action: #selector(saveProfile(_:))) { sub in
            sub.addItem(.separator())
            let new = NSMenuItem(title: L("New Profile…"), action: #selector(newProfile), keyEquivalent: "")
            new.target = self
            sub.addItem(new)
        }
        submenu(L("Rename Profile"), action: #selector(renameProfile(_:)))
        submenu(L("Delete Profile"), action: #selector(deleteProfile(_:)), enabled: profiles.count > 1)
    }

    @objc func selectProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        beginProfileChange(id)
    }

    @objc func requestProfile(_ notification: Notification) {
        guard let id = notification.object as? String else { return }
        beginProfileChange(id)
    }

    func beginProfileChange(_ id: String) {
        guard !finishing, !stopping, !returningToMain, !launching,
              let profile = loadProfiles().first(where: { $0.id == id }) else { return }
        if settingsMatch(currentMoonlightSettings(), profile.settings) { refreshProfileMenu(); return }
        pendingProfileKey = id
        launching = true
        // Moonlight has to quit before its settings are written. Its window is not
        // reopened; a running stream is started again with the new profile.
        queryStreaming { [weak self] streaming in
            guard let self = self else { return }
            let apps = runningMoonlight()
            apps.forEach { _ = $0.terminate() }
            self.finishProfileChange(restart: streaming, after: apps, deadline: Date().addingTimeInterval(5))
        }
    }

    func finishProfileChange(restart: Bool, after apps: [NSRunningApplication], deadline: Date) {
        guard !stopping, !finishing else { launching = false; return }
        if apps.contains(where: { !$0.isTerminated }) {
            if Date() >= deadline { apps.forEach { _ = $0.forceTerminate() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.finishProfileChange(restart: restart, after: apps, deadline: deadline)
            }
            return
        }
        applyPendingProfile()
        launching = false
        refreshProfileMenu()
        if restart { startOrShowStream() }
    }

    /// Asks for a profile name in a small dialog; nil when cancelled or empty.
    func askProfileName(title: String, initial: String) -> String? {
        guard !alertVisible else { return nil }
        alertVisible = true
        defer { alertVisible = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = L("Enter a name for this profile.")
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: L("Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Current Moonlight settings, or nil (with a hint) when Moonlight has none yet.
    func currentSettingsOrWarn() -> [String: Any]? {
        let current = currentMoonlightSettings()
        guard profileKeys.allSatisfy({ current[$0] != nil }) else {
            message(L("Stream Profile"), L("Moonlight has no stream settings yet. Start Moonlight once, then try again."))
            return nil
        }
        return current
    }

    /// Stores Moonlight's current settings in an existing profile (for example after tuning them in Moonlight).
    @objc func saveProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let current = currentSettingsOrWarn() else { return }
        var profiles = loadProfiles()
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].settings = current
        storeProfiles(profiles)
        refreshProfileMenu()
    }

    @objc func newProfile() {
        guard let current = currentSettingsOrWarn(),
              let name = askProfileName(title: L("New Profile…"), initial: "") else { return }
        var profiles = loadProfiles()
        profiles.append(StreamProfile(id: UUID().uuidString, name: name, settings: current))
        storeProfiles(profiles)
        refreshProfileMenu()
    }

    @objc func renameProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var profiles = loadProfiles()
        guard let index = profiles.firstIndex(where: { $0.id == id }),
              let name = askProfileName(title: L("Rename Profile"), initial: profiles[index].name) else { return }
        profiles[index].name = name
        storeProfiles(profiles)
        refreshProfileMenu()
    }

    @objc func deleteProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, !alertVisible else { return }
        var profiles = loadProfiles()
        guard profiles.count > 1, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        alertVisible = true
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Delete this profile?")
        alert.informativeText = profiles[index].name
        alert.addButton(withTitle: L("Delete"))
        alert.addButton(withTitle: L("Cancel"))
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        alertVisible = false
        guard confirmed else { return }
        profiles.remove(at: index)
        storeProfiles(profiles)
        refreshProfileMenu()
    }

    /// Writes a pending profile once Moonlight is closed; runs right before Moonlight reopens.
    func applyPendingProfile() {
        guard let id = pendingProfileKey, runningMoonlight().isEmpty,
              let profile = loadProfiles().first(where: { $0.id == id }) else { return }
        pendingProfileKey = nil
        writeMoonlightSettings(profile.settings)
    }

    func refreshLoginItem() {
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            message(L("Launch at Login"), error.localizedDescription)
        }
        refreshLoginItem()
    }

    func diagnosticsReport() -> String {
        func yesNo(_ value: Bool) -> String { value ? L("yes") : L("no") }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let login: String
        switch SMAppService.mainApp.status {
        case .enabled: login = L("enabled")
        case .requiresApproval: login = L("requires approval")
        default: login = L("disabled")
        }
        let hotKey = UserDefaults.standard.integer(forKey: "returnHotKeyStatus")
        let mouseHelper = FileManager.default.fileExists(
            atPath: NSHomeDirectory() + "/Library/LaunchAgents/de.mlemors.MoonlightMouseBridge.plist")
        var lines = [
            "MoonDock \(version) (\(build))",
            "\(L("Accessibility allowed:")) \(yesNo(AXIsProcessTrusted()))",
            "\(L("Keyboard filter set up:")) \(yesNo(shortcutTap != nil))",
            "\(L("Keyboard filter active (only while Moonlight is in front):")) \(yesNo(shortcutTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false))",
            "\(L("Shortcut ⌥⌘Tab registered:")) \(hotKey == 0 ? L("yes") : "\(L("no")) (\(hotKey))")",
            "\(L("Launch at login:")) \(login)",
            "\(L("Mouse helper installed:")) \(yesNo(mouseHelper))"
        ]
        if let error = UserDefaults.standard.string(forKey: "lastResolutionError") {
            lines.append("\(L("Last resolution error:")) \(error)")
        }
        return lines.joined(separator: "\n")
    }

    @objc func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let report = diagnosticsReport()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(string: report, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.labelColor
        ])])
        // The standard panel builds its views late; make the report copyable afterwards.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            var views = NSApp.windows.compactMap { $0.contentView }
            while let view = views.popLast() {
                if let text = view as? NSTextView, text.string == report {
                    text.isEditable = false
                    text.isSelectable = true
                    return
                }
                views.append(contentsOf: view.subviews)
            }
        }
    }

    @objc func selectResolution(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        beginResolutionChange(key)
    }

    @objc func requestResolution(_ notification: Notification) {
        guard let key = notification.object as? String else { return }
        beginResolutionChange(key)
    }

    func beginResolutionChange(_ key: String) {
        guard !finishing, !stopping, !returningToMain, !launching, let display = display,
              let choice = resolutionChoices(for: display).first(where: { $0.key == key }),
              let current = CGDisplayCopyDisplayMode(display) else { return }
        if sameMode(current, choice.mode) { refreshResolutionMenu(); return }
        pendingResolutionKey = key
        UserDefaults.standard.removeObject(forKey: "lastResolutionError")
        prepareMainWindow(streaming: false)
        refreshResolutionMenu()
    }

    func applyPendingResolution() {
        guard !resolutionApplying, let key = pendingResolutionKey else { return }
        resolutionApplying = true
        pendingResolutionKey = nil
        // Allow Moonlight's GPU resources to settle after its process exits.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, self.returningToMain, !self.stopping, !self.finishing else { return }
            do {
                guard runningMoonlight().isEmpty, let display = self.display,
                      CGDisplayIsOnline(display) != 0, let savedUUID = self.displayUUID,
                      let currentUUID = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
                      CFEqual(savedUUID, currentUUID),
                      let choice = resolutionChoices(for: display).first(where: { $0.key == key }) else {
                    throw NSError(domain: "Moonlight4K", code: 3, userInfo: [NSLocalizedDescriptionKey:
                        L("The display or the Moonlight session changed. The resolution was not switched.")])
                }
                try apply(choice.mode, to: display)
                self.didChangeResolution = true
                guard let current = CGDisplayCopyDisplayMode(display), sameMode(current, choice.mode) else {
                    throw NSError(domain: "Moonlight4K", code: 4, userInfo: [NSLocalizedDescriptionKey:
                        L("macOS did not confirm the requested display mode.")])
                }
                UserDefaults.standard.set(key, forKey: "lastResolutionSelection")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    guard let self = self, self.returningToMain, !self.stopping, !self.finishing else { return }
                    self.resolutionApplying = false
                    self.openMainWindow()
                }
            } catch {
                self.resolutionApplying = false
                UserDefaults.standard.set(error.localizedDescription, forKey: "lastResolutionError")
                self.message(L("Mac Resolution"), error.localizedDescription)
                self.openMainWindow()
            }
        }
    }

    @objc func showMainWindow() {
        guard !finishing, !stopping, !returningToMain, !launching else { return }
        guard !runningMoonlight().isEmpty else { prepareMainWindow(streaming: false); return }
        queryStreaming { [weak self] streaming in
            guard let self = self, !self.finishing, !self.stopping, !self.returningToMain else { return }
            if streaming, let stream = runningMoonlight().first {
                // Opening/showing is non-destructive. Disconnecting has its own action.
                _ = stream.unhide()
                stream.activate(options: [.activateAllWindows])
                return
            }
            self.prepareMainWindow(streaming: false)
        }
    }

    /// Starts the paired PC's desktop directly, without Moonlight's main window.
    @objc func startOrShowStream() {
        guard !finishing, !stopping, !returningToMain, !launching else { return }
        // The host comes from Moonlight's own pairing data; without one, pair first.
        CFPreferencesAppSynchronize(moonlightID as CFString)
        guard let host = CFPreferencesCopyAppValue("hosts.1.hostname" as CFString, moonlightID as CFString) as? String
        else { showMainWindow(); return }
        launching = true
        queryStreaming { [weak self] streaming in
            guard let self = self, !self.finishing, !self.stopping else { self?.launching = false; return }
            if streaming, let stream = runningMoonlight().first {
                self.launching = false
                _ = stream.unhide()
                stream.activate(options: [.activateAllWindows])
                return
            }
            // Read before quitting Moonlight, which may write its old value back.
            let mode = currentWindowMode()
            // A Moonlight that is already open ignores new arguments, so it has to quit first.
            let apps = runningMoonlight()
            apps.forEach { _ = $0.terminate() }
            self.launchStream(host, mode: mode, after: apps, deadline: Date().addingTimeInterval(5))
        }
    }

    func launchStream(_ host: String, mode: Int?, after apps: [NSRunningApplication], deadline: Date) {
        // Quitting MoonDock in the meantime cancels the start.
        guard !stopping, !finishing else { launching = false; return }
        if apps.contains(where: { !$0.isTerminated }) {
            if Date() >= deadline { apps.forEach { _ = $0.forceTerminate() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.launchStream(host, mode: mode, after: apps, deadline: deadline)
            }
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.arguments = ["stream", host, "Desktop"]
        if let mode = mode { config.arguments += ["--display-mode", windowModes[mode]] }
        NSWorkspace.shared.openApplication(at: moonlightStreamAppURL(), configuration: config) { [weak self] app, error in
            DispatchQueue.main.async {
                if self?.stopping == true {
                    self?.launching = false
                    _ = app?.terminate()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                        if app?.isTerminated == false { _ = app?.forceTerminate() }
                    }
                    return
                }
                // The stream needs a moment to connect; a second click must not restart it.
                DispatchQueue.main.asyncAfter(deadline: .now() + (error == nil ? 5 : 0)) { self?.launching = false }
                if let error = error { self?.message(L("Moonlight could not be opened"), error.localizedDescription) }
            }
        }
    }

    @objc func endCurrentStream() {
        guard !finishing, !stopping, !returningToMain, !runningMoonlight().isEmpty else { return }
        queryStreaming { [weak self] streaming in
            guard let self = self, streaming, !self.finishing, !self.stopping, !self.returningToMain else { return }
            // Ends only the local client, never the remote Windows session.
            let apps = runningMoonlight()
            apps.forEach { _ = $0.terminate() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                for app in apps where !app.isTerminated { _ = app.forceTerminate() }
            }
        }
    }

    func prepareMainWindow(streaming: Bool) {
        guard !finishing, !stopping, !returningToMain else { return }
        returningToMain = true
        UserDefaults.standard.set(false, forKey: "mainWindowOpened")
        let apps = runningMoonlight()
        if apps.isEmpty {
            if pendingResolutionKey != nil { applyPendingResolution() } else { openMainWindow() }
            return
        }
        if pendingResolutionKey == nil && pendingProfileKey == nil && !streaming {
            // Reuse an already open main window, including a hidden or covered app.
            apps.forEach { _ = $0.unhide(); $0.activate(options: [.activateAllWindows]) }
            openMainWindow()
            return
        }
        // A live stream (or an explicit display-mode change) must end first.
        // End only the local client, never the remote Windows application.
        apps.forEach { _ = $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self = self, self.returningToMain else { return }
            for app in apps where !app.isTerminated { _ = app.forceTerminate() }
        }
    }

    func openMainWindow() {
        guard returningToMain, !mainWindowOpening, !finishing, !stopping else { return }
        mainWindowOpening = true
        applyPendingProfile()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        // A fresh normal launch shows Moonlight's settings-capable main window,
        // including when this launcher originally started a stream via --desktop.
        NSWorkspace.shared.openApplication(at: moonlightAppURL(),
            configuration: config) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.mainWindowOpening = false
                self.returningToMain = false
                self.refreshResolutionMenu()
                if self.stopping || self.finishing {
                    if let app = app {
                        _ = app.terminate()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if !app.isTerminated { _ = app.forceTerminate() } }
                    }
                    return
                }
                if let error = error {
                    self.message(L("Moonlight Main Window"), error.localizedDescription)

                } else if let app = app {
                    _ = app.unhide()
                    app.activate(options: [.activateAllWindows])
                    if AXIsProcessTrusted() {
                        let element = AXUIElementCreateApplication(app.processIdentifier)
                        var value: CFTypeRef?
                        if AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
                           let windows = value as? [AXUIElement] {
                            for window in windows {
                                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                            }
                        }
                    }
                    UserDefaults.standard.set(true, forKey: "mainWindowOpened")
                }
            }
        }
    }

    @objc func stopMoonlight() {
        guard !stopping else { return }
        stopping = true
        returningToMain = false
        pendingResolutionKey = nil
        pendingProfileKey = nil
        let apps = runningMoonlight()
        if apps.isEmpty { if !mainWindowOpening && !launching { finish() }; return }
        apps.forEach { _ = $0.terminate() }
        // Qt may refuse a normal quit while a stream owns the keyboard. The user
        // explicitly selected full termination. Only the same Moonlight PIDs are targeted.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            for app in apps where !app.isTerminated { _ = app.forceTerminate() }
        }
    }

    @objc func moonlightTerminated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == moonlightID else { return }
        // Closing Moonlight leaves MoonDock available for reopening it.
        // Only an explicit stop request closes this menu-bar companion.
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.finishing else { return }
            if self.returningToMain { self.check(); return }
            if self.stopping && !self.launching && !self.mainWindowOpening && runningMoonlight().isEmpty { self.finish() }
        }
    }

    func check() {
        guard !finishing else { return }
        if shortcutTap == nil && Date() >= nextPermissionCheck {
            nextPermissionCheck = Date().addingTimeInterval(5)
            installShortcutFilter()
        }
        if Date() >= nextStreamingRefresh {
            nextStreamingRefresh = Date().addingTimeInterval(2)
            refreshStreamingState()
        }
        if returningToMain {
            if runningMoonlight().isEmpty && !resolutionApplying {
                if pendingResolutionKey != nil { applyPendingResolution() }
                else { openMainWindow() }
            }
            return
        }
        if stopping && !launching && !mainWindowOpening && runningMoonlight().isEmpty {
            // Fallback for a missed workspace event, without an additional delay.
            finish()
        }
    }

    func finish() {
        guard !finishing, runningMoonlight().isEmpty else { return }
        finishing = true; timer?.invalidate()
        restoreDisplayIfNeeded()
        NSApp.terminate(nil)
    }

    func restoreDisplayIfNeeded() {
        // Only undo changes made through this launcher's resolution menu.
        if didChangeResolution, let id = display, CGDisplayIsOnline(id) != 0,
           let before = initialMode, let saved = displayUUID,
           let currentUUID = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
           CFEqual(saved, currentUUID) {
            if let current = CGDisplayCopyDisplayMode(id), !sameMode(current, before) {
                do { try apply(before, to: id) }
                catch { message(L("Restore Display"), L("macOS will restore the temporary resolution when MoonDock quits.") + "\n\n" + error.localizedDescription) }
            }
        }
        didChangeResolution = false
    }

    /// True when macOS itself asks apps to quit for log out, restart or shut down.
    func quitComesFromSystem() -> Bool {
        if systemIsQuitting { return true }
        guard let reason = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) else { return false }
        return [OSType(kAEShutDown), OSType(kAERestart), OSType(kAEReallyLogOut), OSType(kAELogOut)]
            .contains(reason.enumCodeValue)
    }

    @objc func systemWillPowerOff(_ notification: Notification) { systemIsQuitting = true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Never block a log out or shutdown: leave Moonlight to macOS and quit.
        if quitComesFromSystem() {
            // The display change is app-only: macOS reverts it when this process exits,
            // so no restore (and no possible alert) may hold up the log out.
            return .terminateNow
        }
        if !runningMoonlight().isEmpty && display != nil && !finishing {
            stopMoonlight(); return .terminateCancel
        }
        return .terminateNow
    }
}

let application = NSApplication.shared
let delegate = Launcher()
application.setActivationPolicy(.accessory)
application.delegate = delegate
application.run()
