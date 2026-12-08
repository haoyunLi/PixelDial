import SwiftUI
import ServiceManagement

struct Panel: View {
    @ObservedObject var model: DisplayModel
    @AppStorage(AppLanguage.key) private var language = AppLanguage.chinese.rawValue
    @State private var signedIn = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("PixelDial").font(.system(size: 16, weight: .semibold))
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
                    HStack(spacing: 12) {
                        MonitorGlyph(portrait: s.portrait).frame(width: 44, height: 40)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.name).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                            Text("\(s.positionName)   ·   \(s.current.rate)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                    }.padding(12).contentShape(Rectangle())
                }.menuStyle(.button).buttonStyle(.plain).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                    .disabled(model.locked)
                BrightnessControl(model: model, screen: s)
                Divider()
                ModeControls(model: model, screen: s)
                Divider()
                calibrationControls
                if model.seamSetup != nil { Divider() }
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
        }.padding(16).frame(width: AppLanguage.current == .english ? 416 : 364).tint(DisplayStyle.accent)
    }

    private var calibrationControls: some View {
        let unavailable = model.screens.count < 2 || model.locked || model.seamOpen
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("双屏校色")).font(.headline)
            if let reference = model.screens.first(where: { $0.key == model.referenceKey }),
               let target = model.comparisonTarget {
                HStack(spacing: 12) {
                    Menu {
                        ForEach(model.screens) { screen in
                            Button { model.referenceKey = screen.key } label: {
                                if screen.key == reference.key { Label(screen.title, systemImage: "checkmark") }
                                else { Text(screen.title) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            DisplayRole(screen: reference, role: L("参照屏"))
                            Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.menuStyle(.button).buttonStyle(.plain).disabled(model.comparing || model.seamOpen)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Divider().frame(height: 24)
                    DisplayRole(screen: target, role: L("调整屏")).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.vertical, 4)
            }
            HStack(spacing: 8) {
                Button(L("多色测量")) { model.startColorSequence() }
                    .buttonStyle(.borderedProminent).disabled(unavailable)
                Button(model.comparing ? L("结束对照") : L("对照样张")) {
                    if model.comparing { model.endComparison() } else { model.compare() }
                }.disabled(unavailable && !model.comparing)
                if let target = model.comparisonTarget, ProfileInstall.hasAccepted(target) {
                    Menu(L("黄色 ICC")) {
                        Button(L("制作黄色 ICC…")) { model.startColorSequence(.profile) }.disabled(unavailable)
                        Button(L("恢复原描述文件")) { model.undoProfile(target) }
                    }.fixedSize()
                } else {
                    Button(L("制作黄色 ICC…")) { model.startColorSequence(.profile) }.disabled(unavailable)
                }
            }
        }
    }
}

struct BrightnessControl: View {
    @ObservedObject var model: DisplayModel
    let screen: ScreenInfo
    var body: some View {
        let state = model.readings[screen.key]
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(L("亮度")).font(.headline)
                Text(state?.route.name ?? L("正在读取显示器")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(state.map { "\(Int(($0.fraction * 100).rounded()))%" } ?? L("检测中")).font(.system(size: 16, weight: .medium)).monospacedDigit()
            }
            FineSlider(value: Binding(get: { model.readings[screen.key]?.fraction ?? 1 },
                                      set: { model.brightness($0, on: screen) }),
                       range: 0...1, label: L("%@亮度", screen.title)).disabled(state == nil)
        }
    }
}

struct ModeControls: View {
    @ObservedObject var model: DisplayModel
    let screen: ScreenInfo
    var body: some View {
        let virtual = model.virtual.target?.key == screen.key
        let mode = screen.current
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(L("显示缩放")).font(.headline)
                Spacer()
                Text((virtual || mode.retina) ? "HiDPI 2×" : L("标准 1×")).font(.caption.weight(.semibold)).foregroundStyle(DisplayStyle.accent)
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

