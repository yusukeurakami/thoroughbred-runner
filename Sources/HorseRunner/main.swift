import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin
import IOKit
import ServiceManagement

private enum HorseState: String, CaseIterable {
    case idle
    case run
    case pet
    case eat
    case sleep

    static var requiredFrameNames: [String] {
        allCases.flatMap { state in
            [state.rawValue, "\(state.rawValue)_left"]
        }
    }
}

private enum ActivityMode: String, CaseIterable {
    case typing
    case computerUsage

    var title: String {
        switch self {
        case .typing: return "Typing"
        case .computerUsage: return "Computer Usage (CPU / GPU)"
        }
    }
}

private struct HorseManifest: Decodable {
    let schemaVersion: Int
    let id: String
    let displayName: String
    let isDefault: Bool?
}

private struct HorseDefinition {
    let manifest: HorseManifest
    let framesURL: URL
}

private final class HorseView: NSImageView {
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    private var dragOffset: NSPoint?
    private var didDrag = false

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .none
        super.draw(dirtyRect)
    }

    override func mouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()

        if event.clickCount >= 2 {
            onDoubleClick?()
            return
        }

        dragOffset = event.locationInWindow
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let dragOffset else { return }
        didDrag = true
        let mouse = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(
            x: mouse.x - dragOffset.x,
            y: mouse.y - dragOffset.y
        ))
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag && event.clickCount == 1 {
            onClick?()
        }
        dragOffset = nil
        didDrag = false
    }

    override func rightMouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        onRightClick?()
    }
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class GlobalHotKey {
    private static let signature: OSType = 0x48525348 // "HRSH"
    private static let identifier: UInt32 = 1

    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private let onPressed: () -> Void

    init(onPressed: @escaping () -> Void) {
        self.onPressed = onPressed
    }

    func start() -> Bool {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: OSType(kEventHotKeyPressed)
        )
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }

            var eventHotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &eventHotKeyID
            )
            guard status == noErr,
                  eventHotKeyID.signature == GlobalHotKey.signature,
                  eventHotKeyID.id == GlobalHotKey.identifier else {
                return OSStatus(eventNotHandledErr)
            }

            let monitor = Unmanaged<GlobalHotKey>
                .fromOpaque(userData)
                .takeUnretainedValue()
            DispatchQueue.main.async {
                monitor.onPressed()
            }
            return noErr
        }

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        guard installStatus == noErr else { return false }

        let hotKeyID = EventHotKeyID(
            signature: Self.signature,
            id: Self.identifier
        )
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_H),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        if registerStatus != noErr {
            stop()
            return false
        }
        return true
    }

    func stop() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
        hotKey = nil
        eventHandler = nil
    }

    deinit {
        stop()
    }
}

private final class KeyboardActivityMonitor {
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var localMonitor: Any?
    private let onKeyDown: () -> Void

    init(onKeyDown: @escaping () -> Void) {
        self.onKeyDown = onKeyDown
    }

    func start() {
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.onKeyDown()
            return event
        }

        updateGlobalMonitoring(hasPermission: CGPreflightListenEventAccess())
    }

    func updateGlobalMonitoring(hasPermission: Bool) {
        if hasPermission {
            startGlobalMonitoringIfNeeded()
        } else {
            stopGlobalMonitoring()
        }
    }

    private func startGlobalMonitoringIfNeeded() {
        guard eventTap == nil else {
            if let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return
        }

        let keyDownMask = CGEventMask(1) << CGEventType.keyDown.rawValue
        let callback: CGEventTapCallBack = { _, eventType, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }

            let monitor = Unmanaged<KeyboardActivityMonitor>
                .fromOpaque(userInfo)
                .takeUnretainedValue()

            if eventType == .keyDown {
                monitor.onKeyDown()
            } else if eventType == .tapDisabledByTimeout || eventType == .tapDisabledByUserInput,
                      let eventTap = monitor.eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }

            return Unmanaged.passUnretained(event)
        }

        guard let eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: keyDownMask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        self.eventTap = eventTap
        eventTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    private func stopGlobalMonitoring() {
        if let eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), eventTapSource, .commonModes)
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
        eventTapSource = nil
        eventTap = nil
    }

    func stop() {
        stopGlobalMonitoring()
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        localMonitor = nil
    }

    deinit {
        stop()
    }
}

private final class ComputerUsageMonitor {
    typealias UsageHandler = (_ cpuUsage: Double, _ gpuUsage: Double?) -> Void

    private let samplingQueue = DispatchQueue(
        label: "com.openai.horserunner.computer-usage",
        qos: .utility
    )
    private let onUsage: UsageHandler
    private var timer: DispatchSourceTimer?
    private var previousCPUTicks: [UInt64]?

    init(onUsage: @escaping UsageHandler) {
        self.onUsage = onUsage
    }

    func start() {
        guard timer == nil else { return }

        previousCPUTicks = nil
        let timer = DispatchSource.makeTimerSource(queue: samplingQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(750), leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            self?.sample()
        }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil
        previousCPUTicks = nil
    }

    private func sample() {
        let cpuUsage = sampleCPUUsage()
        let gpuUsage = sampleGPUUsage()

        guard let cpuUsage else { return }
        DispatchQueue.main.async { [onUsage] in
            onUsage(cpuUsage, gpuUsage)
        }
    }

    private func sampleCPUUsage() -> Double? {
        var load = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let ticks = [
            UInt64(load.cpu_ticks.0),
            UInt64(load.cpu_ticks.1),
            UInt64(load.cpu_ticks.2),
            UInt64(load.cpu_ticks.3)
        ]
        guard let previousCPUTicks else {
            self.previousCPUTicks = ticks
            return nil
        }
        self.previousCPUTicks = ticks

        let deltas = zip(ticks, previousCPUTicks).map { current, previous in
            current >= previous ? current - previous : 0
        }
        let total = deltas.reduce(0, +)
        guard total > 0 else { return 0 }

        let idle = deltas[Int(CPU_STATE_IDLE)]
        return min(1, max(0, Double(total - idle) / Double(total)))
    }

    private func sampleGPUUsage() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        ) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        let utilizationKeys = [
            "Device Utilization %",
            "GPU Core Utilization",
            "GPU Activity(%)",
            "GPU Utilization %",
            "Renderer Utilization %",
            "Tiler Utilization %"
        ]
        var highestUsage: Double?
        var service = IOIteratorNext(iterator)

        while service != 0 {
            if let value = IORegistryEntryCreateCFProperty(
                service,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue(),
               let statistics = value as? [String: Any] {
                for key in utilizationKeys {
                    guard let number = statistics[key] as? NSNumber else { continue }
                    let rawValue = number.doubleValue
                    let normalized = rawValue > 1 ? rawValue / 100 : rawValue
                    highestUsage = max(highestUsage ?? 0, min(1, max(0, normalized)))
                }
            }

            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }

        return highestUsage
    }

    deinit {
        stop()
    }
}

private final class HorseRunnerApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let frameInterval: TimeInterval = 1.0 / 30.0
    private let typingTail: TimeInterval = 0.72
    private let sleepDelay: TimeInterval = 30.0
    private let minimumHorseScale: CGFloat = 0.25
    private let maximumHorseScale: CGFloat = 1.25

    private var window: OverlayWindow!
    private var horseView: HorseView!
    private var statusItem: NSStatusItem!
    private var keyboardMonitor: KeyboardActivityMonitor?
    private var computerUsageMonitor: ComputerUsageMonitor?
    private var visibilityHotKey: GlobalHotKey?
    private var animationTimer: Timer?
    private var permissionTimer: Timer?
    private var horseSwitchTimer: Timer?

    private var frames: [String: [NSImage]] = [:]
    private var horses: [HorseDefinition] = []
    private var selectedHorse: HorseDefinition?
    private var state: HorseState = .idle
    private var direction: CGFloat = 1
    private var frameIndex = 0
    private var frameAccumulator: TimeInterval = 0
    private var lastTick = Date.timeIntervalSinceReferenceDate
    private var lastKeyTime = -Double.greatestFiniteMagnitude
    private var lastActivityTime = -Double.greatestFiniteMagnitude
    private var keyTimes: [TimeInterval] = []
    private var previewUntil = -Double.greatestFiniteMagnitude
    private var specialState: HorseState?
    private var specialStateUntil = -Double.greatestFiniteMagnitude
    private var isEnabled: Bool = true
    private var activityMode: ActivityMode = .typing
    private var usageSensitivity = 0.5
    private var cpuUsage = 0.0
    private var gpuUsage: Double?
    private var smoothedComputerUsage = 0.0
    private var usageIsActive = false
    private var staysBehindApps: Bool = false
    private var isHorseVisible: Bool = true
    private var naturalCanvasSize = NSSize.zero
    private var horseScale: CGFloat = 0.4
    private var automaticHorseSwitchMinutes = 60

    private var enabledMenuItem: NSMenuItem!
    private var activityModeMenu: NSMenu!
    private var staysBehindAppsMenuItem: NSMenuItem!
    private var visibilityMenuItem: NSMenuItem!
    private var horseMenu: NSMenu!
    private var automaticHorseSwitchMenu: NSMenu!
    private var permissionMenuItem: NSMenuItem!
    private var launchAtLoginMenuItem: NSMenuItem!
    private var sizeSlider: NSSlider!
    private var sizeLabel: NSTextField!
    private var sensitivitySlider: NSSlider!
    private var sensitivityLabel: NSTextField!
    private var currentUsageLabel: NSTextField!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let launchTime = Date.timeIntervalSinceReferenceDate
        lastTick = launchTime
        lastKeyTime = launchTime - typingTail
        lastActivityTime = launchTime

        if UserDefaults.standard.object(forKey: "TypingAnimationEnabled") != nil {
            isEnabled = UserDefaults.standard.bool(forKey: "TypingAnimationEnabled")
        }
        if let savedMode = UserDefaults.standard.string(forKey: "ActivityMode"),
           let mode = ActivityMode(rawValue: savedMode) {
            activityMode = mode
        }
        if UserDefaults.standard.object(forKey: "UsageSensitivity") != nil {
            usageSensitivity = min(
                1,
                max(0, UserDefaults.standard.double(forKey: "UsageSensitivity"))
            )
        }
        staysBehindApps = UserDefaults.standard.bool(forKey: "StaysBehindApps")
        if UserDefaults.standard.object(forKey: "HorseScale") != nil {
            horseScale = min(
                maximumHorseScale,
                max(minimumHorseScale, CGFloat(UserDefaults.standard.double(forKey: "HorseScale")))
            )
        }
        if UserDefaults.standard.object(forKey: "AutomaticHorseSwitchMinutes") != nil {
            let savedMinutes = UserDefaults.standard.integer(forKey: "AutomaticHorseSwitchMinutes")
            if [0, 15, 60, 120].contains(savedMinutes) {
                automaticHorseSwitchMinutes = savedMinutes
            }
        } else {
            UserDefaults.standard.set(
                automaticHorseSwitchMinutes,
                forKey: "AutomaticHorseSwitchMinutes"
            )
        }

        do {
            try loadHorseCatalog()
        } catch {
            showFatalError(error.localizedDescription)
            return
        }

        createWindow()
        createStatusMenu()
        registerVisibilityHotKey()
        startKeyboardMonitoring()
        configureComputerUsageMonitoring()
        scheduleHorseSwitchTimer()

        animationTimer = Timer.scheduledTimer(
            timeInterval: frameInterval,
            target: self,
            selector: #selector(tick),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(animationTimer!, forMode: .common)

        permissionTimer = Timer.scheduledTimer(
            timeInterval: 1.0,
            target: self,
            selector: #selector(syncInputMonitoringPermission),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(permissionTimer!, forMode: .common)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.requestInputMonitoringIfNeeded()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        visibilityHotKey?.stop()
        keyboardMonitor?.stop()
        computerUsageMonitor?.stop()
        animationTimer?.invalidate()
        permissionTimer?.invalidate()
        horseSwitchTimer?.invalidate()
    }

    private func loadHorseCatalog() throws {
        guard let resourceURL = Bundle.main.resourceURL else {
            throw RunnerError("The app resources folder could not be found.")
        }

        let horsesURL = resourceURL.appendingPathComponent("horses", isDirectory: true)
        let directories = try FileManager.default.contentsOfDirectory(
            at: horsesURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }

        var definitions: [HorseDefinition] = []
        var seenIDs = Set<String>()
        var defaultCount = 0

        for directory in directories {
            let manifestURL = directory.appendingPathComponent("horse.json")
            let manifest: HorseManifest
            do {
                let data = try Data(contentsOf: manifestURL)
                manifest = try JSONDecoder().decode(HorseManifest.self, from: data)
            } catch {
                throw RunnerError(
                    "Could not read horse manifest at \(manifestURL.path): \(error.localizedDescription)"
                )
            }

            guard manifest.schemaVersion == 1 else {
                throw RunnerError("Unsupported schemaVersion for horse \(manifest.id). Expected 1.")
            }
            guard manifest.id == directory.lastPathComponent,
                  manifest.id.range(
                    of: #"^[a-z0-9][a-z0-9-]*$"#,
                    options: .regularExpression
                  ) != nil else {
                throw RunnerError(
                    "Horse id must match its folder name and use lowercase letters, numbers, or hyphens: \(directory.lastPathComponent)"
                )
            }
            guard !manifest.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw RunnerError("Horse \(manifest.id) needs a displayName.")
            }
            guard seenIDs.insert(manifest.id).inserted else {
                throw RunnerError("Duplicate horse id: \(manifest.id).")
            }
            if manifest.isDefault == true {
                defaultCount += 1
            }

            definitions.append(HorseDefinition(
                manifest: manifest,
                framesURL: directory.appendingPathComponent("frames", isDirectory: true)
            ))
        }

        guard !definitions.isEmpty else {
            throw RunnerError("No horses were found in the app resources.")
        }
        guard defaultCount <= 1 else {
            throw RunnerError("Only one horse can have isDefault set to true.")
        }

        horses = definitions.sorted {
            $0.manifest.displayName.localizedStandardCompare($1.manifest.displayName) == .orderedAscending
        }

        let previousHorseID = UserDefaults.standard.string(forKey: "SelectedHorseID")
        let launchCandidates = horses.count > 1
            ? horses.filter { $0.manifest.id != previousHorseID }
            : horses
        let initialHorse = launchCandidates.randomElement() ?? horses[0]
        frames = try loadFrames(for: initialHorse)
        selectedHorse = initialHorse
        UserDefaults.standard.set(initialHorse.manifest.id, forKey: "SelectedHorseID")
    }

    private func loadFrames(for horse: HorseDefinition) throws -> [String: [NSImage]] {
        var loadedFrames: [String: [NSImage]] = [:]

        for name in HorseState.requiredFrameNames {
            let folder = horse.framesURL.appendingPathComponent(name, isDirectory: true)
            let urls = try FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil
            )
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

            let images = urls.compactMap(NSImage.init(contentsOf:))
            guard !images.isEmpty else {
                throw RunnerError(
                    "No animation frames were found for \(horse.manifest.displayName): \(name)."
                )
            }
            loadedFrames[name] = images
        }

        return loadedFrames
    }

    private func updateNaturalCanvasSize() {
        let images = frames.values.flatMap { $0 }
        naturalCanvasSize = images.reduce(NSSize.zero) { size, image in
            NSSize(width: max(size.width, image.size.width), height: max(size.height, image.size.height))
        }
    }

    private func createWindow() {
        updateNaturalCanvasSize()
        let canvasSize = scaledCanvasSize()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: screen.midX - canvasSize.width / 2,
            y: screen.minY + 18
        )

        window = OverlayWindow(
            contentRect: NSRect(origin: origin, size: canvasSize),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isMovableByWindowBackground = false

        horseView = HorseView(frame: NSRect(origin: .zero, size: canvasSize))
        horseView.imageScaling = .scaleProportionallyUpOrDown
        horseView.imageAlignment = .alignCenter
        horseView.image = frames["idle"]?.first
        horseView.wantsLayer = true
        horseView.layer?.backgroundColor = NSColor.clear.cgColor
        horseView.onClick = { [weak self] in
            self?.playSpecialState(.pet, duration: 1.45)
        }
        horseView.onDoubleClick = { [weak self] in
            self?.playSpecialState(.eat, duration: 2.1)
        }
        horseView.onRightClick = { [weak self] in
            self?.showStatusMenu()
        }

        window.contentView = horseView
        applyWindowLayer()
    }

    private func createStatusMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.title = "🐎"
        statusItem.button?.toolTip = selectedHorse.map {
            "Horse Runner — \($0.manifest.displayName)"
        } ?? "Horse Runner"

        let menu = NSMenu()
        menu.delegate = self

        enabledMenuItem = NSMenuItem(
            title: "Horse Running",
            action: #selector(toggleEnabled),
            keyEquivalent: ""
        )
        enabledMenuItem.target = self
        menu.addItem(enabledMenuItem)

        let activityModeMenuItem = NSMenuItem(title: "Run Based On", action: nil, keyEquivalent: "")
        activityModeMenu = NSMenu(title: "Run Based On")
        for mode in ActivityMode.allCases {
            let item = NSMenuItem(
                title: mode.title,
                action: #selector(changeActivityMode(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.rawValue
            activityModeMenu.addItem(item)
        }
        activityModeMenuItem.submenu = activityModeMenu
        menu.addItem(activityModeMenuItem)
        menu.addItem(makeSensitivityMenuItem())

        let horseMenuItem = NSMenuItem(title: "Horse", action: nil, keyEquivalent: "")
        horseMenu = NSMenu(title: "Horse")
        horseMenuItem.submenu = horseMenu
        menu.addItem(horseMenuItem)
        rebuildHorseMenu()

        staysBehindAppsMenuItem = NSMenuItem(
            title: "Stay Behind Other Apps",
            action: #selector(toggleStaysBehindApps),
            keyEquivalent: ""
        )
        staysBehindAppsMenuItem.target = self
        menu.addItem(staysBehindAppsMenuItem)

        visibilityMenuItem = NSMenuItem(
            title: "Hide Horse",
            action: #selector(toggleHorseVisibility),
            keyEquivalent: "h"
        )
        visibilityMenuItem.keyEquivalentModifierMask = [.command, .shift]
        visibilityMenuItem.target = self
        menu.addItem(visibilityMenuItem)

        menu.addItem(makeSizeMenuItem())

        permissionMenuItem = NSMenuItem(
            title: "Input Monitoring",
            action: #selector(openInputMonitoringSettings),
            keyEquivalent: ""
        )
        permissionMenuItem.target = self
        menu.addItem(permissionMenuItem)

        menu.addItem(.separator())
        menu.addItem(menuItem(title: "Preview Run", action: #selector(previewRun)))
        menu.addItem(menuItem(title: "Center Horse", action: #selector(centerHorse)))

        launchAtLoginMenuItem = menuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin)
        )
        menu.addItem(launchAtLoginMenuItem)

        menu.addItem(.separator())
        menu.addItem(menuItem(title: "Quit Horse Runner", action: #selector(quit)))
        statusItem.menu = menu
        refreshMenuState()
    }

    private func makeSizeMenuItem() -> NSMenuItem {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 58))

        sizeLabel = NSTextField(labelWithString: "")
        sizeLabel.frame = NSRect(x: 14, y: 34, width: 212, height: 18)
        sizeLabel.font = .menuFont(ofSize: 13)
        container.addSubview(sizeLabel)

        sizeSlider = NSSlider(
            value: Double(horseScale),
            minValue: Double(minimumHorseScale),
            maxValue: Double(maximumHorseScale),
            target: self,
            action: #selector(changeHorseSize(_:))
        )
        sizeSlider.frame = NSRect(x: 14, y: 7, width: 212, height: 24)
        sizeSlider.isContinuous = true
        container.addSubview(sizeSlider)

        let item = NSMenuItem()
        item.view = container
        return item
    }

    private func makeSensitivityMenuItem() -> NSMenuItem {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 76))

        sensitivityLabel = NSTextField(labelWithString: "")
        sensitivityLabel.frame = NSRect(x: 14, y: 52, width: 232, height: 18)
        sensitivityLabel.font = .menuFont(ofSize: 13)
        container.addSubview(sensitivityLabel)

        sensitivitySlider = NSSlider(
            value: usageSensitivity,
            minValue: 0,
            maxValue: 1,
            target: self,
            action: #selector(changeUsageSensitivity(_:))
        )
        sensitivitySlider.frame = NSRect(x: 14, y: 27, width: 232, height: 24)
        sensitivitySlider.isContinuous = true
        container.addSubview(sensitivitySlider)

        currentUsageLabel = NSTextField(labelWithString: "")
        currentUsageLabel.frame = NSRect(x: 14, y: 7, width: 232, height: 17)
        currentUsageLabel.font = .menuFont(ofSize: 11)
        currentUsageLabel.textColor = .secondaryLabelColor
        container.addSubview(currentUsageLabel)

        let item = NSMenuItem()
        item.view = container
        return item
    }

    private func menuItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func rebuildHorseMenu() {
        horseMenu.removeAllItems()
        for horse in horses {
            let item = NSMenuItem(
                title: horse.manifest.displayName,
                action: #selector(selectHorse(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = horse.manifest.id
            item.state = horse.manifest.id == selectedHorse?.manifest.id ? .on : .off
            horseMenu.addItem(item)
        }

        horseMenu.addItem(.separator())
        let automaticSwitchItem = NSMenuItem(
            title: "Automatic Switching",
            action: nil,
            keyEquivalent: ""
        )
        automaticHorseSwitchMenu = NSMenu(title: "Automatic Switching")
        for (title, minutes) in [
            ("Off", 0),
            ("Every 15 Minutes", 15),
            ("Every 60 Minutes", 60),
            ("Every 120 Minutes", 120)
        ] {
            let item = NSMenuItem(
                title: title,
                action: #selector(changeAutomaticHorseSwitchInterval(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = minutes
            automaticHorseSwitchMenu.addItem(item)
        }
        automaticSwitchItem.submenu = automaticHorseSwitchMenu
        horseMenu.addItem(automaticSwitchItem)
    }

    private func scaledCanvasSize() -> NSSize {
        NSSize(
            width: max(1, (naturalCanvasSize.width * horseScale).rounded()),
            height: max(1, (naturalCanvasSize.height * horseScale).rounded())
        )
    }

    private func applyWindowLayer() {
        guard window != nil else { return }

        window.level = staysBehindApps ? .normal : .floating
        guard isHorseVisible else { return }

        if staysBehindApps {
            window.orderBack(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    private func registerVisibilityHotKey() {
        let hotKey = GlobalHotKey { [weak self] in
            self?.toggleHorseVisibility()
        }
        if hotKey.start() {
            visibilityHotKey = hotKey
        }
    }

    private func resizeHorse() {
        guard window != nil, horseView != nil else { return }

        let oldFrame = window.frame
        let newSize = scaledCanvasSize()
        var origin = NSPoint(
            x: oldFrame.midX - newSize.width / 2,
            y: oldFrame.minY
        )

        if let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            let leftEdge = screen.minX - newSize.width * 0.22
            let rightEdge = screen.maxX - newSize.width * 0.78
            origin.x = min(max(leftEdge, origin.x), rightEdge)
            origin.y = min(
                max(screen.minY + 8, origin.y),
                screen.maxY - newSize.height - 8
            )
        }

        window.setFrame(NSRect(origin: origin, size: newSize), display: true)
        horseView.frame = NSRect(origin: .zero, size: newSize)
    }

    private func startKeyboardMonitoring() {
        keyboardMonitor = KeyboardActivityMonitor { [weak self] in
            DispatchQueue.main.async {
                self?.registerKeyActivity()
            }
        }
        keyboardMonitor?.start()
    }

    private func configureComputerUsageMonitoring() {
        if computerUsageMonitor == nil {
            computerUsageMonitor = ComputerUsageMonitor { [weak self] cpuUsage, gpuUsage in
                self?.registerComputerUsage(cpu: cpuUsage, gpu: gpuUsage)
            }
        }

        if isEnabled && activityMode == .computerUsage {
            computerUsageMonitor?.start()
        } else {
            computerUsageMonitor?.stop()
            usageIsActive = false
        }
    }

    private func registerComputerUsage(cpu: Double, gpu: Double?) {
        cpuUsage = cpu
        gpuUsage = gpu
        let measuredUsage = gpu.map { (cpu + $0) / 2 } ?? cpu
        smoothedComputerUsage = smoothedComputerUsage == 0
            ? measuredUsage
            : smoothedComputerUsage * 0.55 + measuredUsage * 0.45
        updateUsageActivity()
        refreshUsageLabels()
    }

    private func usageStartThreshold() -> Double {
        0.70 - usageSensitivity * 0.55
    }

    private func updateUsageActivity() {
        let startThreshold = usageStartThreshold()
        let stopThreshold = max(0.05, startThreshold - 0.08)
        usageIsActive = usageIsActive
            ? smoothedComputerUsage >= stopThreshold
            : smoothedComputerUsage >= startThreshold

        if usageIsActive {
            lastActivityTime = Date.timeIntervalSinceReferenceDate
            specialState = nil
        }
    }

    private func computerUsageIntensity() -> Double {
        guard usageIsActive else { return 0 }
        let threshold = usageStartThreshold()
        return min(1, max(0, (smoothedComputerUsage - threshold) / (1 - threshold)))
    }

    private func registerKeyActivity() {
        guard isEnabled, activityMode == .typing else { return }
        let now = Date.timeIntervalSinceReferenceDate
        lastKeyTime = now
        lastActivityTime = now
        keyTimes.append(now)
        specialState = nil
        setState(.run)
    }

    private func playSpecialState(_ nextState: HorseState, duration: TimeInterval) {
        let now = Date.timeIntervalSinceReferenceDate
        specialState = nextState
        specialStateUntil = now + duration
        setState(nextState)
    }

    private func setState(_ nextState: HorseState) {
        guard state != nextState else { return }
        state = nextState
        frameIndex = 0
        frameAccumulator = 0
    }

    private func resolvedState(at now: TimeInterval) -> HorseState {
        let activityIsRunning: Bool
        switch activityMode {
        case .typing:
            activityIsRunning = isEnabled && now - lastKeyTime < typingTail
        case .computerUsage:
            activityIsRunning = isEnabled && usageIsActive
        }

        if activityIsRunning || now < previewUntil {
            return .run
        }
        if let specialState, now < specialStateUntil {
            return specialState
        }
        specialState = nil
        if now - lastActivityTime > sleepDelay && now >= previewUntil {
            return .sleep
        }
        return .idle
    }

    private func frameName(for state: HorseState) -> String {
        direction < 0 ? "\(state.rawValue)_left" : state.rawValue
    }

    private func animationStep(for state: HorseState) -> TimeInterval {
        switch state {
        case .run: return 0.075
        case .sleep: return 0.22
        default: return 0.11
        }
    }

    private func typingRate(at now: TimeInterval) -> Double {
        let windowDuration = 1.2
        keyTimes.removeAll { now - $0 > windowDuration }
        let measured = Double(keyTimes.count) / windowDuration
        return now < previewUntil ? max(measured, 6.0) : measured
    }

    private func moveHorse(deltaTime: TimeInterval, now: TimeInterval) {
        guard state == .run,
              let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }

        let speed: Double
        if now < previewUntil {
            speed = 210
        } else {
            switch activityMode {
            case .typing:
                speed = min(310.0, 105.0 + typingRate(at: now) * 17.0)
            case .computerUsage:
                speed = 105.0 + computerUsageIntensity() * 205.0
            }
        }
        var frame = window.frame
        frame.origin.x += direction * CGFloat(speed * deltaTime)

        let leftEdge = screen.minX - frame.width * 0.22
        let rightEdge = screen.maxX - frame.width * 0.78
        if frame.origin.x <= leftEdge {
            frame.origin.x = leftEdge
            direction = 1
            frameIndex = 0
        } else if frame.origin.x >= rightEdge {
            frame.origin.x = rightEdge
            direction = -1
            frameIndex = 0
        }

        frame.origin.y = min(
            max(screen.minY + 8, frame.origin.y),
            screen.maxY - frame.height - 8
        )
        window.setFrameOrigin(frame.origin)
    }

    @objc private func tick() {
        let now = Date.timeIntervalSinceReferenceDate
        let deltaTime = min(0.1, max(0, now - lastTick))
        lastTick = now

        setState(resolvedState(at: now))
        frameAccumulator += deltaTime

        let name = frameName(for: state)
        guard let images = frames[name], !images.isEmpty else { return }

        if frameAccumulator >= animationStep(for: state) {
            frameAccumulator.formTruncatingRemainder(dividingBy: animationStep(for: state))
            frameIndex = (frameIndex + 1) % images.count
        }
        horseView.image = images[frameIndex % images.count]
        moveHorse(deltaTime: deltaTime, now: now)
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenuState()
    }

    func menuDidClose(_ menu: NSMenu) {
        if staysBehindApps && isHorseVisible {
            window.orderBack(nil)
        }
    }

    private func refreshMenuState() {
        enabledMenuItem?.state = isEnabled ? .on : .off
        for item in activityModeMenu?.items ?? [] {
            item.state = (item.representedObject as? String) == activityMode.rawValue ? .on : .off
        }
        staysBehindAppsMenuItem?.state = staysBehindApps ? .on : .off
        visibilityMenuItem?.title = isHorseVisible ? "Hide Horse" : "Show Horse"
        sizeSlider?.doubleValue = Double(horseScale)
        sizeLabel?.stringValue = "Horse Size: \(Int((horseScale * 100).rounded()))%"
        sensitivitySlider?.doubleValue = usageSensitivity
        refreshUsageLabels()
        for item in horseMenu?.items ?? [] {
            item.state = (item.representedObject as? String) == selectedHorse?.manifest.id ? .on : .off
        }
        for item in automaticHorseSwitchMenu?.items ?? [] {
            item.state = item.tag == automaticHorseSwitchMinutes ? .on : .off
        }

        let hasPermission = CGPreflightListenEventAccess()
        permissionMenuItem?.title = hasPermission
            ? "Input Monitoring: Allowed"
            : "Input Monitoring: Open Settings…"
        permissionMenuItem?.state = hasPermission ? .on : .off

        if #available(macOS 13.0, *) {
            launchAtLoginMenuItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
            launchAtLoginMenuItem?.isEnabled = true
        } else {
            launchAtLoginMenuItem?.state = .off
            launchAtLoginMenuItem?.isEnabled = false
        }
    }

    @objc private func syncInputMonitoringPermission() {
        let hasPermission = CGPreflightListenEventAccess()
        keyboardMonitor?.updateGlobalMonitoring(hasPermission: hasPermission)
        refreshMenuState()
    }

    @objc private func requestInputMonitoringIfNeeded() {
        guard !CGPreflightListenEventAccess() else {
            syncInputMonitoringPermission()
            return
        }
        _ = CGRequestListenEventAccess()
        syncInputMonitoringPermission()
    }

    @objc private func toggleEnabled() {
        isEnabled.toggle()
        UserDefaults.standard.set(isEnabled, forKey: "TypingAnimationEnabled")
        if !isEnabled {
            keyTimes.removeAll()
            previewUntil = -Double.greatestFiniteMagnitude
            setState(.idle)
        }
        configureComputerUsageMonitoring()
        refreshMenuState()
    }

    @objc private func changeActivityMode(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = ActivityMode(rawValue: rawValue),
              mode != activityMode else { return }

        activityMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "ActivityMode")
        keyTimes.removeAll()
        usageIsActive = false
        smoothedComputerUsage = 0
        lastActivityTime = Date.timeIntervalSinceReferenceDate
        specialState = nil
        previewUntil = -Double.greatestFiniteMagnitude
        setState(.idle)
        configureComputerUsageMonitoring()
        refreshMenuState()
    }

    @objc private func changeUsageSensitivity(_ sender: NSSlider) {
        usageSensitivity = min(1, max(0, sender.doubleValue))
        UserDefaults.standard.set(usageSensitivity, forKey: "UsageSensitivity")
        updateUsageActivity()
        refreshUsageLabels()
    }

    private func refreshUsageLabels() {
        sensitivityLabel?.stringValue = "Usage Sensitivity: \(Int((usageSensitivity * 100).rounded()))%"

        let cpuText = "CPU \(Int((cpuUsage * 100).rounded()))%"
        let gpuText = gpuUsage.map { "GPU \(Int(($0 * 100).rounded()))%" } ?? "GPU unavailable"
        let combinedUsage = gpuUsage.map { (cpuUsage + $0) / 2 } ?? cpuUsage
        let averageText = "Avg \(Int((combinedUsage * 100).rounded()))%"
        currentUsageLabel?.stringValue = "Now: \(cpuText) · \(gpuText) · \(averageText)"
    }

    @objc private func toggleStaysBehindApps() {
        staysBehindApps.toggle()
        UserDefaults.standard.set(staysBehindApps, forKey: "StaysBehindApps")
        applyWindowLayer()
        refreshMenuState()
    }

    @objc private func selectHorse(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let horse = horses.first(where: { $0.manifest.id == id }) else { return }

        if horse.manifest.id == selectedHorse?.manifest.id {
            scheduleHorseSwitchTimer()
            return
        }

        do {
            try switchHorse(to: horse)
            scheduleHorseSwitchTimer()
        } catch {
            showAlert(
                title: "Couldn’t Change Horse",
                message: error.localizedDescription
            )
        }
    }

    private func switchHorse(to horse: HorseDefinition) throws {
        frames = try loadFrames(for: horse)
        selectedHorse = horse
        UserDefaults.standard.set(horse.manifest.id, forKey: "SelectedHorseID")

        updateNaturalCanvasSize()
        frameIndex = 0
        frameAccumulator = 0
        horseView.image = frames[frameName(for: state)]?.first
        resizeHorse()
        statusItem.button?.toolTip = "Horse Runner — \(horse.manifest.displayName)"
        refreshMenuState()
    }

    private func randomHorse(excluding horseID: String?) -> HorseDefinition? {
        let alternatives = horses.filter { $0.manifest.id != horseID }
        return (alternatives.isEmpty ? horses : alternatives).randomElement()
    }

    private func scheduleHorseSwitchTimer() {
        horseSwitchTimer?.invalidate()
        horseSwitchTimer = nil

        guard automaticHorseSwitchMinutes > 0, horses.count > 1 else { return }

        let timer = Timer(
            timeInterval: TimeInterval(automaticHorseSwitchMinutes * 60),
            target: self,
            selector: #selector(switchHorseAutomatically),
            userInfo: nil,
            repeats: true
        )
        horseSwitchTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func changeAutomaticHorseSwitchInterval(_ sender: NSMenuItem) {
        guard [0, 15, 60, 120].contains(sender.tag) else { return }

        automaticHorseSwitchMinutes = sender.tag
        UserDefaults.standard.set(
            automaticHorseSwitchMinutes,
            forKey: "AutomaticHorseSwitchMinutes"
        )
        scheduleHorseSwitchTimer()
        refreshMenuState()
    }

    @objc private func switchHorseAutomatically() {
        guard let horse = randomHorse(excluding: selectedHorse?.manifest.id) else { return }

        do {
            try switchHorse(to: horse)
        } catch {
            NSLog("Horse Runner could not switch horses automatically: %@", error.localizedDescription)
        }
    }

    @objc private func toggleHorseVisibility() {
        isHorseVisible.toggle()
        if isHorseVisible {
            applyWindowLayer()
        } else {
            window.orderOut(nil)
        }
        refreshMenuState()
    }

    @objc private func changeHorseSize(_ sender: NSSlider) {
        horseScale = min(
            maximumHorseScale,
            max(minimumHorseScale, CGFloat(sender.doubleValue))
        )
        UserDefaults.standard.set(Double(horseScale), forKey: "HorseScale")
        sizeLabel.stringValue = "Horse Size: \(Int((horseScale * 100).rounded()))%"
        resizeHorse()
    }

    @objc private func previewRun() {
        let now = Date.timeIntervalSinceReferenceDate
        previewUntil = now + 2.5
        specialState = nil
        setState(.run)
    }

    @objc private func centerHorse() {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        window.setFrameOrigin(NSPoint(
            x: screen.midX - window.frame.width / 2,
            y: screen.minY + 18
        ))
        direction = 1
    }

    @objc private func openInputMonitoringSettings() {
        if !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
        }
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func toggleLaunchAtLogin() {
        guard #available(macOS 13.0, *) else { return }
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert(
                title: "Couldn’t Change Login Setting",
                message: error.localizedDescription
            )
        }
        refreshMenuState()
    }

    @objc private func showStatusMenu() {
        statusItem.button?.performClick(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func showAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    private func showFatalError(_ message: String) {
        showAlert(title: "Horse Runner Couldn’t Start", message: message)
        NSApp.terminate(nil)
    }
}

private struct RunnerError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

let app = NSApplication.shared
private let delegate = HorseRunnerApp()
app.delegate = delegate
app.run()
