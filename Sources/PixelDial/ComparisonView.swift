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
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(screen.title).font(.title2.weight(.semibold))
                Spacer()
                Text(isTarget ? L("调整屏") : L("参照屏")).font(.callout.weight(.semibold))
            }
            Text(L("色彩描述文件  %@", screen.profile)).font(.caption).foregroundStyle(.secondary)
            if let camera = model.phone {
                CameraCard(camera: camera, target: isTarget).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { SampleChart() }
            if model.cameraOpen {
                Text(L("让 iPhone 同时看到两张完整样卡")).font(.callout).foregroundStyle(.secondary)
            } else if isTarget {
                BrightnessControl(model: model, screen: screen)
                HStack {
                    Text(L("冷暖微调")).font(.headline); Spacer()
                    let v = Int(((model.warmth[screen.key] ?? 0) * 100).rounded())
                    Text(v == 0 ? L("原始白点") : v > 0 ? L("偏暖 +%@", v) : L("偏冷 %@", v)).font(.caption).monospacedDigit()
                }
                HStack {
                    Text(L("冷"))
                    Slider(value: Binding(get: { model.warmth[screen.key] ?? 0 }, set: { model.temperature($0, on: screen) }), in: -1...1, step: 0.01)
                        .accessibilityLabel(L("调整屏冷暖"))
                    Text(L("暖"))
                }.font(.caption)
                Spacer(minLength: 0)
                HStack { Button(L("iPhone 比色…")) { model.showCamera(target: screen) }
                    Button(L("恢复对照前设置")) { model.endComparison(restore: true) }; Spacer(); Button(L("完成")) { model.endComparison() }.keyboardShortcut(.defaultAction) }
            } else {
                if let b = model.readings[screen.key] {
                    Text(L("参照亮度  %@%%  ·  %@", Int((b.fraction*100).rounded()), b.route.name)).font(.headline)
                }
                Text(L("先比较两边顶部白色块的明暗，再比较浅灰块的冷暖。请在另一块屏上调整。")).foregroundStyle(.secondary)
                Spacer()
            }
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

