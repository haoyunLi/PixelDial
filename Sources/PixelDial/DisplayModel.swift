import AppKit
import SwiftUI

@MainActor
final class DisplayModel: ObservableObject {
    @Published var screens: [ScreenInfo] = []
    @Published var selectedKey: String = ""
    @Published private(set) var readings: [String: BrightnessReading] = [:]
    @Published private(set) var warmth: [String: Double] = [:]
    @Published var message: String?
    @Published var seconds = 0
    @Published var preparing = false
    @Published var referenceKey = ""
    @Published var comparing = false

    @Published private(set) var canUndoSeam = false
    @Published private(set) var canUndoColor = false
    private struct SavedLayout: Codable {
        let target: String, reference: String
        let x: Int32, y: Int32
        let priorMode: Int32?
        let appliedX: Int32, appliedY: Int32
    }
    private let layoutKey = "undo.native-layout"
    private var savedLayout: SavedLayout?
    private var previousColor: (ScreenInfo,ColorGains)?
    private var layoutRevision = 0
    private var seamSession: SeamSession?
    @Published private(set) var seamOpen = false
    var seamSetup: SeamSetup? { SeamSetup(screens, referenceKey: referenceKey) }
    let virtual = VirtualScale()
    private let white = WhiteBalance(), dimmer = Dimmer()
    private var generations: [String: Int] = [:]
    private var jobs: [String: DispatchWorkItem] = [:]
    private var undoMode: (() -> Bool)?
    private var timer: Timer?
    @Published private(set) var cameraOpen = false
    private var cameraWindow: NSWindow?
    @Published private(set) var phone: PhoneCamera?
    private var chartFrames: [CGRect] = []
    private var compareWindows: [NSWindow] = []
    private var comparePair: [String] = []
    private var compareStartGains = ColorGains.identity
    private var compareStart: (ScreenInfo, BrightnessReading, Double)?
    private var refreshTask: DispatchWorkItem?
    private var previouslyConnected = Set<String>()
    var selected: ScreenInfo? { screens.first { $0.key == selectedKey } }
    var locked: Bool { preparing || seconds > 0 }

    init() {
        if let json = UserDefaults.standard.string(forKey:layoutKey) {
            savedLayout = try? JSONDecoder().decode(SavedLayout.self,from:Data(json.utf8))
        }
        reload()
        for notification in [NSApplication.didChangeScreenParametersNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(topologyChanged), name: notification, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    @objc private func woke() { previouslyConnected.removeAll(); topologyChanged() }
    @objc private func topologyChanged() {
        refreshTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.reload() }
        refreshTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: task)
    }

    func reload() {
        var list = ScreenInfo.connected()
        if let s = virtual.target, let source = virtual.source {
            list.removeAll { $0.id == source.displayID }
            if CGDisplayIsOnline(s.id) == 0 || displayKey(s.id) != s.key { _ = virtual.stop() }
            else if !list.contains(where: { $0.id == s.id }) { list.append(s) }
        }
        screens = list
        if let record = savedLayout {
            canUndoSeam = list.contains(where: { $0.key == record.target }) && list.contains(where: { $0.key == record.reference })
        }
        if let session = seamSession, !session.setup.stillCurrent,
           !session.didApply || !list.contains(where: { $0.key == session.setup.target.key }) { closeSeam() }
        if !list.contains(where: { $0.key == selectedKey }) {
            selectedKey = (list.first(where: { !$0.isBuiltIn && $0.portrait }) ?? list.first(where: { !$0.isBuiltIn }) ?? list.first)?.key ?? ""
        }
        if !list.contains(where: { $0.key == referenceKey }) {
            referenceKey = (list.first(where: { !$0.isBuiltIn && !$0.portrait }) ?? list.first)?.key ?? ""
        }
        let now = Set(list.map(\.key))
        if comparing && !Set(comparePair).isSubset(of: now) { endComparison() }
        for lost in previouslyConnected.subtracting(now) {
            jobs[lost]?.cancel(); jobs[lost] = nil
            generations[lost, default: 0] += 1
            readings[lost] = nil
        }
        dimmer.reconcile()
        for s in list {
            if !previouslyConnected.contains(s.key) { _ = ProfileInstall.restore(s,onlyPending:true); _ = white.resolvePreview(on:s,keep:false) }
            let value = white.value(s)
            warmth[s.key] = value
            if !previouslyConnected.contains(s.key) && (value != 0 || white.gains(s) != .identity) && !white.set(value, screen: s) {
                message = L("无法恢复 %@ 的色温微调。", s.name)
            }
            if jobs[s.key] == nil { probe(s) }
        }
        previouslyConnected = now
    }

    func probe(_ screen: ScreenInfo) {
        let id = screen.id, key = screen.key, version = generations[key, default: 0]
        let soft = dimmer.levels[id] ?? 1
        Brightness.queue.async { [weak self] in
            let value = Brightness.read(id: id, key: key, software: soft)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generations[key, default: 0] == version,
                      self.screens.contains(where: { $0.key == key && $0.id == id }) else { return }
                self.readings[key] = value
                if let value, value.route != .software, soft < 1,
                   let ns = NSScreen.screens.first(where: { $0.displayID == id }) {
                    self.dimmer.set(1, on: ns)
                }
            }
        }
    }

    func brightness(_ value: Double, on screen: ScreenInfo) {
        guard var state = readings[screen.key], value.isFinite else { return }
        interruptScan(for:screen)
        state.fraction = min(1, max(0, value))
        let key = screen.key
        generations[key, default: 0] += 1
        let version = generations[key]!
        jobs[key]?.cancel()
        readings[key] = state
        if state.route == .software {
            let id = virtual.target?.key == key ? virtual.source?.displayID ?? screen.id : screen.id
            guard let ns = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
            dimmer.set(state.fraction, on: ns)
            return
        }
        let desired = state
        let job = DispatchWorkItem { [weak self] in
            let ok = Brightness.write(desired, id: screen.id, key: key)
            DispatchQueue.main.async {
                guard let self, self.generations[key] == version else { return }
                self.jobs[key] = nil
                if !ok { self.message = L("%@ 未接受亮度调整。", screen.name) }
                self.probe(screen)
            }
        }
        jobs[key] = job
        Brightness.queue.asyncAfter(deadline: .now() + 0.12, execute: job)
    }

    func temperature(_ value: Double, on screen: ScreenInfo) {
        interruptScan(for:screen)
        let v = min(1, max(-1, value))
        if white.set(v, screen: screen) { warmth[screen.key] = v }
        else { message = L("系统未接受这块屏的色温调整。") }
    }

    private func beginCountdown(_ undo: @escaping () -> Bool) {
        undoMode = undo
        seconds = 15
        let deadline = Date().addingTimeInterval(15)
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.seconds = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
                if self.seconds == 0 { self.revert() }
            }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    func apply(_ mode: ScreenMode, to screen: ScreenInfo) {
        guard !locked, virtual.target?.key != screen.key, mode.id != screen.current.id,
              displayKey(screen.id) == screen.key, CGDisplayIsInMirrorSet(screen.id) == 0,
              let old = CGDisplayCopyDisplayMode(screen.id) else { return }
        guard switchMode(screen.id, mode.cg) else { message = L("macOS 未接受此显示模式。"); return }
        beginCountdown {
            guard CGDisplayIsOnline(screen.id) != 0, displayKey(screen.id) == screen.key else { return true }
            return switchMode(screen.id, old)
        }
        reload()
    }

    func customScale(_ screen: ScreenInfo, width: Int, height: Int) {
        guard !locked, virtual.source == nil else { return }
        preparing = true
        Task { [self] in
            defer { preparing = false; reload() }
            do {
                try await virtual.start(on: screen, width: width, height: height)
                beginCountdown { [weak self] in self?.virtual.stop() ?? true }
            } catch { message = error.localizedDescription }
        }
    }

    func keep() {
        timer?.invalidate(); timer = nil
        seconds = 0; undoMode = nil
    }

    func revert() {
        let undo = undoMode
        keep()
        if undo?() == false { message = L("系统未能恢复先前模式，请打开系统显示设置。") }
        reload()
    }

    func stopVirtual() {
        if !virtual.stop() { message = L("请在系统显示设置中检查屏幕排列。") }
        reload()
    }

    var comparisonTarget: ScreenInfo? {
        if comparing { return screens.first { $0.key == comparePair.last } }
        if let selected, selected.key != referenceKey { return selected }
        return screens.first(where: { !$0.isBuiltIn && $0.key != referenceKey }) ?? screens.first(where: { $0.key != referenceKey })
    }

    func compare(restoring baseline: (String, Double, Double)? = nil) {
        guard !seamOpen, !comparing, let ref = screens.first(where: { $0.key == referenceKey }),
              let target = comparisonTarget, let start = readings[target.key],
              let first = NSScreen.screens.first(where: { $0.displayID == ref.id }),
              let second = NSScreen.screens.first(where: { $0.displayID == target.id }) else {
            message = L("请连接两块独立显示器，并等待亮度检测完成。"); return
        }
        compareStartGains = white.gains(target)
        compareStart = (target, start, warmth[target.key] ?? 0)
        if let (key, level, trim) = baseline, key == target.key, (0...1).contains(level), (-1...1).contains(trim) {
            compareStart = (target, .init(fraction: level, route: start.route), trim)
        }
        comparePair = [ref.key, target.key]
        comparing = true
        for (s, ns, isTarget) in [(ref, first, false), (target, second, true)] {
            let view = ComparisonView(model: self, screen: s, isTarget: isTarget)
            let w = ComparisonWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.onClose = { [weak self] in self?.endComparison() }
            w.title = isTarget ? L("PixelDial · 调整屏") : L("PixelDial · 参照屏")
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: view)
            w.setContentSize(ComparisonView.size)
            let size = w.frame.size
            let bounds = ns.visibleFrame
            w.setFrameOrigin(CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
            w.level = .floating
            w.orderFrontRegardless()
            if isTarget { w.makeKeyAndOrderFront(nil) }
            compareWindows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func openSeam() {
        guard !comparing, !locked, let setup = seamSetup else { return }
        if seamSession == nil { seamSession = SeamSession(setup: setup, model: self) }
        message = nil; seamOpen = true; seamSession?.present()
    }

    func closeSeam() {
        seamSession?.end(); seamSession = nil; seamOpen = false
    }

    func undoSeam() {
        guard let savedLayout, let screen = screens.first(where: { $0.key == savedLayout.target }),
              screens.contains(where: { $0.key == savedLayout.reference }) else { return }
        let ok = configure { c in
            if let prior = savedLayout.priorMode {
                guard let mode = screen.modes.first(where: { $0.id == prior }) else { return .failure }
                let e = CGConfigureDisplayWithDisplayMode(c,screen.id,mode.cg,nil)
                guard e == .success else { return e }
            }
            return CGConfigureDisplayOrigin(c,screen.id,savedLayout.x,savedLayout.y)
        }
        if ok {
            self.savedLayout = nil; UserDefaults.standard.removeObject(forKey:layoutKey)
            canUndoSeam = false; layoutRevision += 1; closeSeam(); reload()
            Task { try? await Task.sleep(nanoseconds:700_000_000); restoreTuningAfterLayout() }
        } else { message = L("请检查显示器连接后重试恢复。") }
    }

    func trySeam(_ setup: SeamSetup, reading: SeamObservation, mode: ScreenMode?) -> Bool {
        guard !locked, setup.stillCurrent else { message = L("桌面已变化，请重新测量。"); return false }
        let frame = setup.frame(for: reading, mode: mode)
        let remaining = screens.filter { $0.key != setup.target.key }.map { CGDisplayBounds($0.id) }
        guard !remaining.contains(where: { let intersection = $0.intersection(frame)
            return !intersection.isNull && intersection.width > 0 && intersection.height > 0
        }), min(frame.maxY,CGDisplayBounds(setup.reference.id).maxY) - max(frame.minY,CGDisplayBounds(setup.reference.id).minY) > 1 else {
            message = L("建议位置会重叠或脱离接缝，请重新取景或取消界面大小匹配。"); return false
        }
        let id = setup.target.id
        func place(_ frame: CGRect, _ mode: CGDisplayMode?) -> Bool {
            configure { c in
                if let mode {
                    let change = CGConfigureDisplayWithDisplayMode(c,id,mode,nil)
                    guard change == .success else { return change }
                }
                return CGConfigureDisplayOrigin(c,id,Int32(frame.minX),Int32(frame.minY))
            }
        }
        guard place(frame, mode?.cg) else { message = L("macOS 未接受这次屏幕排列。"); return false }
        layoutRevision += 1
        let revision = layoutRevision
        let saved = SavedLayout(target:setup.target.key,reference:setup.reference.key,x:Int32(setup.targetBounds.minX),
                                y:Int32(setup.targetBounds.minY),priorMode:mode == nil ? nil : setup.target.current.id,
                                appliedX:Int32(frame.minX),appliedY:Int32(frame.minY))
        savedLayout = saved
        if let data = try? JSONEncoder().encode(saved), let json = String(data:data,encoding:.utf8) {
            UserDefaults.standard.set(json,forKey:layoutKey)
        }
        canUndoSeam = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard let self, self.layoutRevision == revision, self.canUndoSeam else { return }
            if CGDisplayBounds(id) != frame || (mode != nil && CGDisplayCopyDisplayMode(id)?.ioDisplayModeID != mode?.id) {
                self.undoSeam(); self.message = L("macOS 未保留测得的排列，已请求恢复原设置。")
            } else { self.restoreTuningAfterLayout() }
        }
        return true
    }

    func startColorSequence(_ purpose: CapturePurpose = .colors) {
        guard !locked else { return }
        if !comparing { compare() }
        guard comparing, let target = screens.first(where: { $0.key == comparePair.last }) else { return }
        showCamera(target: target)
        if phone?.sequence == nil && phone?.profilePage == nil { phone?.start(purpose) }
    }

    private func interruptScan(for screen: ScreenInfo) {
        if comparePair.contains(screen.key), let phone, phone.sequence != nil || phone.profilePage != nil {
            phone.interrupt(L("显示设置已手动更改，自动比色已停止。"))
        }
    }

    func undoProfile(_ screen:ScreenInfo) {
        interruptScan(for:screen)
        let restored=ProfileInstall.restore(screen,onlyPending:false)
        message=restored ? L("已恢复原描述文件。") : L("无法确认原描述文件，请检查屏幕连接。")
        phone?.status=message ?? "";reload()
    }

    func undoColor() {
        guard let (old,gains) = previousColor, let screen = screens.first(where: { $0.key == old.key }) else { return }
        interruptScan(for:screen)
        guard white.set(white.value(screen),screen:screen,color:gains) else { message = L("系统未能恢复颜色曲线。"); return }
        previousColor = nil; canUndoColor = false
        phone?.applicationResult = L("已恢复本轮测量前的颜色。")
    }

    func applyColor(_ s: CameraSuggestion, target: ScreenInfo) -> String {
        guard comparing, comparePair.last == target.key, displayKey(target.id) == target.key else { return L("调整屏已断开，未应用测量。") }
        let old = white.gains(target), next = old.adding(s.color)
        guard next != old else { return L("本轮没有可可靠修正的整体偏色，已保留当前颜色。") }
        guard white.set(white.value(target),screen:target,color:next) else { return L("系统未接受 RGB 颜色曲线。") }
        previousColor = (target,old); canUndoColor = true
        return String(format:L("已自动校色 · R %.3f  G %.3f  B %.3f"),next.r,next.g,next.b)
    }

    private func restoreTuningAfterLayout() {
        for s in screens where white.value(s) != 0 || white.gains(s) != .identity {
            if !white.set(white.value(s),screen:s) { message = L("系统排列已改变，请复查 %@ 的颜色曲线。", s.title) }
        }
    }

    func showCamera(target: ScreenInfo, start: Bool = false) {
        if let cameraWindow { cameraWindow.makeKeyAndOrderFront(nil); return }
        guard comparing, comparePair.last == target.key else { return }
        let camera = PhoneCamera()
        camera.onColor = { [weak self] s in self?.applyColor(s,target:target) ?? L("测量已结束。") }
        camera.makeProfile = { [weak self] file in
            guard let self,self.comparePair.last==target.key,let ref=self.screens.first(where:{$0.key==self.comparePair.first}) else {
                throw ScaleFailure(text:L("请重新选择参照屏和调整屏。"))
            }
            return try ProfileMatch(ProfileInstall(target:target,reference:ref),existing:file)
        }
        camera.makeMatch = { [weak self] in
            guard let self, self.comparing, self.comparePair.last == target.key else { return nil }
            let original = self.white.gains(target)
            return VerifiedColorMatch(initial:original, stage: { [weak self] trial in
                guard let self, self.comparePair.last == target.key else { return false }
                return self.white.preview(trial,screen:target)
            }, resolve: { [weak self] keep in
                guard let self, self.white.resolvePreview(on:target,keep:keep) else { return false }
                if keep { self.previousColor = (target,original); self.canUndoColor = true }
                return true
            })
        }
        let w = ComparisonWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.onClose = { [weak self] in self?.closeCamera() }
        w.title = L("PixelDial · iPhone 双屏比色")
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: PhoneMatchView(model: self, camera: camera, target: target))
        w.setContentSize(PhoneMatchView.size)
        if let third = screens.first(where: { !comparePair.contains($0.key) }),
           let frame = NSScreen.screens.first(where: { $0.displayID == third.id })?.visibleFrame {
            w.setFrameOrigin(.init(x: frame.midX-w.frame.width/2, y: frame.midY-w.frame.height/2))
        } else if let frame = NSScreen.screens.first(where: { $0.displayID == target.id })?.visibleFrame {
            w.setFrameOrigin(.init(x: frame.minX+6, y: frame.minY+6))
        }
        w.level = .floating; cameraOpen = true; phone = camera; cameraWindow = w
        chartFrames = compareWindows.map(\.frame)
        for (window, key) in zip(compareWindows, comparePair) {
            if let id = screens.first(where: { $0.key == key })?.id,
               let frame = NSScreen.screens.first(where: { $0.displayID == id })?.visibleFrame {
                let width = min(frame.width*0.84, 1150), height = min(frame.height*0.70, 740)
                window.setFrame(.init(x: frame.midX-width/2, y: frame.midY-height/2, width: width, height: height), display: true)
            }
        }
        w.makeKeyAndOrderFront(nil)
        if start { camera.start() }
    }

    private func closeCamera() {
        for (w, frame) in zip(compareWindows, chartFrames) { w.setFrame(frame, display: true) }; chartFrames = []
        phone?.stop()
        cameraWindow?.orderOut(nil)
        cameraWindow = nil; phone = nil; cameraOpen = false
    }

    func endComparison(restore: Bool = false) {
        closeCamera()
        if restore, let (s, b, w) = compareStart, screens.contains(where: { $0.key == s.key }) {
            previousColor = nil; canUndoColor = false
            brightness(b.fraction, on: s)
            if white.set(w,screen:s,color:compareStartGains) { warmth[s.key] = w }
        }
        for w in compareWindows { w.orderOut(nil) }
        compareWindows = []; comparePair = []; compareStart = nil; comparing = false
    }

    func finish() {
        closeCamera()
        closeSeam()
        if undoMode != nil { revert() }
        _ = virtual.stop()
        white.releaseScreens(screens)
    }
}

private final class ComparisonWindow: NSWindow {
    var onClose: (() -> Void)?
    override func close() { onClose?(); super.close() }
}

