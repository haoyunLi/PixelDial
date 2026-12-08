import SwiftUI

struct SampleChart: View {
    func gray(_ value: Double) -> Color { Color(.sRGB, red: value, green: value, blue: value) }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) { gray(1); gray(0.92); gray(0.8) }.frame(height: 94)
            HStack(spacing: 0) { ForEach(0..<9, id: \.self) { i in gray(Double(8-i)/8) } }.frame(height: 43)
            HStack(spacing: 0) {
                ForEach(Array([0xd48176, 0xd7b174, 0x93b88e, 0x7db9c1, 0x7695c5, 0xa590bd].enumerated()), id: \.offset) { _, rgb in
                    Color(.sRGB, red: Double(rgb >> 16)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255)
                }
            }.frame(height: 22)
        }.clipShape(RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.gray.opacity(0.28)) }
        .accessibilityLabel(L("相同的 sRGB 白色色块、九级灰阶和六种色块"))
    }
}

struct ComparisonView: View {
    @ObservedObject var model: DisplayModel
    let screen: ScreenInfo
    let isTarget: Bool
    static let size = CGSize(width: 500, height: 432)

    var body: some View {
        Group {
            if model.phone != nil {
                content
            } else {
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor)).tint(DisplayStyle.accent)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                MonitorGlyph(portrait: screen.portrait).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(screen.name).font(.title2.weight(.semibold)).lineLimit(1)
                    Text(L("色彩描述文件  %@", screen.profile)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).help(screen.profile)
                }
                Spacer()
                Text(isTarget ? L("调整屏") : L("参照屏")).font(.callout.weight(.semibold))
                    .foregroundStyle(DisplayStyle.accent)
            }
            if let camera = model.phone {
                CameraCard(camera: camera, target: isTarget).frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(L("让 iPhone 同时看到两张完整样卡")).font(.callout).foregroundStyle(.secondary)
            } else {
                SampleChart()
                if isTarget {
                    BrightnessControl(model: model, screen: screen)
                    Divider()
                    warmthControl
                    Divider()
                    HStack(spacing: 8) {
                        Button(L("iPhone 比色…")) { model.showCamera(target: screen) }
                        Button(L("恢复对照前设置")) { model.endComparison(restore: true) }
                        Spacer()
                        Button(L("完成")) { model.endComparison() }.keyboardShortcut(.defaultAction)
                    }
                } else {
                    if let b = model.readings[screen.key] {
                        Text(L("参照亮度  %@%%  ·  %@", Int((b.fraction * 100).rounded()), b.route.name))
                            .font(.headline).monospacedDigit()
                    }
                    Text(L("先比较两边顶部白色块的明暗，再比较浅灰块的冷暖。请在另一块屏上调整。"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(16)
    }

    private var warmthControl: some View {
        let value = Int(((model.warmth[screen.key] ?? 0) * 100).rounded())
        return VStack(spacing: 4) {
            HStack {
                Text(L("冷暖微调")).font(.headline)
                Spacer()
                Text(value == 0 ? L("原始白点") : value > 0 ? L("偏暖 +%@", value) : L("偏冷 %@", value))
                    .font(.callout).monospacedDigit()
            }
            HStack {
                Text(L("冷"))
                FineSlider(value: Binding(get: { model.warmth[screen.key] ?? 0 },
                                          set: { model.temperature($0, on: screen) }),
                           range: -1...1, label: L("调整屏冷暖"))
                Text(L("暖"))
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}
