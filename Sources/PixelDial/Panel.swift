import SwiftUI
import ServiceManagement

private let accent = Color(red: 0.12, green: 0.48, blue: 0.53)

struct Panel: View {
    @ObservedObject var model: DisplayModel
    @AppStorage(AppLanguage.key) private var language = AppLanguage.chinese.rawValue
    @State private var signedIn = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Image(systemName: "display.2").foregroundStyle(accent)
                Text("PixelDial").font(.system(size: 16, weight: .semibold, design: .rounded))
                Spacer()
                Menu {
                    if model.canUndoSeam { Button(L("撤销上次接缝对齐")) { model.undoSeam() } }
                    if model.canUndoColor { Button(L("撤销上次自动校色")) { model.undoColor() } }
                    Picker("语言 / Language",selection:$language) {
                        Text("简体中文").tag(AppLanguage.chinese.rawValue)
                        Text("English").tag(AppLanguage.english.rawValue)
                        Text(L("跟随系统")).tag(AppLanguage.system.rawValue)
                    }
                    Button(L("重新检测显示器")) { model.reload() }
                    Toggle(L("登录时启动"), isOn: Binding(get: { signedIn }, set: { enable in
                        do {
                            if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            signedIn = SMAppService.mainApp.status == .enabled
                            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                        } catch { model.message = L("登录项设置失败。请从“应用程序”打开 PixelDial 后再试。") }
                    }))
                    Button(L("系统显示设置…")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!) }
                    Divider()
                    Button(L("退出 PixelDial")) { NSApp.terminate(nil) }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().help(L("更多操作"))
            }
            if language != AppLanguage.launchPreference.rawValue {
                Button(L("重新打开以应用语言") + " / " + (AppLanguage.current == .chinese ? "Relaunch" : "重新打开")) {
                    do { try AppLanguage.relaunch() } catch { model.message = error.localizedDescription }
                }
            }
            if let s = model.selected {
                Menu {
                    ForEach(model.screens) { item in
                        Button { model.selectedKey = item.key } label: {
                            if item.key == model.selectedKey { Label(item.title, systemImage: "checkmark") }
                            else { Text(item.title) }
                        }
                    }
                } label: {
                    HStack(spacing: 14) {
                        MonitorGlyph(portrait: s.portrait)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.name).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                            Text("\(s.positionName)   ·   \(s.current.rate)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                    }.padding(13).contentShape(Rectangle())
                }.menuStyle(.button).buttonStyle(.plain).background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
                    .disabled(model.locked)
                BrightnessControl(model: model, screen: s)
                Divider()
                ModeControls(model: model, screen: s)
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Label(L("双屏校色"), systemImage: "rectangle.on.rectangle").font(.headline)
                        Spacer()
                        Button(L("多色测量")) { model.startColorSequence() }
                            .disabled(model.screens.count < 2 || model.locked || model.seamOpen)
                        Button(model.comparing ? L("结束对照") : L("对照样张")) {
                            if model.comparing { model.endComparison() } else { model.compare() }
                        }.disabled((model.screens.count < 2 || model.locked || model.seamOpen) && !model.comparing)
                    }
                    HStack {
                        Button(L("制作黄色 ICC…")) { model.startColorSequence(.profile) }
                            .disabled(model.screens.count<2 || model.locked || model.seamOpen)
                        if let target=model.comparisonTarget,ProfileInstall.hasAccepted(target) {
                            Button(L("恢复原描述文件")) { model.undoProfile(target) }
                        }
                    }
                    if model.screens.count >= 2 {
                        HStack {
                            Text(L("参照")).foregroundStyle(.secondary)
                            Picker(L("参照屏"), selection: $model.referenceKey) {
                                ForEach(model.screens) { Text($0.title).tag($0.key) }
                            }.labelsHidden().pickerStyle(.menu).disabled(model.comparing)
                        }.font(.caption)
                    }
                }
                SeamControls(model: model)
            } else {
                Text(L("尚未检测到显示器。")).foregroundStyle(.secondary)
                Button(L("重新检测")) { model.reload() }
            }
            if model.seconds > 0 {
                HStack { Text(L("%@ 秒后恢复", model.seconds)).monospacedDigit(); Spacer()
                    Button(L("恢复")) { model.revert() }
                    Button(L("保留")) { model.keep() }.buttonStyle(.borderedProminent)
                }.font(.callout)
            }
            if let msg = model.message {
                HStack(alignment: .top) { Text(msg).font(.caption); Spacer(); Button { model.message = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain) }
            }
        }.padding(18).frame(width: AppLanguage.current == .english ? 436 : 354).tint(accent)
    }
}

struct MonitorGlyph: View {
    let portrait: Bool
    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearGradient(colors: [.init(red: 0.15, green: 0.32, blue: 0.40), .init(red: 0.30, green: 0.66, blue: 0.65), .init(red: 0.78, green: 0.88, blue: 0.73)], startPoint: .bottomLeading, endPoint: .topTrailing))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.primary.opacity(0.4), lineWidth: 1.8) }
                .frame(width: portrait ? 20 : 39, height: portrait ? 32 : 25)
            Rectangle().fill(.secondary).frame(width: 3, height: 3)
            Capsule().fill(.secondary).frame(width: 15, height: 2)
        }.frame(width: 43, height: 40).accessibilityHidden(true)
    }
}

struct BrightnessControl: View {
    @ObservedObject var model: DisplayModel
    let screen: ScreenInfo
    var body: some View {
        let state = model.readings[screen.key]
        VStack(alignment: .leading, spacing: 6) {
            HStack { Label(L("亮度"), systemImage: "sun.max").font(.headline); Spacer()
                Text(state.map { "\(Int(($0.fraction * 100).rounded()))%" } ?? L("检测中")).monospacedDigit()
            }
            Slider(value: Binding(get: { model.readings[screen.key]?.fraction ?? 1 }, set: { model.brightness($0, on: screen) }), in: 0...1, step: 0.01)
                .accessibilityLabel(L("%@亮度", screen.title)).disabled(state == nil)
            Text(state?.route.name ?? L("正在读取显示器")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ModeControls: View {
    @ObservedObject var model: DisplayModel
    let screen: ScreenInfo
    var body: some View {
        let virtual = model.virtual.target?.key == screen.key
        let mode = screen.current
        VStack(alignment: .leading, spacing: 9) {
            HStack { Label(L("显示缩放"), systemImage: "arrow.up.left.and.arrow.down.right").font(.headline)
                Spacer()
                Text((virtual || mode.retina) ? "HiDPI 2×" : L("标准 1×")).font(.caption.weight(.semibold)).foregroundStyle(accent)
            }
            if virtual {
                Text(L("自定义 %@ × %@", Int(model.virtual.logicalSize.width), Int(model.virtual.logicalSize.height)))
                Button(L("结束自定义 HiDPI")) { model.stopVirtual() }.disabled(model.locked)
            } else {
                Menu {
                    ForEach([true, false], id: \.self) { retina in
                        let options = screen.modes.filter { $0.retina == retina }
                        if !options.isEmpty {
                            Menu(retina ? "HiDPI · 2×" : L("标准 · 1×")) {
                                ForEach(options) { option in
                                    Button { model.apply(option, to: screen) } label: {
                                        if option.id == mode.id { Label(option.label, systemImage: "checkmark") }
                                        else { Text(option.label) }
                                    }
                                }
                            }
                        }
                    }
                    if !screen.isBuiltIn {
                        Divider()
                        Menu(L("自定义 HiDPI 镜像")) {
                            ForEach(customSizes, id: \.self) { n in
                                let size = dimensions(n)
                                Button("\(size.0) × \(size.1) · 2×") { model.customScale(screen, width: size.0, height: size.1) }
                            }
                        }
                    }
                } label: { Text("\(mode.size)  ·  \(mode.rate)").monospacedDigit() }
                .disabled(model.locked || CGDisplayIsInMirrorSet(screen.id) != 0)
                Text(model.preparing ? L("正在准备 HiDPI 镜像…") : L("渲染尺寸  %@ × %@", mode.cg.pixelWidth, mode.cg.pixelHeight))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var customSizes: [Int] { [1280, 1536, 1728, 1920, 2048, 2304, 2560, 3008, 3200] }
    private func dimensions(_ long: Int) -> (Int, Int) {
        let w = screen.current.width, h = screen.current.height
        let short = max(1, Int((Double(long * min(w, h)) / Double(max(w, h))).rounded()))
        return w >= h ? (long, short) : (short, long)
    }
}

