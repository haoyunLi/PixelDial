import SwiftUI

struct PhoneMatchView: View {
    @ObservedObject var model: DisplayModel
    @ObservedObject var camera: PhoneCamera
    let target: ScreenInfo
    @State private var samples: [(CGPoint, PatchRGB)] = []
    @State private var note: String?
    @State private var applied = false

    private var suggestion: CameraSuggestion? {
        if let report = camera.report { return report.suggestion }
        return samples.count == 2 ? CameraSuggestion(reference: samples[0].1, target: samples[1].1) : nil
    }

    static let size = CGSize(width: 544, height: 510)
    @State private var showStill = false

    private var showsResult: Bool {
        !camera.running && !camera.starting && !camera.frozen &&
            (camera.profileMatch != nil || camera.match != nil)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(showsResult ? (camera.profileMatch == nil ? L("九色测量结果") : L("黄色 ICC 验收")) : L("iPhone 双屏比色"))
                            .font(.title2.weight(.semibold))
                        Text(L("调整屏") + " · " + target.title).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    MonitorGlyph(portrait: target.portrait).frame(width: 32, height: 32)
                }
                if showsResult {
                    Divider()
                    if let profile = camera.profileMatch { profileResults(profile) }
                    if let match = camera.match { colorResults(match) }
                    Divider()
                    if camera.frame != nil {
                        DisclosureGroup(L("查看测量定格"), isExpanded: $showStill) { preview.padding(.top, 4) }
                    }
                    captureActions
                } else {
                    Text(camera.profileMatch == nil ? L("正对两屏，让两张样卡和标记同框。复测时保持取景稳定，并避开反光。") :
                         L("让四个方码入镜，手机可小幅移动或调整远近。应用会跟踪两块色表，并在像素充足、颜色稳定后取样。"))
                        .font(.callout).foregroundStyle(.secondary)
                    preview
                    captureProgress
                    Text(note ?? (camera.frozen && samples.count == 1 ? L("现在点调整屏的灰块中央。") : camera.status))
                        .font(.callout)
                    Divider()
                    captureActions
                    grayResults
                }
                if let error = model.message, error != camera.status {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
        }.id(showsResult)
        .frame(width: Self.size.width, height: Self.size.height).tint(DisplayStyle.accent)
        .onChange(of: showsResult) { _, _ in showStill = false }
        .onChange(of: camera.sequence != nil) { _, started in if started { reset() } }
        .onChange(of: camera.cards != nil) { _, hasPair in if hasPair { useCards() } }
    }

    private var preview: some View {
        ZStack {
            Color(white: 0.08)
            if let image = camera.frame {
                GeometryReader { bounds in
                    let factor = min(bounds.size.width / CGFloat(image.width), bounds.size.height / CGFloat(image.height))
                    let w = CGFloat(image.width)*factor, h = CGFloat(image.height)*factor
                    ZStack(alignment: .topLeading) {
                        Image(image, scale: 1, label: Text(camera.running ? L("iPhone 实时取景") : L("iPhone 测量定格"))).resizable().frame(width: w, height: h)
                        ForEach(Array(samples.enumerated()), id: \.offset) { index, entry in
                            Text(index == 0 ? L("参") : L("调")).font(.caption.bold()).foregroundStyle(.black)
                                .padding(4).background(.white, in: Circle()).position(x: entry.0.x*w, y: entry.0.y*h)
                        }
                    }.frame(width: w, height: h).contentShape(Rectangle()).onTapGesture { location in
                        guard camera.frozen, samples.count < 2 else { return }
                        let p = CGPoint(x: location.x/w, y: location.y/h)
                        if let first = samples.first, hypot((p.x-first.0.x)*w,(p.y-first.0.y)*h) < 12 {
                            note = L("请点另一台屏上的同一灰块。"); return
                        }
                        do { samples.append((p, try PatchRGB.sample(image, at: p))); note = nil }
                        catch { note = error.localizedDescription }
                    }.position(x: bounds.size.width/2, y: bounds.size.height/2)
                }
            } else {
                Image(systemName: "iphone.gen3.landscape").font(.system(size: 44, weight: .light)).foregroundStyle(.white.opacity(0.8))
            }
        }.frame(height: 216).clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var captureProgress: some View {
        if let page = camera.profilePage {
            HStack {
                Text(page.title).font(.headline)
                Spacer()
                Text("ICC · \(page.step)/5").font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: Double(page.step - 1), total: 5)
                .accessibilityLabel(page.title)
        } else if let run = camera.sequence, let patch = run.expected {
            HStack {
                SwatchName(name: camera.match?.phase ?? L("九色测量"), color: patch.color).font(.headline)
                Spacer()
                Text(L("第 %@ / 9 张 · %@", patch.rawValue + 1, patch.name)).font(.callout).monospacedDigit()
            }
            ProgressView(value: Double(run.readings.count), total: 9).accessibilityLabel(patch.name)
        }
    }

    @ViewBuilder private var captureActions: some View {
        HStack {
            Button(camera.running || camera.starting ? L("停止相机") : (camera.report == nil ? L("九色自动校正") : L("重新校正九色"))) {
                reset()
                if camera.running || camera.starting { camera.interrupt(L("测量已停止。")) } else { camera.start(.colors) }
            }
            if !camera.running && !camera.starting {
                Button(L("单灰取样")) { reset(); camera.start(.gray) }
            }
            if camera.running && camera.profilePage == nil && camera.sequence == nil { Button(L("定格取样")) { reset(); camera.freeze() }.buttonStyle(.borderedProminent) }
            if camera.profilePage == nil && camera.sequence == nil { Button(L("导入同框照片…")) { reset(); camera.loadPhoto(); useCards() } }
            if camera.frozen { Button(L("重新选点")) { reset(); camera.applicationResult = nil } }
        }
    }

    @ViewBuilder private func profileResults(_ profile: ProfileMatch) -> some View {
        if profile.applied, camera.status == profile.conclusion, let result = profile.result {
            Text(L("已保留黄色 ICC")).font(.headline)
            Text(result.decision).font(.callout)
        } else {
            Text(camera.status).font(.headline).fixedSize(horizontal: false, vertical: true)
        }
        if let result = profile.result {
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    Text(L("独立验收色")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("原 ICC"))
                    Text(L("候选 ICC"))
                    Text(L("变化"))
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(result.rows) { row in
                    let swatch = ProfileSwatch.validation[row.id]
                    let rgb = swatch.rgb
                    GridRow {
                        SwatchName(name: swatch.name, color: Color(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z))
                            .gridColumnAlignment(.leading)
                        Text(value(row.before))
                        Text(value(row.after))
                        Text((row.after - row.before).formatted(.number.sign(strategy: .always()).precision(.fractionLength(2))))
                    }
                }
            }.font(.callout.monospacedDigit())
            Text(L("色差单位为百分点，负变化表示更接近参照屏。读数为两种排列的平均值。"))
                .font(.caption).foregroundStyle(.secondary)
        }
        HStack(spacing: 8) {
            if let file = profile.file {
                Button(L("在 Finder 中显示 ICC")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                if !profile.applied { Button(L("重新验收此 ICC")) { camera.start(.profile, reviewing: file) } }
            }
            if ProfileInstall.hasAccepted(target) { Button(L("恢复原描述文件")) { model.undoProfile(target) } }
        }
    }

    @ViewBuilder private func colorResults(_ match: VerifiedColorMatch) -> some View {
        if camera.status != match.phase || camera.applicationResult == nil {
            Text(camera.status).font(.headline)
        }
        if let result = camera.applicationResult { Text(result).font(.headline) }
        if let report = camera.report, let before = match.baseline {
            HStack {
                Text(L("九色平均差")).font(.headline)
                Spacer()
                Text(match.lastTrial == nil ? value(before.meanError) : value(before.meanError) + " → " + value(report.meanError))
                    .font(.title3.weight(.medium)).monospacedDigit()
            }
            if match.threshold > 0 {
                Text(L("本次改善门槛 ") + value(match.threshold) + L(" 个百分点 · 已试调 ") + String(match.attempts) + L(" 轮"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let decision = match.lastDecision { Text(decision).font(.callout) }
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text(L("样张")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("初始"))
                    if match.lastTrial != nil { Text(L("末轮实测")); Text(L("校色时保留")) }
                    Text(L("相对亮度"))
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(report.readings) { reading in
                    GridRow {
                        SwatchName(name: reading.patch.name, color: reading.patch.color).gridColumnAlignment(.leading)
                        Text(value(before.readings[reading.patch.rawValue].colorDifference))
                        if let last = match.lastTrial {
                            Text(value(last.readings[reading.patch.rawValue].colorDifference))
                            Text(value(reading.colorDifference))
                        }
                        Text(String(Int((reading.relativeLight * 100).rounded())))
                    }
                }
            }.font(.callout.monospacedDigit())
            Text(L("色差为亮度归一化后两屏相机 RGB 通道占比的最大差，单位为百分点，越小越接近。亮度以参照屏为 100。"))
                .font(.caption).foregroundStyle(.secondary)
        }
        if match.kept > 0 && model.canUndoColor { Button(L("撤销校色")) { model.undoColor() } }
    }

    @ViewBuilder private var grayResults: some View {
        if camera.match == nil, let s = suggestion {
            if camera.report?.colorDisagreement == true {
                Text(L("灰阶与多数彩色样张的偏色方向不同，整体 RGB 修正不适合这次测量。")).font(.caption)
            }
            Text(L("相机相对亮度   参照 100  /  调整屏 %@", Int((s.relativeLight*100).rounded()))).font(.headline)
            HStack {
                if let result = camera.applicationResult {
                    Text(result)
                    Spacer()
                    if model.canUndoColor { Button(L("撤销本次校色")) { model.undoColor() } }
                } else if applied { Text(L("已试调。重新取景可检查校正效果。")).foregroundStyle(.secondary) }
                else {
                    Button(L("只校正颜色")) {
                        camera.applicationResult = model.applyColor(s,target:target)
                        applied = true
                    }
                }
            }.font(.callout)
        }
    }

    private func value(_ number: Double) -> String { number.formatted(.number.precision(.fractionLength(2))) }
    private func useCards() {
        guard let cards = camera.cards else { return }
        samples = [(cards.reference.point, cards.reference.rgb), (cards.target.point, cards.target.rgb)]
        note = nil; applied = false
    }
    private func reset() { samples = []; note = nil; applied = false }
}

