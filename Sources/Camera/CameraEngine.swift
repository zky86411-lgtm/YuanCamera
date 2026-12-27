import Foundation
import AVFoundation
import CoreImage
import Photos
import UIKit
import UniformTypeIdentifiers

public enum CameraAuthorizationState: Equatable {
    case unknown
    case authorized
    case denied
}

/// Snapshot passed across queues for thread-safe frame/still rendering.
private struct RenderSnapshot {
    let captureMode: CaptureMode
    let focalLength: FocalLength
    let recipe: FilmRecipe
    let lut: ParsedCubeLUT?
}

/// Tracks pending RAW + processed delegates belonging to one shutter press.
private struct PendingCapture {
    var rawData: Data?
    var processedData: Data?
    var metadata: [String: Any] = [:]
    let snapshot: RenderSnapshot
}

/// AVFoundation engine tuned for iPhone 16e's 48MP single wide-angle sensor.
/// Supports pure Bayer RAW capture (bypassing Smart HDR 5 oversharpening) and 48MP Fusion Safe fallback.
@MainActor
public final class CameraEngine: NSObject, ObservableObject {
    @Published public private(set) var authorizationState: CameraAuthorizationState = .unknown
    @Published public var captureMode: CaptureMode = .pureRAW {
        didSet {
            if oldValue != captureMode {
                syncRenderSnapshot()
                reconfigureOutputForCurrentMode()
            }
        }
    }
    @Published public var focalLength: FocalLength = .mm26 {
        didSet {
            if oldValue != focalLength {
                syncRenderSnapshot()
            }
        }
    }
    @Published public var recipe: FilmRecipe = BuiltInPreset.all[0].defaultRecipe {
        didSet {
            let clamped = recipe.clamped()
            if clamped != recipe {
                recipe = clamped
                return
            }
            if oldValue.exposureBias != recipe.exposureBias {
                applyExposureBias(Float(recipe.exposureBias))
            }
            syncRenderSnapshot()
        }
    }

    @Published public private(set) var isCapturing: Bool = false
    @Published public private(set) var isRAWAvailable: Bool = false
    @Published public private(set) var isManualFocus: Bool = false
    @Published public var manualFocusPosition: Float = 0.55 {
        didSet {
            if isManualFocus {
                applyManualFocus(manualFocusPosition)
            }
        }
    }
    @Published public private(set) var focusPointNormalized: CGPoint?
    @Published public private(set) var statusBanner: String?
    @Published public private(set) var lastThumbnail: UIImage?
    @Published public private(set) var lastFullPreview: UIImage?
    @Published public private(set) var shutterFlashToken: Int = 0
    @Published public private(set) var liveISO: Float = 0
    @Published public private(set) var liveShutterLabel: String = "—"

    nonisolated(unsafe) public let pipeline = FilmPipeline()
    public let lutStore: LUTStore

    /// High-frequency callback fired on `processingQueue` so the MTKView renders live frames
    /// without triggering SwiftUI view body re-evaluations at 30/60 fps.
    nonisolated(unsafe) public var onPreviewImage: ((CIImage) -> Void)?

    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "com.local.yuancamera.session")
    private let processingQueue = DispatchQueue(label: "com.local.yuancamera.processing", qos: .userInitiated)

    // Accessed strictly on `sessionQueue`.
    nonisolated(unsafe) private var videoDevice: AVCaptureDevice?
    private var bayerRawPixelFormat: OSType?
    private var maxSupportedDimensions: CMVideoDimensions?
    private var isSessionConfigured = false

    // Synchronized snapshot for `processingQueue`.
    nonisolated(unsafe) private let snapshotLock = NSLock()
    nonisolated(unsafe) private var _renderSnapshot: RenderSnapshot

    // Track in-flight captures strictly on `processingQueue` / main.
    nonisolated(unsafe) private let captureLock = NSLock()
    nonisolated(unsafe) private var pendingCaptures: [Int64: PendingCapture] = [:]

    private var bannerDismissTask: Task<Void, Never>?
    private var focusHideTask: Task<Void, Never>?
    nonisolated(unsafe) private var telemetryCounter = 0

    public init(lutStore: LUTStore) {
        self.lutStore = lutStore
        let initialRecipe = BuiltInPreset.all[0].defaultRecipe
        self._renderSnapshot = RenderSnapshot(
            captureMode: .pureRAW,
            focalLength: .mm26,
            recipe: initialRecipe,
            lut: lutStore.parsedLUT(for: initialRecipe.presetID)
        )
        super.init()
    }

    public func refreshLUTCacheAndSync() {
        syncRenderSnapshot()
    }

    public func selectPreset(_ descriptor: LUTDescriptor) {
        if let builtIn = BuiltInPreset.find(id: descriptor.id) {
            var next = builtIn.defaultRecipe
            next.saveDNG = recipe.saveDNG
            recipe = next
        } else {
            recipe.presetID = descriptor.id
        }
        syncRenderSnapshot()
        showBanner("已切换：\(descriptor.displayName)")
    }

    public func checkPermissionsAndStart() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorizationState = .authorized
            configureAndStartSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    self.authorizationState = granted ? .authorized : .denied
                    if granted {
                        self.configureAndStartSession()
                    }
                }
            }
        case .denied, .restricted:
            authorizationState = .denied
        @unknown default:
            authorizationState = .denied
        }
    }

    public func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    public func startSessionIfReady() {
        guard authorizationState == .authorized else { return }
        sessionQueue.async { [weak self] in
            guard let self, self.isSessionConfigured, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    private func configureAndStartSession() {
        let initialEV = Float(recipe.exposureBias)
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isSessionConfigured {
                self.configureSession(initialEV: initialEV)
            }
            if self.isSessionConfigured && !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    private func configureSession(initialEV: Float) {
        session.beginConfiguration()
        session.sessionPreset = .photo

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            session.commitConfiguration()
            Task { @MainActor in
                self.showBanner("未检测到后置主摄")
            }
            return
        }
        videoDevice = device

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
            }
        } catch {
            session.commitConfiguration()
            Task { @MainActor in
                self.showBanner("相机初始化失败：\(error.localizedDescription)")
            }
            return
        }

        // Video preview output routed to GPU/Metal pipeline
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: processingQueue)
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
            if let connection = videoOutput.connection(with: .video),
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }

        // Photo output with Bayer RAW + max dimension discovery (48MP on iPhone 16e)
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            if let connection = photoOutput.connection(with: .video),
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            photoOutput.maxPhotoQualityPrioritization = .quality

            let bayerFormat = photoOutput.availableRawPhotoPixelFormatTypes.first { format in
                AVCapturePhotoOutput.isBayerRAWPixelFormat(format)
            }
            self.bayerRawPixelFormat = bayerFormat

            let maxDim = device.activeFormat.supportedMaxPhotoDimensions.max { lhs, rhs in
                Int64(lhs.width) * Int64(lhs.height) < Int64(rhs.width) * Int64(rhs.height)
            }
            self.maxSupportedDimensions = maxDim
            if let maxDim {
                photoOutput.maxPhotoDimensions = maxDim
            }

            let rawSupported = (bayerFormat != nil)
            Task { @MainActor in
                self.isRAWAvailable = rawSupported
                if !rawSupported && self.captureMode == .pureRAW {
                    self.captureMode = .fusionSafe
                    self.showBanner("当前镜头不支持 Bayer RAW，已自动切换为 48MP 融合模式")
                }
            }
        }

        // Initial camera exposure defaults
        do {
            try device.lockForConfiguration()
            let clampedEV = max(device.minExposureTargetBias, min(device.maxExposureTargetBias, initialEV))
            device.setExposureTargetBias(clampedEV, completionHandler: nil)
            if device.isSmoothAutoFocusSupported {
                device.isSmoothAutoFocusEnabled = true
            }
            device.unlockForConfiguration()
        } catch {
            // Non-fatal; camera can still capture.
        }

        session.commitConfiguration()
        isSessionConfigured = true
    }

    private func reconfigureOutputForCurrentMode() {
        let mode = captureMode
        sessionQueue.async { [weak self] in
            guard let self, self.isSessionConfigured else { return }
            if mode == .pureRAW, self.bayerRawPixelFormat == nil {
                Task { @MainActor in
                    self.captureMode = .fusionSafe
                    self.showBanner("当前设备不支持 Bayer RAW，已回退到 48MP 模式")
                }
            }
        }
    }

    private func applyExposureBias(_ bias: Float) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDevice else { return }
            do {
                try device.lockForConfiguration()
                let clamped = max(device.minExposureTargetBias, min(device.maxExposureTargetBias, bias))
                device.setExposureTargetBias(clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                // Ignore transient lock failure.
            }
        }
    }

    public func focusAndExpose(at normalizedPoint: CGPoint) {
        let clampedX = min(max(normalizedPoint.x, 0.0), 1.0)
        let clampedY = min(max(normalizedPoint.y, 0.0), 1.0)
        focusPointNormalized = CGPoint(x: clampedX, y: clampedY)
        isManualFocus = false

        focusHideTask?.cancel()
        focusHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.focusPointNormalized = nil
        }

        // Map portrait normalized view coordinates to rear landscape sensor coordinates.
        let devicePoint = CGPoint(x: clampedY, y: 1.0 - clampedX)

        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore transient lock error.
            }
        }
    }

    public func toggleManualFocus(_ enabled: Bool) {
        isManualFocus = enabled
        if enabled {
            applyManualFocus(manualFocusPosition)
            showBanner("已开启手动估焦")
        } else {
            resetAutoFocus()
            showBanner("已恢复自动对焦")
        }
    }

    private func applyManualFocus(_ lensPosition: Float) {
        let clamped = min(max(lensPosition, 0.0), 1.0)
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDevice else { return }
            guard device.isLockingFocusWithCustomLensPositionSupported else { return }
            do {
                try device.lockForConfiguration()
                device.setFocusModeLocked(lensPosition: clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                // Ignore transient lock error.
            }
        }
    }

    public func resetAutoFocus() {
        isManualFocus = false
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore transient lock error.
            }
        }
    }

    public func capturePhoto() {
        guard authorizationState == .authorized, !isCapturing else { return }
        isCapturing = true
        shutterFlashToken += 1

        let snapshot = currentSnapshot()

        sessionQueue.async { [weak self] in
            guard let self, self.isSessionConfigured else {
                Task { @MainActor in
                    self?.isCapturing = false
                }
                return
            }

            let settings: AVCapturePhotoSettings
            if snapshot.captureMode == .pureRAW, let rawFormat = self.bayerRawPixelFormat {
                let processedFormat: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.jpeg]
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawFormat, processedFormat: processedFormat)
                settings.photoQualityPrioritization = .balanced
                // Avoid conflicts between Bayer RAW and 48MP maxPhotoDimensions.
                if let supported = self.photoOutput.availableRawPhotoPixelFormatTypes.first(where: { $0 == rawFormat }) {
                    _ = supported
                }
            } else {
                let format: [String: Any]
                if self.photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                    format = [AVVideoCodecKey: AVVideoCodecType.hevc]
                } else {
                    format = [AVVideoCodecKey: AVVideoCodecType.jpeg]
                }
                settings = AVCapturePhotoSettings(format: format)
                settings.photoQualityPrioritization = .quality
                if let maxDim = self.maxSupportedDimensions {
                    settings.maxPhotoDimensions = maxDim
                }
            }

            if let connection = self.photoOutput.connection(with: .video),
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }

            let uniqueID = settings.uniqueID
            self.captureLock.lock()
            self.pendingCaptures[uniqueID] = PendingCapture(snapshot: snapshot)
            self.captureLock.unlock()

            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    public func showBanner(_ message: String) {
        statusBanner = message
        bannerDismissTask?.cancel()
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }

    private func syncRenderSnapshot() {
        let currentLUT = lutStore.parsedLUT(for: recipe.presetID)
        let snapshot = RenderSnapshot(
            captureMode: captureMode,
            focalLength: focalLength,
            recipe: recipe,
            lut: currentLUT
        )
        snapshotLock.lock()
        _renderSnapshot = snapshot
        snapshotLock.unlock()
    }

    private func currentSnapshot() -> RenderSnapshot {
        snapshotLock.lock()
        let copy = _renderSnapshot
        snapshotLock.unlock()
        return copy
    }

    private func finalizeCapture(_ capture: PendingCapture) {
        processingQueue.async { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor in
                    self.isCapturing = false
                }
            }

            var baseImage: CIImage?
            var usedRAW = false

            if capture.snapshot.captureMode == .pureRAW, let rawData = capture.rawData {
                baseImage = self.pipeline.decodeBayerRAW(dngData: rawData, recipe: capture.snapshot.recipe)
                usedRAW = (baseImage != nil)
            }

            if baseImage == nil, let processedData = capture.processedData {
                baseImage = CIImage(data: processedData, options: [.applyOrientationProperty: true])
            }

            guard let sourceImage = baseImage else {
                Task { @MainActor in
                    self.showBanner("成片解码失败，请重试")
                }
                return
            }

            var rendered = self.pipeline.applyLook(
                to: sourceImage,
                recipe: capture.snapshot.recipe,
                lut: capture.snapshot.lut,
                focalLength: capture.snapshot.focalLength,
                applyCrop: true,
                isPreview: false
            )

            // Apply optional Metal AgX-shoulder + micro grain kernel pass on still photos.
            rendered = self.pipeline.renderWithMetalKernelIfAvailable(
                image: rendered,
                recipe: capture.snapshot.recipe
            )

            guard let exported = self.pipeline.exportHEIFOrJPEGData(
                from: rendered,
                properties: capture.metadata.isEmpty ? nil : capture.metadata
            ) else {
                Task { @MainActor in
                    self.showBanner("成片编码失败")
                }
                return
            }

            // Generate crisp UI thumbnail / quick preview sheet image
            let previewImage = UIImage(data: exported.data)
            let dngToSave = (usedRAW && capture.snapshot.recipe.saveDNG) ? capture.rawData : nil

            self.saveToPhotoLibrary(
                renderedData: exported.data,
                uniformType: exported.uniformType,
                dngData: dngToSave
            ) { [weak self] success, errorMessage in
                Task { @MainActor in
                    guard let self else { return }
                    if let previewImage {
                        self.lastFullPreview = previewImage
                        self.lastThumbnail = previewImage
                    }
                    if success {
                        if dngToSave != nil {
                            self.showBanner("已保存成片 + DNG 原片")
                        }
                    } else if let errorMessage {
                        self.showBanner(errorMessage)
                    }
                }
            }
        }
    }

    nonisolated private func saveToPhotoLibrary(
        renderedData: Data,
        uniformType: UTType,
        dngData: Data?,
        completion: @escaping (Bool, String?) -> Void
    ) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                completion(false, "未授予相册写入权限，请在系统设置中开启")
                return
            }

            PHPhotoLibrary.shared().performChanges({
                let assetRequest = PHAssetCreationRequest.forAsset()
                let mainOptions = PHAssetResourceCreationOptions()
                mainOptions.uniformTypeIdentifier = uniformType.identifier
                assetRequest.addResource(with: .photo, data: renderedData, options: mainOptions)

                if let dngData {
                    let dngRequest = PHAssetCreationRequest.forAsset()
                    let dngOptions = PHAssetResourceCreationOptions()
                    dngOptions.uniformTypeIdentifier = UTType.rawImage.identifier
                    dngRequest.addResource(with: .photo, data: dngData, options: dngOptions)
                }
            }, completionHandler: { ok, error in
                if ok {
                    completion(true, nil)
                } else {
                    completion(false, "保存相册失败：\(error?.localizedDescription ?? "未知错误")")
                }
            })
        }
    }
}

// MARK: - Live Video Preview Delegate
extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let snapshot = currentSnapshotSync()
        let rawCI = CIImage(cvPixelBuffer: pixelBuffer)

        let filtered = pipeline.applyLook(
            to: rawCI,
            recipe: snapshot.recipe,
            lut: snapshot.lut,
            focalLength: snapshot.focalLength,
            applyCrop: true,
            isPreview: true
        )

        onPreviewImage?(filtered)

        // Update live ISO / shutter readout ~2 times per second to keep UI calm.
        telemetryCounter += 1
        if telemetryCounter % 15 == 0, let device = videoDevice {
            let iso = device.iso
            let seconds = CMTimeGetSeconds(device.exposureDuration)
            let shutterText: String
            if seconds > 0 && seconds < 1.0 {
                shutterText = "1/\(max(1, Int((1.0 / seconds).rounded())))"
            } else if seconds >= 1.0 {
                shutterText = String(format: "%.1fs", seconds)
            } else {
                shutterText = "—"
            }
            Task { @MainActor [weak self] in
                self?.liveISO = iso
                self?.liveShutterLabel = shutterText
            }
        }
    }

    nonisolated private func currentSnapshotSync() -> RenderSnapshot {
        snapshotLock.lock()
        let copy = _renderSnapshot
        snapshotLock.unlock()
        return copy
    }
}

// MARK: - Photo Capture Delegate
extension CameraEngine: AVCapturePhotoCaptureDelegate {
    nonisolated public func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let uniqueID = photo.resolvedSettings.uniqueID
        if let error {
            Task { @MainActor [weak self] in
                self?.showBanner("拍摄失败：\(error.localizedDescription)")
            }
            return
        }

        guard let data = photo.fileDataRepresentation() else { return }

        captureLock.lock()
        if var existing = pendingCaptures[uniqueID] {
            if photo.isRawPhoto {
                existing.rawData = data
            } else {
                existing.processedData = data
                if existing.metadata.isEmpty {
                    existing.metadata = photo.metadata
                }
            }
            pendingCaptures[uniqueID] = existing
        }
        captureLock.unlock()
    }

    nonisolated public func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        let uniqueID = resolvedSettings.uniqueID
        captureLock.lock()
        let capture = pendingCaptures.removeValue(forKey: uniqueID)
        captureLock.unlock()

        if let error {
            Task { @MainActor [weak self] in
                self?.isCapturing = false
                self?.showBanner("采集结束异常：\(error.localizedDescription)")
            }
            return
        }

        guard let capture else {
            Task { @MainActor [weak self] in
                self?.isCapturing = false
            }
            return
        }

        Task { @MainActor [weak self] in
            self?.finalizeCapture(capture)
        }
    }
}
