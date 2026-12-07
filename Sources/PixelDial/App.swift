import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: DisplayModel!
    private var item: NSStatusItem!
    private let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        model = DisplayModel()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = item.button {
            b.image = NSImage(systemSymbolName: "display", accessibilityDescription: L("PixelDial 显示器控制"))
            b.image?.isTemplate = true
            b.toolTip = L("PixelDial · 显示器控制")
            b.target = self
            b.action = #selector(togglePanel)
        }
        let host = NSHostingController(rootView: Panel(model: model))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        if CommandLine.arguments.contains("--compare") {
            Task {
                for _ in 0..<100 where model.comparisonTarget.map({ model.readings[$0.key] == nil }) ?? true {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                if let target = model.comparisonTarget {
                    let args = CommandLine.arguments
                    var baseline: (String, Double, Double)?
                    if let i = args.firstIndex(of: "--comparison-baseline"), i+3 < args.count,
                       let level = Double(args[i+2]), let trim = Double(args[i+3]) { baseline = (args[i+1], level, trim) }
                    model.compare(restoring: baseline)
                    if let i=args.firstIndex(of:"--review-yellow-icc"),i+1<args.count {
                        model.showCamera(target:target)
                        model.phone?.start(.profile,reviewing:URL(fileURLWithPath:args[i+1]))
                    } else if args.contains("--phone") { model.showCamera(target: target, start: true) }
                }
            }
        }
    }

    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil) }
        else if let button = item.button {
            model.reload()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { togglePanel() }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { model?.finish() }
}

@main
enum PixelDialApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--read-displays") {
            for s in ScreenInfo.connected() {
                let b = Brightness.read(id: s.id, key: s.key, software: 1)
                let value = b.map { "\($0.route.name) \(Int(($0.fraction*100).rounded()))%" } ?? L("不可读")
                print("\(s.title) | \(s.current.size) | \(s.current.retina ? "HiDPI" : "1×") | \(s.current.rate) | \(s.modes.filter(\.retina).count) HiDPI modes | \(s.profile) | \(value) | LUT \(RGBTable.read(s.id)?.red.count ?? 0)")
            }
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

