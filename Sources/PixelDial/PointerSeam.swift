import AppKit
import SwiftUI

struct SeamControls: View {
    @ObservedObject var model: DisplayModel
    var body: some View {
        if model.seamSetup != nil {
            HStack {
                Text(L("鼠标跨屏对齐")).font(.headline)
                Spacer()
                Button(L("iPhone 测接缝…")) { model.openSeam() }
                    .disabled(model.comparing || model.locked)
            }
        }
    }
}

@MainActor
final class SeamSession: NSObject, NSWindowDelegate {
    let setup: SeamSetup
    let phone = PhoneCamera()
    private var markers: [NSWindow] = []
    var matchSize = true
    private(set) var didApply = false
    private var window: NSWindow?
    private weak var model: DisplayModel?

    init(setup: SeamSetup, model: DisplayModel) {
        self.setup = setup; self.model = model
        super.init()
        phone.onSeam = { [weak self,weak model] reading in
            guard let self, let model else { return }
            let mode = self.matchSize ? setup.closerMode(for: reading) : nil
            self.didApply = model.trySeam(setup, reading:reading, mode:mode)
            if self.didApply { self.hideMarkers() }
        }
    }
    func present() {
        if let window { window.makeKeyAndOrderFront(nil); return }
        guard let model else { return }
        // All anchors are measured in Core Graphics desktop points (origin top left).
        let desktopHeight = CGDisplayBounds(CGMainDisplayID()).height
        let side = setup.markerSize
        for (index, code) in SeamObservation.codes.enumerated() {
            let isLeft = index < 2
            let x = isLeft ? setup.leftBounds.maxX-side : setup.rightBounds.minX
            let centerY = index.isMultiple(of: 2) ? setup.firstRow : setup.lastRow
            let rect = CGRect(x:x, y:desktopHeight-centerY-side/2, width:side, height:side)
            let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .floating; w.hasShadow = false; w.ignoresMouseEvents = true; w.backgroundColor = .white
            if let qr = GrayCard.qrImage(code) {
                let view = Image(decorative: qr, scale:1).interpolation(.none).resizable().frame(width:side*0.8, height:side*0.8)
                    .frame(width:side, height:side).background(Color.white)
                w.contentView = NSHostingView(rootView: view)
            }
            w.setFrame(rect, display:true); w.orderFrontRegardless(); markers.append(w)
        }
        let w = NSWindow(contentRect: .zero, styleMask: [.titled,.closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.delegate = self; w.level = .floating; w.title = L("PixelDial · iPhone 接缝对齐")
        let host = NSHostingController(rootView: SeamView(session: self, model: model, phone: phone))
        host.sizingOptions = [.preferredContentSize]
        w.contentViewController = host
        w.setContentSize(host.view.fittingSize)
        if let third = NSScreen.screens.first(where: { ![setup.left.id,setup.right.id].contains($0.displayID) }) {
            w.setFrameOrigin(.init(x:third.visibleFrame.midX-w.frame.width/2, y:third.visibleFrame.midY-w.frame.height/2))
        } else if let right = NSScreen.screens.first(where:{ $0.displayID == setup.right.id }) {
            w.setFrameOrigin(.init(x:right.visibleFrame.maxX-w.frame.width-8, y:right.visibleFrame.midY-w.frame.height/2))
        }
        window = w; w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hideMarkers() { markers.forEach { $0.orderOut(nil) } }
    func end() {
        phone.stop(); hideMarkers(); markers.removeAll()
        window?.delegate = nil; window?.orderOut(nil); window?.contentView = nil; window = nil
    }
    func windowWillClose(_ notification: Notification) { model?.closeSeam() }
}

struct SeamView: View {
    let session: SeamSession
    @ObservedObject var model: DisplayModel
    @ObservedObject var phone: PhoneCamera
    @State private var matchSize = true

    var body: some View {
        let setup = session.setup
        VStack(alignment: .leading, spacing: 12) {
            Text(L("对齐鼠标过屏的位置")).font(.title2.bold())
            HStack {
                DisplayRole(screen: setup.reference, role: L("参照屏"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                DisplayRole(screen: setup.target, role: L("调整屏"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if phone.seam == nil {
                Text(L("横拿 iPhone 正对两屏接缝，让上、下两对方码同时入镜。")).font(.callout).foregroundStyle(.secondary)
            }
            ZStack {
                Color(white: 0.08)
                if let frame = phone.frame {
                    Image(frame, scale: 1, label: Text(phone.running ? L("iPhone 实时取景") : L("接缝测量定格")))
                        .resizable().scaledToFit()
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone.gen3.landscape").font(.title)
                        Text(phone.starting ? L("正在等待 iPhone 画面…") : L("点击「用 iPhone 拍摄」开始取景"))
                            .font(.callout)
                    }.foregroundStyle(.white)
                }
            }.frame(height: phone.seam == nil ? 168 : 116).clipShape(RoundedRectangle(cornerRadius: 8))
            if let reading = phone.seam {
                let candidate = setup.closerMode(for: reading)
                let mode = matchSize ? candidate : nil
                let frame = setup.frame(for: reading, mode: mode)
                let dy = Int(frame.minY-setup.targetBounds.minY)
                let slope = reading.mapping(targetIsLeft: setup.targetIsLeft).slope
                Text(L("测得两屏的物理点距相差约 %@%%。", Int((abs(slope-1)*100).rounded())))
                if let mode { Text(L("界面大小  %@ · %@", mode.label, mode.retina ? "HiDPI" : "1×")).font(.caption) }
                Text(L("%@  %@ %@ pt。按此方案，两标记之间的预计最大剩余错位约 %@ pt。", setup.target.title, dy < 0 ? L("上移") : L("下移"), abs(dy), Int(ceil(abs(slope-frame.height/setup.targetBounds.height)*(setup.lastRow-setup.firstRow)/2))))
                    .font(.callout)
                HStack {
                    if session.didApply {
                        Text(L("系统排列已自动应用")).font(.callout)
                        Button(L("撤销本次排列")) { model.undoSeam() }
                    } else { Button(L("重新测量")) { phone.start(.seam) } }
                    Spacer(); Button(L("完成")) { model.closeSeam() }
                }
            } else {
                Text(phone.starting || phone.running ? phone.status :
                    (phone.status.hasPrefix(L("用 iPhone 后置")) ? L("识别稳定后将自动应用，可以撤销。") : phone.status))
                    .font(.callout)
                Divider()
                Toggle(L("自动匹配界面大小（优先维持 HiDPI 与刷新率）"),isOn:$matchSize)
                    .onChange(of:matchSize) { _, value in session.matchSize = value }
                HStack {
                    Button(phone.starting || phone.running ? L("停止测量") : L("用 iPhone 拍摄")) {
                        if phone.starting || phone.running { phone.stop(); phone.status = L("测量已停止。") }
                        else { phone.start(.seam) }
                    }.buttonStyle(.borderedProminent)
                    Button(L("导入接缝照片…")) { phone.loadPhoto(forSeam: true) }.disabled(phone.starting || phone.running)
                }
            }
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }.padding(16).frame(width: 464, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true).tint(DisplayStyle.accent)
    }
}

