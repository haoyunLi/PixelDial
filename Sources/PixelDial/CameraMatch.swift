import AppKit
import ImageIO
import CoreImage
@preconcurrency import AVFoundation

struct PatchRGB {
    let r: Double, g: Double, b: Double

    var linearChannels: [Double] {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v/12.92 : pow((v+0.055)/1.055, 2.4) }
        return [linear(r),linear(g),linear(b)]
    }
    var luminance: Double {
        let c = linearChannels
        return 0.2126*c[0]+0.7152*c[1]+0.0722*c[2]
    }

    static func sample(_ image: CGImage, at point: CGPoint, radius requestedRadius: Int? = nil) throws -> Self {
        let px = Int(point.x * Double(image.width)), py = Int(point.y * Double(image.height))
        let radius = requestedRadius ?? min(12, max(3, min(image.width, image.height) / 140))
        let side = radius * 2 + 1
        let roi = CGRect(x: px-radius, y: py-radius, width: side, height: side)
        guard CGRect(x: 0, y: 0, width: image.width, height: image.height).contains(roi),
              let patch = image.cropping(to: roi) else { throw ScaleFailure(text: L("取样点太靠近照片边缘。")) }
        var bytes = [UInt8](repeating: 0, count: side*side*4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side*4, space: space,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(patch, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard ok else { throw ScaleFailure(text: L("无法读取色块。")) }
        func channel(_ offset: Int) throws -> Double {
            let values = stride(from: offset, to: bytes.count, by: 4).map { Int(bytes[$0]) }.sorted()
            let low = values[values.count/10], high = values[values.count*9/10]
            guard low >= 18, high <= 247 else { throw ScaleFailure(text: L("色块曝光不足或过亮。调整取景或曝光后重拍。")) }
            guard high - low <= 18 else { throw ScaleFailure(text: L("这块区域颜色不均匀。请选择灰块中央，避开边缘和反光。")) }
            return Double(values[values.count/2])/255
        }
        return try .init(r: channel(0), g: channel(1), b: channel(2))
    }
}

struct CameraSuggestion {
    let relativeLight: Double
    let color: ColorGains
    init(reference: PatchRGB, target: PatchRGB) {
        self.init(relativeLight:target.luminance/max(0.001,reference.luminance),color:.estimate([(reference,target)]))
    }
    init(relativeLight: Double, color: ColorGains) {
        self.relativeLight = relativeLight; self.color = color
    }
}

private final class FrameReceiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let context = CIContext()
    let purpose: CapturePurpose
    init(purpose: CapturePurpose) { self.purpose = purpose }
    var deliver: ((CGImage, CardPair?, SeamObservation?, ProfileSamples?, String) -> Void)?
    private var hint = L("正在识别画面…")
    private var previousSeam: SeamObservation?
    private var lastScan = Date.distantPast
    private var previous: CardPair?
    private var last = Date.distantPast

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(last) > 0.15, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        last = Date()
        let ci = CIImage(cvPixelBuffer: buffer)
        let factor = min(1, (purpose == .profile || purpose == .seam ? 1920.0 : 1280.0)/ci.extent.width)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        if let image = context.createCGImage(scaled, from: scaled.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) {
            var stable: CardPair?
            var samples: ProfileSamples?
            var stableSeam: SeamObservation?
            if Date().timeIntervalSince(lastScan) > 0.55 {
                lastScan = Date()
                if purpose == .profile { (samples,hint) = ProfileSamples.scan(image) }
                else if purpose == .seam {
                    let (seam, hint) = SeamObservation.scan(image)
                    self.hint = hint
                    if let seam, let previousSeam, seam.agrees(with: previousSeam) { stableSeam = seam }
                    previousSeam = seam
                } else {
                    let pair = CardPair.find(in: image)
                    if let pair, let previous, pair.agrees(with: previous) { stable = pair }
                    previous = pair
                }
            }
            deliver?(image, stable, stableSeam, samples, hint)
        }
    }
}

enum CapturePurpose { case gray, colors, seam, profile }

@MainActor
final class PhoneCamera: ObservableObject {
    @Published private(set) var sequence: ColorSequence?
    @Published private(set) var report: SequenceReport?
    @Published private(set) var seam: SeamObservation?
    @Published private(set) var match: VerifiedColorMatch?
    @Published private(set) var profileMatch: ProfileMatch?
    @Published private(set) var profilePage: ProfilePage?
    var makeProfile: ((URL?) throws -> ProfileMatch)?
    var makeMatch: (() -> VerifiedColorMatch?)?
    var onColor: ((CameraSuggestion) -> String)?
    var onSeam: ((SeamObservation) -> Void)?
    @Published var applicationResult: String?
    private var restoreCameraModes: (() -> Void)?
    private var preparedCamera = false
    private var firstFrameAt: Date?
    private var stepStart = Date()
    @Published var cards: CardPair?
    @Published var frame: CGImage?
    @Published var frozen = false
    @Published var status = L("用 iPhone 后置镜头同时拍到两块屏幕上的灰块。")
    @Published var running = false
    @Published var starting = false
    private var session: AVCaptureSession?
    private var receiver: FrameReceiver?
    private let queue = DispatchQueue(label: "local.pixeldial.camera")
    private var generation = 0
    private var lastFrame = Date.distantPast
    private var watchdog: Timer?

    func start(_ purpose: CapturePurpose = .colors, reviewing file: URL? = nil) {
        stop()
        if purpose == .colors {
            guard let match = makeMatch?() else { status = L("请重新打开双屏对照。"); return }
            self.match = match; sequence = ColorSequence()
        }
        if purpose == .profile {
            do {
                guard let makeProfile else {return}
                profileMatch=try makeProfile(file); profilePage=profileMatch?.page
            } catch { status=error.localizedDescription;return }
        }
        let token = generation
        starting = true
        status = L("正在连接连续互通相机…")
        Task { [self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard token == generation else { return }
            guard allowed else { stop(); status = L("请在“系统设置 → 隐私与安全性 → 相机”中允许 PixelDial，或导入同框照片。"); return }
            let discover = AVCaptureDevice.DiscoverySession(deviceTypes: [.continuityCamera], mediaType: .video, position: .unspecified)
            guard let phone = discover.devices.first else { stop(); status = L("未发现 iPhone。请锁屏靠近 Mac，或接入 USB 后重试。"); return }
            let capture = AVCaptureSession(), out = AVCaptureVideoDataOutput(), frames = FrameReceiver(purpose:purpose)
            do {
                let input = try AVCaptureDeviceInput(device: phone)
                guard capture.canAddInput(input) else { throw ScaleFailure(text: L("无法连接 iPhone。")) }
                capture.addInput(input)
                if (purpose == .seam || purpose == .profile) && capture.canSetSessionPreset(.hd1920x1080) { capture.sessionPreset = .hd1920x1080 }
                else if capture.canSetSessionPreset(.hd1280x720) { capture.sessionPreset = .hd1280x720 }
                out.alwaysDiscardsLateVideoFrames = true
                out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                guard capture.canAddOutput(out) else { throw ScaleFailure(text: L("相机无法提供视频画面。")) }
                capture.addOutput(out)
            } catch { stop(); status = error.localizedDescription; return }
            frames.deliver = { [weak self] image, pair, seam, sheet, hint in
                DispatchQueue.main.async {
                    guard let self, self.generation == token, !self.frozen else { return }
                    if self.firstFrameAt == nil { self.firstFrameAt = Date() }
                    let previewReady = Date().timeIntervalSince(self.firstFrameAt ?? Date()) >= 1.5
                    self.frame = image; self.starting = false; self.running = true; self.lastFrame = Date()
                    if purpose == .profile, let profile = self.profileMatch {
                        self.status = hint
                        guard let sheet, sheet.page == profile.page else {return}
                        if !self.preparedCamera {
                            guard Date().timeIntervalSince(self.firstFrameAt ?? Date()) >= 3 else {return}
                            self.stabilize(phone); self.preparedCamera=true; self.stepStart=Date();return
                        }
                        if Date().timeIntervalSince(self.stepStart)>2,profile.capture(sheet) {
                            self.stepStart=Date()
                            if let conclusion=profile.conclusion {
                                self.stop(); self.profileMatch=profile; self.frame=image; self.status=conclusion
                            } else {self.profilePage=profile.page}
                        }
                    } else if purpose == .seam {
                        self.status = hint
                        if previewReady, let seam {
                            self.stop(); self.frame = image; self.seam = seam; self.status = L("已测得接缝位置。")
                            self.onSeam?(seam)
                        }
                    } else if var run = self.sequence {
                        self.status = L("保持取景，两屏标记和颜色稳定后自动继续。")
                        if !self.preparedCamera {
                            guard pair?.patch == .darkGray, Date().timeIntervalSince(self.firstFrameAt ?? Date()) >= 3 else { return }
                            self.stabilize(phone)
                            self.stepStart = Date(); self.preparedCamera = true
                            return
                        }
                        if let pair, Date().timeIntervalSince(self.stepStart) >= 1.9, run.record(pair) {
                            self.stepStart = Date()
                            if let result = run.report {
                                guard let match = self.match else { return }
                                if match.consume(result) {
                                    self.sequence = ColorSequence()
                                } else {
                                    self.finishMatch(match, image:image)
                                }
                            } else { self.sequence = run }
                        }
                    } else if previewReady, let pair, pair.patch == nil {
                        self.freeze()
                        self.cards = pair
                        self.applicationResult = self.onColor?(.init(reference: pair.reference.rgb,target: pair.target.rgb))
                        self.status = L("已在同一帧识别两块灰卡。")
                    } else { self.status = L("取景中 · ") + phone.localizedName }
                }
            }
            out.setSampleBufferDelegate(frames, queue: queue)
            session = capture; receiver = frames
            queue.async { capture.startRunning() }
            lastFrame = Date(); stepStart = Date()
            watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if Date().timeIntervalSince(self.lastFrame) > 10 {
                        self.interrupt(L("没有收到 iPhone 画面，请检查连接和相机权限。"))
                    } else if purpose != .gray && Date().timeIntervalSince(self.stepStart) > 35 {
                        if purpose == .profile {self.interrupt(L("ICC 测量超时。")+self.status);return}
                        self.interrupt(L("未能读到完整标记。请将手机正对两屏，拍全标记并避开反光后重测。"))
                    }
                }
            }
        }
    }

    private func stabilize(_ device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        let exposure = device.exposureMode, balance = device.whiteBalanceMode
        let lockExposure = device.isExposureModeSupported(.locked)
        let lockBalance = device.isWhiteBalanceModeSupported(.locked)
        if lockExposure { device.exposureMode = .locked }
        if lockBalance { device.whiteBalanceMode = .locked }
        device.unlockForConfiguration()
        restoreCameraModes = {
            guard (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if lockExposure && device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
            if lockBalance && device.isWhiteBalanceModeSupported(balance) { device.whiteBalanceMode = balance }
        }
    }

    private func finishMatch(_ completed: VerifiedColorMatch, image: CGImage?) {
        stop()
        match = completed; report = completed.best ?? completed.baseline; frame = image
        status = completed.phase
        applicationResult = completed.conclusion
    }

    func interrupt(_ reason: String) {
        if let profileMatch,profilePage != nil {
            profileMatch.stop(reason);let image=frame;stop();self.profileMatch=profileMatch
            frame=image;status=profileMatch.conclusion ?? reason;return
        }
        if let match {
            match.cancel()
            finishMatch(match,image:frame)
        } else { stop() }
        status = reason
    }

    func stop() {
        profileMatch?.stop(L("已停止 ICC 测量。")); profileMatch=nil; profilePage=nil
        match?.cancel(); match = nil
        generation += 1; firstFrameAt = nil; applicationResult = nil
        cards = nil; sequence = nil; report = nil; seam = nil
        watchdog?.invalidate(); watchdog = nil
        let restoreModes = restoreCameraModes
        restoreCameraModes = nil; preparedCamera = false
        if let capture = session { queue.async { restoreModes?(); capture.stopRunning() } }
        session = nil; receiver = nil; starting = false; running = false; frame = nil; frozen = false
    }

    func freeze() {
        guard let still = frame else { return }
        stop(); frame = still; frozen = true; status = L("依次点参照屏、调整屏的灰块中央。")
    }

    func loadPhoto(forSeam: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1800]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { status = L("无法读取这张照片。"); return }
        stop()
        if forSeam {
            seam = SeamObservation.find(in: image); frame = image
            if let seam { onSeam?(seam) }
            status = seam == nil ? L("未识别四个有效标记。请导入正对两屏、标记完整的同框照片。") : L("已测得接缝位置。")
            return
        }
        frame = image; frozen = true
        let found = CardPair.find(in: image)
        cards = found?.patch == nil ? found : nil
        if let cards { applicationResult = onColor?(.init(reference: cards.reference.rgb,target: cards.target.rgb)) }; status = cards == nil ? L("依次点参照屏、调整屏的灰块中央。") : L("已从照片中识别两块灰卡。")
    }
}

