import AppKit
import Foundation
import ServiceManagement

// MARK: - Config & Preferences

struct AppConfig: Decodable {
    var recordings_dir: String?
    var max_size_mb: Double?
    var audio_max_size_mb: Double?
    var audio_bitrate_kbps: Int?
    var default_voice: Bool?
    var show_clicks: Bool?
    var ui_language: String?
}

final class AppPrefs {
    private let d = UserDefaults.standard

    var side: String {
        get { d.string(forKey: "workrec.side") == "left" ? "left" : "right" }
        set { d.set(newValue == "left" ? "left" : "right", forKey: "workrec.side") }
    }

    var yFrac: CGFloat {
        get {
            let v = d.double(forKey: "workrec.yfrac")
            return v > 0.05 && v < 0.95 ? CGFloat(v) : 0.42
        }
        set { d.set(Double(min(max(newValue, 0.12), 0.88)), forKey: "workrec.yfrac") }
    }

    var showMenuBarIcon: Bool {
        get { d.object(forKey: "workrec.menuBarIcon") == nil ? true : d.bool(forKey: "workrec.menuBarIcon") }
        set { d.set(newValue, forKey: "workrec.menuBarIcon") }
    }
}

private let isJapanese: Bool = {
    (Locale.preferredLanguages.first ?? "en").hasPrefix("ja")
}()

private func L(_ ja: String, _ en: String) -> String {
    isJapanese ? ja : en
}

// MARK: - Palette

private enum Palette {
    static let bg = NSColor(calibratedRed: 0.04, green: 0.04, blue: 0.05, alpha: 0.98)
    static let tipBg = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.08, alpha: 0.96)
    static let tipBorder = NSColor(calibratedWhite: 1.0, alpha: 0.14)
    static let dim = NSColor(calibratedWhite: 0.28, alpha: 1.0)
    static let gray = NSColor(calibratedWhite: 0.68, alpha: 1.0)
    static let white = NSColor(calibratedWhite: 0.95, alpha: 1.0)
    static let red = NSColor(calibratedRed: 0.96, green: 0.23, blue: 0.21, alpha: 1.0)
    static let blue = NSColor(calibratedRed: 0.24, green: 0.67, blue: 1.0, alpha: 1.0)
    static let green = NSColor(calibratedRed: 0.36, green: 0.80, blue: 0.45, alpha: 1.0)
    static let amber = NSColor(calibratedRed: 0.96, green: 0.68, blue: 0.20, alpha: 1.0)
}

enum ButtonState {
    case idle
    case recording(started: Date)
    case saving
    case shrinking
    case copied(sizeText: String)
}

// MARK: - Tooltip Panel

final class TooltipPanel: NSPanel {
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        if ProcessInfo.processInfo.environment["WORKREC_ALLOW_CAPTURE"] != "1" {
            sharingType = .none
        }
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let box = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 32))
        box.wantsLayer = true
        box.layer?.backgroundColor = Palette.tipBg.cgColor
        box.layer?.cornerRadius = 9
        box.layer?.borderColor = Palette.tipBorder.cgColor
        box.layer?.borderWidth = 1

        label.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = Palette.white
        label.lineBreakMode = .byTruncatingTail
        box.addSubview(label)
        contentView = box
    }

    func show(text: String, anchorRect: NSRect, side: String, screenFrame: NSRect) {
        label.stringValue = text
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let tw = (text as NSString).size(withAttributes: [.font: font]).width
        let w = min(max(ceil(tw) + 34, 140), 460)
        let h: CGFloat = 32
        contentView?.frame = NSRect(x: 0, y: 0, width: w, height: h)
        label.frame = NSRect(x: 12, y: 7, width: w - 20, height: 17)

        let x = (side == "left") ? (anchorRect.maxX + 8) : (anchorRect.minX - w - 8)
        var y = anchorRect.midY - h / 2
        y = max(screenFrame.minY + 12, min(screenFrame.maxY - h - 12, y))
        setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        orderFrontRegardless()
    }
}

// MARK: - Recorder Notch View

final class RecorderNotchView: NSView {
    static let openW: CGFloat = 56
    static let restW: CGFloat = 6
    static let bodyH: CGFloat = 124
    static let fillet: CGFloat = 10

    var side: String = "right"
    var currentW: CGFloat = RecorderNotchView.restW
    var recState: ButtonState = .idle
    var audState: ButtonState = .idle
    var hoveredButton: Int? = nil // 0 = Record, 1 = Audio
    var pulsePhase: CGFloat = 0

    var onRecordClick: ((NSEvent.ModifierFlags) -> Void)?
    var onAudioClick: ((NSEvent.ModifierFlags) -> Void)?
    var onRightClick: (() -> Void)?
    var onDragDelta: ((NSPoint) -> Void)?
    var onDragEnd: ((NSPoint) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var dragging = false

    override var isFlipped: Bool { true }

    static var totalH: CGFloat { bodyH + fillet * 2 }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let bodyH = RecorderNotchView.bodyH
        let w = currentW
        let rf = RecorderNotchView.fillet
        let r = min(rf, w / 2)
        let R = min(15, max(1, w - r))
        let top = rf - r
        let k: CGFloat = 0.5523

        let path = CGMutablePath()
        let xOffset = (side == "right") ? (bounds.width - w) : 0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let mappedX = (side == "left") ? (w - x) : x
            return CGPoint(x: xOffset + mappedX, y: y)
        }

        path.move(to: pt(w, top))
        path.addCurve(to: pt(w - r, top + r), control1: pt(w, top + k * r), control2: pt(w - r + k * r, top + r))
        path.addLine(to: pt(R, rf))
        path.addCurve(to: pt(0, rf + R), control1: pt(R - k * R, rf), control2: pt(0, rf + R - k * R))
        path.addLine(to: pt(0, rf + bodyH - R))
        path.addCurve(to: pt(R, rf + bodyH), control1: pt(0, rf + bodyH - R + k * R), control2: pt(R - k * R, rf + bodyH))
        path.addLine(to: pt(w - r, rf + bodyH))
        path.addCurve(to: pt(w, rf + bodyH + r), control1: pt(w - r + k * r, rf + bodyH), control2: pt(w, rf + bodyH + r - k * r))
        path.closeSubpath()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(Palette.bg.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Active indicator bar when collapsed
        if w <= 12 {
            let barX = (side == "right") ? (bounds.width - 4) : 1
            if case .recording = recState {
                Palette.red.setFill()
                NSBezierPath(roundedRect: NSRect(x: barX, y: rf + 24, width: 3, height: 26), xRadius: 1.5, yRadius: 1.5).fill()
            } else if case .recording = audState {
                Palette.blue.setFill()
                NSBezierPath(roundedRect: NSRect(x: barX, y: rf + 74, width: 3, height: 26), xRadius: 1.5, yRadius: 1.5).fill()
            }
            return
        }

        let alpha = max(0, min(1, (w - 18) / (RecorderNotchView.openW - 22)))
        if alpha <= 0.02 { return }
        let cx = (side == "right") ? (bounds.width - w / 2) : (w / 2)

        drawButton(idx: 0, cx: cx, cy: rf + 31, state: recState, isAudio: false, alpha: alpha)
        drawButton(idx: 1, cx: cx, cy: rf + 91, state: audState, isAudio: true, alpha: alpha)
    }

    private func drawButton(idx: Int, cx: CGFloat, cy: CGFloat, state: ButtonState, isAudio: Bool, alpha: CGFloat) {
        if hoveredButton == idx {
            let hr = NSRect(x: cx - 23, y: cy - 20, width: 46, height: 50)
            NSColor(calibratedWhite: 1.0, alpha: 0.08 * alpha).setFill()
            NSBezierPath(roundedRect: hr, xRadius: 10, yRadius: 10).fill()
        }

        let radius: CGFloat = 13.0
        let ringColor: NSColor
        var labelText: String
        var ringFrac: CGFloat = 0

        switch state {
        case .idle:
            ringColor = Palette.dim
            labelText = isAudio ? L("録音", "Audio") : L("録画", "Record")
        case .recording(let started):
            let pulse = 0.65 + 0.35 * sin(pulsePhase)
            ringColor = (isAudio ? Palette.blue : Palette.red).withAlphaComponent(pulse)
            let secs = max(0, Int(Date().timeIntervalSince(started)))
            labelText = String(format: "%d:%02d", secs / 60, secs % 60)
            ringFrac = 1.0
        case .saving:
            ringColor = Palette.amber
            labelText = L("保存中", "Saving")
            ringFrac = 0.5
        case .shrinking:
            ringColor = Palette.amber
            labelText = L("軽量化", "Shrink")
            ringFrac = 0.75
        case .copied:
            ringColor = Palette.green
            labelText = L("コピー済", "Copied")
            ringFrac = 1.0
        }

        // Base ring
        let baseRing = NSBezierPath()
        baseRing.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: radius, startAngle: 0, endAngle: 360)
        baseRing.lineWidth = 2.4
        Palette.dim.withAlphaComponent(alpha).setStroke()
        baseRing.stroke()

        if ringFrac > 0 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: radius, startAngle: -90, endAngle: -90 + 360 * ringFrac, clockwise: false)
            arc.lineWidth = 2.5
            ringColor.withAlphaComponent(alpha).setStroke()
            arc.stroke()
        }

        // Center glyph
        switch state {
        case .recording:
            // Stop square
            let sq = NSRect(x: cx - 4.5, y: cy - 4.5, width: 9, height: 9)
            (isAudio ? Palette.blue : Palette.red).withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: sq, xRadius: 2, yRadius: 2).fill()
        case .copied:
            // Checkmark
            let chk = NSBezierPath()
            chk.move(to: NSPoint(x: cx - 5, y: cy + 0.5))
            chk.line(to: NSPoint(x: cx - 1.5, y: cy + 4))
            chk.line(to: NSPoint(x: cx + 5.5, y: cy - 3.5))
            chk.lineWidth = 2.2
            chk.lineCapStyle = .round
            chk.lineJoinStyle = .round
            Palette.green.withAlphaComponent(alpha).setStroke()
            chk.stroke()
        case .saving, .shrinking:
            let dot = NSRect(x: cx - 3, y: cy - 3, width: 6, height: 6)
            Palette.amber.withAlphaComponent(alpha).setFill()
            NSBezierPath(ovalIn: dot).fill()
        case .idle:
            if isAudio {
                // Waveform bars
                let heights: [CGFloat] = [5, 10, 7]
                for (i, h) in heights.enumerated() {
                    let bx = cx - 5 + CGFloat(i) * 4.2
                    let bar = NSRect(x: bx, y: cy - h / 2, width: 2.2, height: h)
                    Palette.blue.withAlphaComponent(alpha * 0.92).setFill()
                    NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
                }
            } else {
                // Red record dot
                let dot = NSRect(x: cx - 5.2, y: cy - 5.2, width: 10.4, height: 10.4)
                Palette.red.withAlphaComponent(alpha * 0.92).setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
        }

        // Label under ring
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium),
            .foregroundColor: Palette.white.withAlphaComponent(alpha * 0.88),
            .paragraphStyle: p
        ]
        (labelText as NSString).draw(in: NSRect(x: cx - 27, y: cy + 16, width: 54, height: 12), withAttributes: attrs)
    }

    func buttonIndex(at local: NSPoint) -> Int? {
        let rf = RecorderNotchView.fillet
        if local.y >= rf + 8 && local.y <= rf + 62 { return 0 }
        if local.y > rf + 62 && local.y <= rf + RecorderNotchView.bodyH { return 1 }
        return nil
    }

    func anchorRectOnScreen(for index: Int) -> NSRect? {
        guard let win = window else { return nil }
        let rf = RecorderNotchView.fillet
        let cy = (index == 0) ? (rf + 31) : (rf + 91)
        let r = convert(NSRect(x: 0, y: cy - 16, width: bounds.width, height: 32), to: nil)
        return win.convertToScreen(r)
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onRightClick?()
            return
        }
        mouseDownPoint = NSEvent.mouseLocation
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let cur = NSEvent.mouseLocation
        if !dragging && hypot(cur.x - start.x, cur.y - start.y) > 6 {
            dragging = true
        }
        if dragging {
            onDragDelta?(cur)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownPoint = nil
            dragging = false
        }
        if dragging {
            onDragEnd?(NSEvent.mouseLocation)
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        if let idx = buttonIndex(at: local) {
            if idx == 0 {
                onRecordClick?(event.modifierFlags)
            } else {
                onAudioClick?(event.modifierFlags)
            }
        }
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let prefs = AppPrefs()
    private var config = AppConfig()
    private var panel: NSPanel!
    private var notchView: RecorderNotchView!
    private let tooltip = TooltipPanel()
    private var statusItem: NSStatusItem?

    private var targetW: CGFloat = RecorderNotchView.restW
    private var currentW: CGFloat = RecorderNotchView.restW
    private var closeDeadline: Date?
    private var mouseTimer: Timer?
    private var animTimer: Timer?
    private var mouseTimerFast = false
    private var pinnedScreenID: CGDirectDisplayID?

    private var activeRecProc: Process?
    private var activeRecTmpDir: URL?
    private var activeRecOutPath: URL?
    private var activeRecVoice = false

    private var activeAudProc: Process?
    private var activeAudTmpDir: URL?
    private var activeAudOutBase: URL?

    private var lastCopiedPath: String?

    private let configDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/work-recorder", isDirectory: true)
    private var configFile: URL { configDir.appendingPathComponent("config.json") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ensureConfig()
        loadConfig()
        setupStatusItem()
        setupPanel()
        setupTimers()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParamsChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanupActiveProcesses()
    }

    private func cleanupActiveProcesses() {
        if let tmpDir = activeRecTmpDir {
            FileManager.default.createFile(atPath: tmpDir.appendingPathComponent(".stop").path, contents: nil)
        }
        if let tmpDir = activeAudTmpDir {
            FileManager.default.createFile(atPath: tmpDir.appendingPathComponent(".stop").path, contents: nil)
        }
        for proc in [activeRecProc, activeAudProc].compactMap({ $0 }) {
            if proc.isRunning {
                proc.terminate()
            }
        }
        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            let recAlive = activeRecProc?.isRunning ?? false
            let audAlive = activeAudProc?.isRunning ?? false
            if !recAlive && !audAlive { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        activeRecProc = nil
        activeAudProc = nil
    }

    @objc private func screenParamsChanged() {
        repositionPanel()
    }

    private func ensureConfig() {
        let fm = FileManager.default
        try? fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: configFile.path) {
            if let ex = Bundle.main.path(forResource: "config.example", ofType: "json"),
               let data = fm.contents(atPath: ex) {
                try? data.write(to: configFile)
            } else {
                let def = "{\n  \"recordings_dir\": \"~/Movies/WorkRecorder\",\n  \"max_size_mb\": 4.5,\n  \"audio_max_size_mb\": 9.5,\n  \"audio_bitrate_kbps\": 16,\n  \"default_voice\": false,\n  \"show_clicks\": true,\n  \"ui_language\": \"auto\"\n}\n"
                try? def.data(using: .utf8)?.write(to: configFile)
            }
        }
    }

    private func loadConfig() {
        if let data = try? Data(contentsOf: configFile),
           let cfg = try? JSONDecoder().decode(AppConfig.self, from: data) {
            config = cfg
        }
    }

    private var recordingsDir: URL {
        let raw = config.recordings_dir ?? "~/Movies/WorkRecorder"
        let expanded = (raw as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    private func scriptPath(_ name: String) -> String? {
        if let res = Bundle.main.resourcePath {
            let p = (res as NSString).appendingPathComponent("scripts/\(name)")
            if FileManager.default.fileExists(atPath: p) { return p }
        }
        let dev = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("scripts/\(name)")
        if FileManager.default.fileExists(atPath: dev) { return dev }
        return nil
    }

    private func bundledAudioCaptureBin() -> String? {
        if let res = Bundle.main.resourcePath {
            let p = (res as NSString).appendingPathComponent("bin/audio-capture")
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    private func bundledVideoShrinkerBin() -> String? {
        if let res = Bundle.main.resourcePath {
            let p = (res as NSString).appendingPathComponent("bin/video-shrinker")
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        let dev = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("bin/video-shrinker")
        if FileManager.default.isExecutableFile(atPath: dev) { return dev }
        return nil
    }

    private func bundledMcpServerScript() -> String {
        if let res = Bundle.main.resourcePath {
            let p = (res as NSString).appendingPathComponent("mcp/work_recorder_mcp.py")
            if FileManager.default.fileExists(atPath: p) { return p }
        }
        return "/Applications/Work Recorder.app/Contents/Resources/mcp/work_recorder_mcp.py"
    }

    private func findPython() -> String {
        for cand in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"] {
            if FileManager.default.isExecutableFile(atPath: cand) { return cand }
        }
        return "/usr/bin/python3"
    }

    private func findFfmpeg() -> String? {
        for cand in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"] {
            if FileManager.default.isExecutableFile(atPath: cand) { return cand }
        }
        return nil
    }

    private func setupStatusItem() {
        guard prefs.showMenuBarIcon else {
            if let s = statusItem {
                NSStatusBar.system.removeStatusItem(s)
                statusItem = nil
            }
            return
        }
        if statusItem != nil { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            btn.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Work Recorder")
            btn.image?.isTemplate = true
            btn.action = #selector(statusBarClicked)
            btn.target = self
        }
        statusItem = item
    }

    @objc private func statusBarClicked() {
        guard let btn = statusItem?.button else { return }
        let menu = buildMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: btn.bounds.height + 4), in: btn)
    }

    private func setupPanel() {
        notchView = RecorderNotchView(frame: NSRect(x: 0, y: 0, width: RecorderNotchView.openW, height: RecorderNotchView.totalH))
        notchView.side = prefs.side
        notchView.onRecordClick = { [weak self] mods in
            self?.handleRecordClick(modifiers: mods)
        }
        notchView.onAudioClick = { [weak self] mods in
            self?.handleAudioClick(modifiers: mods)
        }
        notchView.onRightClick = { [weak self] in
            self?.showContextMenu()
        }
        notchView.onDragDelta = { [weak self] pt in
            self?.handleDrag(to: pt)
        }
        notchView.onDragEnd = { [weak self] pt in
            self?.handleDragEnd(at: pt)
        }

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: RecorderNotchView.openW, height: RecorderNotchView.totalH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        if ProcessInfo.processInfo.environment["WORKREC_ALLOW_CAPTURE"] != "1" {
            panel.sharingType = .none
        }
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = notchView
        repositionPanel()
        panel.orderFrontRegardless()
    }

    private func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func activeScreen() -> NSScreen {
        if let pid = pinnedScreenID,
           let matched = NSScreen.screens.first(where: { displayID(for: $0) == pid }) {
            return matched
        }
        if let primary = NSScreen.screens.first {
            pinnedScreenID = displayID(for: primary)
            return primary
        }
        return NSScreen.main!
    }

    private func screenIndexForScreencapture(_ screen: NSScreen) -> Int? {
        guard let targetID = displayID(for: screen) else { return nil }
        for (idx, s) in NSScreen.screens.enumerated() {
            if displayID(for: s) == targetID {
                return idx + 1
            }
        }
        return nil
    }

    private func hasAdjacentScreen(on side: String, of screen: NSScreen) -> Bool {
        let f = screen.frame
        for other in NSScreen.screens where other !== screen {
            let of = other.frame
            let verticalOverlap = min(f.maxY, of.maxY) - max(f.minY, of.minY) > 40
            if !verticalOverlap { continue }
            if side == "right" && abs(of.minX - f.maxX) <= 4 { return true }
            if side == "left" && abs(of.maxX - f.minX) <= 4 { return true }
        }
        return false
    }

    private func repositionPanel() {
        let scr = activeScreen()
        let sf = scr.visibleFrame
        let full = scr.frame
        let h = RecorderNotchView.totalH
        let w = RecorderNotchView.openW
        let x = (prefs.side == "left") ? full.minX : (full.maxX - w)
        var y = sf.minY + sf.height * (1.0 - prefs.yFrac) - h / 2
        y = max(sf.minY + 8, min(sf.maxY - h - 8, y))
        panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        notchView.frame = NSRect(x: 0, y: 0, width: w, height: h)
        notchView.side = prefs.side
        notchView.needsDisplay = true
    }

    private func setupTimers() {
        scheduleMouseTimer(fast: false)
    }

    private func scheduleMouseTimer(fast: Bool) {
        if mouseTimer != nil && mouseTimerFast == fast { return }
        mouseTimer?.invalidate()
        mouseTimerFast = fast
        let interval: TimeInterval = fast ? (1.0 / 30.0) : 0.10
        mouseTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.tickMouse()
        }
        mouseTimer?.tolerance = fast ? 0.005 : 0.03
    }

    private func ensureAnimTimerRunning() {
        if animTimer != nil { return }
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tickAnim()
        }
    }

    private func isAnyRecording() -> Bool {
        if case .recording = notchView.recState { return true }
        if case .recording = notchView.audState { return true }
        return false
    }

    private func isAnyActive() -> Bool {
        if case .recording = notchView.recState { return true }
        if case .recording = notchView.audState { return true }
        if case .saving = notchView.recState { return true }
        if case .saving = notchView.audState { return true }
        if case .shrinking = notchView.recState { return true }
        if case .shrinking = notchView.audState { return true }
        if case .copied = notchView.recState { return true }
        if case .copied = notchView.audState { return true }
        return false
    }

    private func tickMouse() {
        let m = NSEvent.mouseLocation
        let pf = panel.frame
        let sharedEdge = hasAdjacentScreen(on: prefs.side, of: activeScreen())
        let restHotW: CGFloat = sharedEdge ? 6 : 16
        let hotW = currentW > RecorderNotchView.restW + 2 ? (currentW + 10) : restHotW
        let hot: NSRect
        if prefs.side == "left" {
            hot = NSRect(x: pf.minX - 2, y: pf.minY, width: hotW, height: pf.height)
        } else {
            hot = NSRect(x: pf.maxX - hotW, y: pf.minY, width: hotW + 2, height: pf.height)
        }

        if hot.contains(m) {
            closeDeadline = nil
            if targetW != RecorderNotchView.openW {
                targetW = RecorderNotchView.openW
                ensureAnimTimerRunning()
            }
            scheduleMouseTimer(fast: true)
            if currentW > RecorderNotchView.openW * 0.75 {
                let winPt = panel.convertPoint(fromScreen: m)
                let local = notchView.convert(winPt, from: nil)
                let idx = notchView.buttonIndex(at: local)
                if idx != notchView.hoveredButton {
                    notchView.hoveredButton = idx
                    notchView.needsDisplay = true
                    updateTooltip(for: idx)
                }
            }
        } else {
            if notchView.hoveredButton != nil {
                notchView.hoveredButton = nil
                notchView.needsDisplay = true
                tooltip.orderOut(nil)
            }
            if isAnyActive() {
                if targetW != RecorderNotchView.openW {
                    targetW = RecorderNotchView.openW
                    ensureAnimTimerRunning()
                }
                scheduleMouseTimer(fast: true)
            } else if targetW > RecorderNotchView.restW {
                if closeDeadline == nil {
                    closeDeadline = Date().addingTimeInterval(0.32)
                } else if let dl = closeDeadline, Date() >= dl {
                    targetW = RecorderNotchView.restW
                    closeDeadline = nil
                    ensureAnimTimerRunning()
                }
            } else if currentW <= RecorderNotchView.restW + 0.5 {
                scheduleMouseTimer(fast: false)
            }
        }
    }

    private func tickAnim() {
        var dirty = false
        var keepRunning = false
        if isAnyRecording() {
            notchView.pulsePhase += 0.10
            dirty = true
            keepRunning = true
        }
        let diff = targetW - currentW
        if abs(diff) >= 0.25 {
            currentW += diff * 0.24
            notchView.currentW = currentW
            dirty = true
            keepRunning = true
        } else if currentW != targetW {
            currentW = targetW
            notchView.currentW = currentW
            dirty = true
        }
        if dirty {
            notchView.needsDisplay = true
        }
        if !keepRunning {
            animTimer?.invalidate()
            animTimer = nil
        }
    }

    private func updateTooltip(for index: Int?) {
        guard let idx = index, let anchor = notchView.anchorRectOnScreen(for: idx) else {
            tooltip.orderOut(nil)
            return
        }
        let text: String
        if idx == 0 {
            switch notchView.recState {
            case .idle: text = L("押して画面録画（5MB以下・自動コピー）｜optで声あり・cmdでフォルダ", "Click to record screen (<5MB, auto Cmd+V) | opt: mic, cmd: folder")
            case .recording: text = L("押して録画停止 → 自動コピー", "Click to stop & copy MP4")
            case .saving: text = L("録画を保存しています...", "Stopping recording...")
            case .shrinking: text = L("5MB以下に軽量化中...", "Compressing under 5MB...")
            case .copied(let sz): text = L("コピー済み（\(sz)）Cmd+V で貼り付けできます", "Copied (\(sz)) — press Cmd+V to paste")
            }
        } else {
            switch notchView.audState {
            case .idle: text = L("押して会議録音（自分＋相手の声・10MB以下・自動コピー）", "Click to record meeting audio (mic + system, <10MB, auto Cmd+V)")
            case .recording: text = L("押して録音停止 → 自動コピー", "Click to stop & copy MP3/M4A")
            case .saving: text = L("録音を保存しています...", "Stopping audio...")
            case .shrinking: text = L("音量調整＆10MB以下に軽量化中...", "Normalizing & compressing under 10MB...")
            case .copied(let sz): text = L("音声コピー済み（\(sz)）Cmd+V で貼り付けできます", "Audio copied (\(sz)) — press Cmd+V to paste")
            }
        }
        tooltip.show(text: text, anchorRect: anchor, side: prefs.side, screenFrame: activeScreen().visibleFrame)
    }

    private func screenContaining(_ pt: NSPoint) -> NSScreen {
        NSScreen.screens.first(where: { $0.frame.contains(pt) }) ?? activeScreen()
    }

    private func handleDrag(to pt: NSPoint) {
        tooltip.orderOut(nil)
        let scr = screenContaining(pt)
        pinnedScreenID = displayID(for: scr)
        let sf = scr.visibleFrame
        prefs.yFrac = 1.0 - ((pt.y - sf.minY) / max(1, sf.height))
        repositionPanel()
    }

    private func handleDragEnd(at pt: NSPoint) {
        let scr = screenContaining(pt)
        pinnedScreenID = displayID(for: scr)
        let full = scr.frame
        prefs.side = (pt.x < full.midX) ? "left" : "right"
        repositionPanel()
    }

    // MARK: - Actions

    private func ensureEncoderReady(forAudio: Bool) -> Bool {
        if findFfmpeg() != nil { return true }
        if !forAudio && bundledVideoShrinkerBin() != nil { return true }
        if forAudio && FileManager.default.isExecutableFile(atPath: "/usr/bin/afconvert") { return true }
        let alert = NSAlert()
        alert.messageText = L("圧縮エンジンが見つかりません", "Compression helper not found")
        alert.informativeText = L(
            "内蔵圧縮ツールまたは ffmpeg が見つかりませんでした。brew install ffmpeg で導入できます。",
            "Neither the bundled compressor nor ffmpeg was found. Install with: brew install ffmpeg"
        )
        alert.addButton(withTitle: L("コマンドをコピー", "Copy brew command"))
        alert.addButton(withTitle: L("閉じる", "Close"))
        if alert.runModal() == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("brew install ffmpeg", forType: .string)
        }
        return false
    }

    private func handleRecordClick(modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) {
            openRecordingsFolder()
            return
        }
        if activeRecProc != nil {
            stopScreenRecording()
            return
        }
        if activeAudProc != nil {
            notify(title: L("録音中です", "Audio recording is active"), body: L("先に録音を止めてください", "Stop audio recording first"))
            return
        }
        guard ensureEncoderReady(forAudio: false) else { return }
        loadConfig()
        let defVoice = config.default_voice ?? false
        let voice = modifiers.contains(.option) ? !defVoice : defVoice
        startScreenRecording(voice: voice)
    }

    private func handleAudioClick(modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) {
            openRecordingsFolder()
            return
        }
        if activeAudProc != nil {
            stopAudioRecording()
            return
        }
        if activeRecProc != nil {
            notify(title: L("画面録画中です", "Screen recording is active"), body: L("先に画面録画を止めてください", "Stop screen recording first"))
            return
        }
        let macOS15 = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
        if !ProcessInfo.processInfo.isOperatingSystemAtLeast(macOS15) {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = L("会議録音は macOS 15 Sequoia 以降が必要です", "Meeting Audio requires macOS 15 Sequoia or later")
            alert.informativeText = L(
                "システム音＋マイクの同時録音（BlackHole不要）には macOS 15 の ScreenCaptureKit が必要です。\n画面録画（および Option+クリックでの声あり録画）は macOS 13 以降でご利用いただけます。",
                "Dual-track system + microphone capture without BlackHole requires macOS 15 ScreenCaptureKit.\nScreen recording (and Option+Click narrated recording) works on macOS 13+."
            )
            alert.addButton(withTitle: L("OK", "OK"))
            alert.runModal()
            return
        }
        guard ensureEncoderReady(forAudio: true) else { return }
        loadConfig()
        startAudioRecording()
    }

    private func timestampName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f.string(from: Date())
    }

    private func startScreenRecording(voice: Bool) {
        guard let recRun = scriptPath("rec-run.sh") else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let stamp = timestampName()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("workrec-\(stamp)", isDirectory: true)
        try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let rawMov = tmpDir.appendingPathComponent("raw.mov").path
        let outMp4 = recordingsDir.appendingPathComponent("\(stamp).mp4")

        var args = [recRun, tmpDir.path]
        if voice {
            args.append(contentsOf: ["--mic", "default"])
        }
        args.append(contentsOf: ["-v", "-x"])
        if let dispIdx = screenIndexForScreencapture(activeScreen()), NSScreen.screens.count > 1 {
            args.append(contentsOf: ["-D", "\(dispIdx)"])
        }
        if config.show_clicks ?? true {
            args.append("-k")
        }
        args.append(rawMov)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        if let shrinker = bundledVideoShrinkerBin() {
            env["WORKREC_VIDEO_SHRINKER"] = shrinker
        }
        proc.environment = env

        proc.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.finishScreenRecording(tmpDir: tmpDir, outPath: outMp4, voice: voice)
            }
        }

        do {
            try proc.run()
            activeRecProc = proc
            activeRecTmpDir = tmpDir
            activeRecOutPath = outMp4
            activeRecVoice = voice
            notchView.recState = .recording(started: Date())
            targetW = RecorderNotchView.openW
            ensureAnimTimerRunning()
            notchView.needsDisplay = true
        } catch {
            notify(title: L("録画を開始できませんでした", "Could not start recording"), body: error.localizedDescription)
        }
    }

    private func stopScreenRecording() {
        guard let tmpDir = activeRecTmpDir else { return }
        notchView.recState = .saving
        notchView.needsDisplay = true
        let stopFile = tmpDir.appendingPathComponent(".stop")
        FileManager.default.createFile(atPath: stopFile.path, contents: nil)
    }

    private func finishScreenRecording(tmpDir: URL, outPath: URL, voice: Bool) {
        activeRecProc = nil
        activeRecTmpDir = nil
        activeRecOutPath = nil
        let rawMov = tmpDir.appendingPathComponent("raw.mov")
        guard FileManager.default.fileExists(atPath: rawMov.path),
              let ingest = scriptPath("ingest.sh") else {
            notchView.recState = .idle
            notchView.needsDisplay = true
            notify(
                title: L("録画が保存されませんでした", "Recording was not saved"),
                body: L("システム設定 > プライバシーとセキュリティ > 画面収録で Work Recorder を許可してください", "Allow Work Recorder in System Settings > Privacy & Security > Screen Recording")
            )
            return
        }

        notchView.recState = .shrinking
        notchView.needsDisplay = true
        let maxMb = config.max_size_mb ?? 4.5

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            var args = [ingest, tmpDir.path, outPath.path, "--max-mb", String(format: "%.2f", maxMb)]
            if !voice { args.append("--no-voice") }
            proc.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
            if let shrinker = self?.bundledVideoShrinkerBin() {
                env["WORKREC_VIDEO_SHRINKER"] = shrinker
            }
            proc.environment = env

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            try? proc.run()
            let outStr = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            proc.waitUntilExit()

            DispatchQueue.main.async {
                guard let self = self else { return }
                let okLine = outStr.split(separator: "\n").last(where: { $0.hasPrefix("OK\t") })
                if proc.terminationStatus == 0, let line = okLine {
                    let parts = line.split(separator: "\t").map(String.init)
                    let finalPath = parts.count > 1 ? parts[1] : outPath.path
                    let bytes = parts.count > 2 ? (Int64(parts[2]) ?? 0) : 0
                    let sz = self.formatBytes(bytes)
                    self.copyFileToClipboard(path: finalPath)
                    self.lastCopiedPath = finalPath
                    self.notchView.recState = .copied(sizeText: sz)
                    self.notchView.needsDisplay = true
                    self.notify(title: L("録画をコピーしました（\(sz)）", "Recording copied (\(sz))"), body: L("そのまま Cmd+V で貼り付けできます", "Press Cmd+V to paste anywhere"))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                        if case .copied = self?.notchView.recState {
                            self?.notchView.recState = .idle
                            self?.notchView.needsDisplay = true
                        }
                    }
                } else {
                    self.notchView.recState = .idle
                    self.notchView.needsDisplay = true
                    self.notify(title: L("動画の軽量化に失敗しました", "Video compression failed"), body: outPath.lastPathComponent)
                }
            }
        }
    }

    private func startAudioRecording() {
        guard let audioRun = scriptPath("audio-run.sh") else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let stamp = timestampName()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("workrec-aud-\(stamp)", isDirectory: true)
        try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let outBase = recordingsDir.appendingPathComponent("audio_\(stamp)")

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = [audioRun, tmpDir.path]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        if let bin = bundledAudioCaptureBin() {
            env["WORKREC_AUDIO_BIN"] = bin
        }
        proc.environment = env

        proc.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.finishAudioRecording(tmpDir: tmpDir, outBase: outBase)
            }
        }

        do {
            try proc.run()
            activeAudProc = proc
            activeAudTmpDir = tmpDir
            activeAudOutBase = outBase
            notchView.audState = .recording(started: Date())
            targetW = RecorderNotchView.openW
            ensureAnimTimerRunning()
            notchView.needsDisplay = true
        } catch {
            notify(title: L("録音を開始できませんでした", "Could not start audio"), body: error.localizedDescription)
        }
    }

    private func stopAudioRecording() {
        guard let tmpDir = activeAudTmpDir else { return }
        notchView.audState = .saving
        notchView.needsDisplay = true
        let stopFile = tmpDir.appendingPathComponent(".stop")
        FileManager.default.createFile(atPath: stopFile.path, contents: nil)
    }

    private func finishAudioRecording(tmpDir: URL, outBase: URL) {
        activeAudProc = nil
        activeAudTmpDir = nil
        activeAudOutBase = nil
        guard let ingestAudio = scriptPath("ingest-audio.sh") else {
            notchView.audState = .idle
            return
        }
        notchView.audState = .shrinking
        notchView.needsDisplay = true

        let maxMb = config.audio_max_size_mb ?? 9.5
        let kbps = config.audio_bitrate_kbps ?? 16

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = [ingestAudio, tmpDir.path, outBase.path, "--max-mb", String(format: "%.2f", maxMb), "--bitrate", "\(kbps)"]
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
            if let shrinker = self?.bundledVideoShrinkerBin() {
                env["WORKREC_VIDEO_SHRINKER"] = shrinker
            }
            proc.environment = env

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            try? proc.run()
            let outStr = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            proc.waitUntilExit()

            DispatchQueue.main.async {
                guard let self = self else { return }
                let okLine = outStr.split(separator: "\n").last(where: { $0.hasPrefix("OK\t") })
                if proc.terminationStatus == 0, let line = okLine {
                    let parts = line.split(separator: "\t").map(String.init)
                    let finalPath = parts.count > 1 ? parts[1] : (outBase.path + ".mp3")
                    let bytes = parts.count > 2 ? (Int64(parts[2]) ?? 0) : 0
                    let partCount = parts.count > 4 ? (Int(parts[4]) ?? 1) : 1
                    let sz = self.formatBytes(bytes)
                    self.copyFileToClipboard(path: finalPath)
                    self.lastCopiedPath = finalPath
                    self.notchView.audState = .copied(sizeText: sz)
                    self.notchView.needsDisplay = true
                    let title = partCount > 1
                        ? L("録音をコピーしました（\(sz)・全\(partCount)分割の1本目）", "Audio copied (\(sz), part 1 of \(partCount))")
                        : L("録音をコピーしました（\(sz)）", "Audio copied (\(sz))")
                    self.notify(title: title, body: L("そのまま Cmd+V で貼り付けできます", "Press Cmd+V to paste anywhere"))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                        if case .copied = self?.notchView.audState {
                            self?.notchView.audState = .idle
                            self?.notchView.needsDisplay = true
                        }
                    }
                } else {
                    self.notchView.audState = .idle
                    self.notchView.needsDisplay = true
                    self.notify(
                        title: L("録音が保存されませんでした", "Audio was not saved"),
                        body: L("画面収録とマイクの許可を確認してください（macOS 15+）", "Check Screen Recording & Microphone permissions (macOS 15+)")
                    )
                }
            }
        }
    }

    private func copyFileToClipboard(path: String) {
        let url = URL(fileURLWithPath: path) as NSURL
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url])
    }

    private func formatBytes(_ bytes: Int64) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1fMB", Double(bytes) / (1024.0 * 1024.0))
        }
        return "\(max(1, Int(round(Double(bytes) / 1024.0))))KB"
    }

    private func notify(title: String, body: String) {
        let safeT = title.replacingOccurrences(of: "\"", with: "\\\"")
        let safeB = body.replacingOccurrences(of: "\"", with: "\\\"")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", "display notification \"\(safeB)\" with title \"\(safeT)\""]
        try? proc.run()
    }

    // MARK: - Context Menu

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let h = NSMenuItem(title: "Work Recorder", action: nil, keyEquivalent: "")
        h.isEnabled = false
        menu.addItem(h)
        menu.addItem(.separator())

        let recTitle = activeRecProc != nil ? L("画面録画を停止", "Stop Screen Recording") : L("画面録画を開始 (<5MB)", "Start Screen Recording (<5MB)")
        let recItem = NSMenuItem(title: recTitle, action: #selector(menuToggleRec), keyEquivalent: "r")
        recItem.target = self
        menu.addItem(recItem)

        let audTitle = activeAudProc != nil ? L("会議録音を停止", "Stop Meeting Audio") : L("会議録音を開始 (Mic+System)", "Start Meeting Audio (Mic+System)")
        let audItem = NSMenuItem(title: audTitle, action: #selector(menuToggleAud), keyEquivalent: "a")
        audItem.target = self
        menu.addItem(audItem)

        if let last = lastCopiedPath {
            menu.addItem(.separator())
            let cp = NSMenuItem(title: L("直近のファイルを再コピー", "Copy Last File Again"), action: #selector(menuRecopy), keyEquivalent: "c")
            cp.target = self
            cp.representedObject = last
            menu.addItem(cp)

            let skillPrompt = NSMenuItem(title: L("Claude / Cursor スキル化プロンプトをコピー", "Copy as AI Skill Prompt (SKILL.md)"), action: #selector(menuCopySkillPrompt), keyEquivalent: "s")
            skillPrompt.target = self
            skillPrompt.representedObject = last
            menu.addItem(skillPrompt)
        }

        menu.addItem(.separator())
        let mcpItem = NSMenuItem(title: L("MCP サーバー設定をコピー (Claude / Cursor)", "Copy MCP Config (Claude Code / Cursor)"), action: #selector(copyMcpConfig), keyEquivalent: "m")
        mcpItem.target = self
        menu.addItem(mcpItem)

        let permItem = NSMenuItem(title: L("権限と初期設定ガイド...", "Permissions & Quick Setup..."), action: #selector(openPermissionsGuide), keyEquivalent: "")
        permItem.target = self
        menu.addItem(permItem)

        menu.addItem(.separator())
        let folderItem = NSMenuItem(title: L("保存フォルダを開く", "Open Recordings Folder"), action: #selector(openRecordingsFolder), keyEquivalent: "o")
        folderItem.target = self
        menu.addItem(folderItem)

        let sideTitle = (prefs.side == "right") ? L("左端へ移動", "Dock to Left Edge") : L("右端へ移動", "Dock to Right Edge")
        let sideItem = NSMenuItem(title: sideTitle, action: #selector(toggleSide), keyEquivalent: "")
        sideItem.target = self
        menu.addItem(sideItem)

        let barItem = NSMenuItem(title: L("メニューバーアイコンを表示", "Show Menu Bar Icon"), action: #selector(toggleMenuBarIcon), keyEquivalent: "")
        barItem.target = self
        barItem.state = prefs.showMenuBarIcon ? .on : .off
        menu.addItem(barItem)

        let loginItem = NSMenuItem(title: L("ログイン時に自動起動", "Launch at Login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(loginItem)

        let cfgItem = NSMenuItem(title: L("設定ファイルを開く (config.json)", "Open config.json"), action: #selector(openConfig), keyEquivalent: ",")
        cfgItem.target = self
        menu.addItem(cfgItem)

        let updItem = NSMenuItem(title: L("アップデートを確認...", "Check for Updates..."), action: #selector(menuCheckUpdates), keyEquivalent: "")
        updItem.target = self
        menu.addItem(updItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: L("Work Recorder を終了", "Quit Work Recorder"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        return menu
    }

    private func showContextMenu() {
        tooltip.orderOut(nil)
        let menu = buildMenu()
        let pt = NSPoint(x: prefs.side == "left" ? notchView.bounds.width : 0, y: notchView.bounds.height - 10)
        menu.popUp(positioning: nil, at: pt, in: notchView)
    }

    @objc private func menuToggleRec() { handleRecordClick(modifiers: []) }
    @objc private func menuToggleAud() { handleAudioClick(modifiers: []) }
    @objc private func menuRecopy(_ sender: NSMenuItem) {
        if let p = sender.representedObject as? String {
            copyFileToClipboard(path: p)
            notify(title: L("再コピーしました", "Copied again"), body: URL(fileURLWithPath: p).lastPathComponent)
        }
    }
    @objc private func menuCopySkillPrompt(_ sender: NSMenuItem) {
        guard let p = sender.representedObject as? String else { return }
        let prompt = L(
            "以下の画面録画を見て、この手作業を再利用可能な SKILL.md（Claude Code / Cursor 用）にまとめてください。必要なら extract_keyframes ツールを使って画面遷移を確認してください。\n\n録画ファイル: \(p)",
            "Inspect this Work Recorder screen capture and turn the workflow into a reusable SKILL.md (for Claude Code / Cursor). Use extract_keyframes if helpful to verify exact UI steps.\n\nRecording: \(p)"
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        notify(title: L("スキル化プロンプトをコピーしました", "AI Skill prompt copied"), body: L("Claude Code や Cursor に Cmd+V で貼り付けてください", "Paste into Claude Code or Cursor with Cmd+V"))
    }
    @objc private func copyMcpConfig() {
        let script = bundledMcpServerScript()
        let py = findPython()
        let json = """
        {
          "mcpServers": {
            "work-recorder": {
              "command": "\(py)",
              "args": ["\(script)"]
            }
          }
        }
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(json, forType: .string)
        notify(title: L("MCP 設定をコピーしました", "MCP config copied"), body: L("Claude Code / Cursor の MCP 設定へ貼り付けてください", "Paste into Claude Code or Cursor MCP settings"))
    }
    @objc private func openPermissionsGuide() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Work Recorder の初期設定", "Work Recorder Quick Setup")
        let hasFfmpeg = findFfmpeg() != nil
        let encNote = hasFfmpeg
            ? L("圧縮エンジン: ffmpeg 検出済み", "Compressor: ffmpeg detected")
            : L("圧縮エンジン: macOS 内蔵ゼロ依存エンジン使用中（ffmpeg不要）", "Compressor: Built-in zero-dependency macOS engine active")
        alert.informativeText = L(
            "1. 画面収録（Screen Recording）で Work Recorder を許可してください。\n2. 会議録音・音声付き録画を使う場合はマイク（Microphone）も許可してください。\n\n\(encNote)",
            "1. Enable Work Recorder in System Settings > Privacy & Security > Screen Recording.\n2. Enable Microphone for meeting audio or narrated captures.\n\n\(encNote)"
        )
        alert.addButton(withTitle: L("画面収録の設定を開く", "Open Screen Recording Settings"))
        alert.addButton(withTitle: L("マイクの設定を開く", "Open Microphone Settings"))
        alert.addButton(withTitle: L("閉じる", "Close"))
        let res = alert.runModal()
        if res == .alertFirstButtonReturn {
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(u)
            }
        } else if res == .alertSecondButtonReturn {
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(u)
            }
        }
    }
    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                notify(title: L("自動起動をオフにしました", "Launch at Login disabled"), body: "Work Recorder")
            } else {
                try SMAppService.mainApp.register()
                notify(title: L("ログイン時の自動起動をオンにしました", "Launch at Login enabled"), body: "Work Recorder")
            }
        } catch {
            notify(title: L("自動起動の切替に失敗しました", "Could not update Launch at Login"), body: error.localizedDescription)
        }
    }
    @objc private func menuCheckUpdates() {
        checkForUpdates(silent: false)
    }
    private func checkForUpdates(silent: Bool) {
        let current = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.0"
        if silent {
            let last = UserDefaults.standard.double(forKey: "workrec.lastUpdateCheck")
            if Date().timeIntervalSince1970 - last < 86400 { return }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "workrec.lastUpdateCheck")
        }
        guard let url = URL(string: "https://api.github.com/repos/nick353/work-recorder/releases/latest") else { return }
        var req = URLRequest(url: url)
        req.setValue("WorkRecorder/\(current)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self, let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = obj["tag_name"] as? String else {
                if !silent {
                    DispatchQueue.main.async {
                        self?.notify(title: L("アップデート確認に失敗しました", "Update check failed"), body: L("ネットワーク接続を確認してください", "Check your internet connection"))
                    }
                }
                return
            }
            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let htmlUrl = (obj["html_url"] as? String) ?? "https://github.com/nick353/work-recorder/releases/latest"
            DispatchQueue.main.async {
                if latest.compare(current, options: .numeric) == .orderedDescending {
                    if silent {
                        self.notify(title: L("Work Recorder v\(latest) が公開されました", "Work Recorder v\(latest) is available"), body: L("メニューからアップデートを確認できます", "Open menu > Check for Updates to download"))
                    } else {
                        NSApp.activate(ignoringOtherApps: true)
                        let a = NSAlert()
                        a.messageText = L("新しいバージョン v\(latest) が利用可能です", "New version v\(latest) available")
                        a.informativeText = L("現在: v\(current) → 最新: v\(latest)\nbrew upgrade --cask work-recorder またはリリースページから更新できます。", "Current: v\(current) → Latest: v\(latest)\nUpdate via brew upgrade --cask work-recorder or GitHub Releases.")
                        a.addButton(withTitle: L("リリースを開く", "Open Release Page"))
                        a.addButton(withTitle: L("閉じる", "Close"))
                        if a.runModal() == .alertFirstButtonReturn, let u = URL(string: htmlUrl) {
                            NSWorkspace.shared.open(u)
                        }
                    }
                } else if !silent {
                    self.notify(title: L("最新バージョンです (v\(current))", "You're up to date (v\(current))"), body: "Work Recorder")
                }
            }
        }.resume()
    }
    @objc private func openRecordingsFolder() {
        try? FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(recordingsDir)
    }
    @objc private func toggleSide() {
        prefs.side = (prefs.side == "right") ? "left" : "right"
        repositionPanel()
    }
    @objc private func toggleMenuBarIcon() {
        prefs.showMenuBarIcon.toggle()
        setupStatusItem()
    }
    @objc private func openConfig() {
        ensureConfig()
        NSWorkspace.shared.open(configFile)
    }
    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
struct WorkRecorderEntry {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
