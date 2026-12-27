import SwiftUI
import AVFoundation
import AVKit
import UniformTypeIdentifiers
import UIKit

private enum DrawerTab: String, CaseIterable, Identifiable {
    case tone = "光影色温"
    case film = "胶片质感"
    case focus = "对焦"

    var id: String { rawValue }
}

public struct CameraView: View {
    @ObservedObject var cameraEngine: CameraEngine
    @ObservedObject var lutStore: LUTStore

    @Environment(\.scenePhase) private var scenePhase
    @State private var showDrawer = false
    @State private var activeTab: DrawerTab = .tone
    @State private var showGrid = true
    @State private var showImporter = false
    @State private var showLastPhotoSheet = false
    @State private var importErrorMessage: String?
    @State private var shutterPressed = false
    @State private var shutterBlinkOpacity = 0.0

    private let warmAccent = Color(hex: 0xE2B17A)

    public init(cameraEngine: CameraEngine, lutStore: LUTStore) {
        self.cameraEngine = cameraEngine
        self.lutStore = lutStore
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Subtle ambient warmth behind the glass UI
            RadialGradient(
                colors: [warmAccent.opacity(0.08), Color.clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()

            switch cameraEngine.authorizationState {
            case .denied:
                permissionDeniedView
            case .unknown, .authorized:
                cameraWorkspace
            }

            // Hardware volume button shutter support (iOS 17.2+)
            HardwareShutterBridge {
                triggerShutter()
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        }
        .onAppear {
            cameraEngine.checkPermissionsAndStart()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                cameraEngine.startSessionIfReady()
            case .background, .inactive:
                cameraEngine.stopSession()
            @unknown default:
                break
            }
        }
        .onChange(of: cameraEngine.shutterFlashToken) { _, _ in
            shutterBlinkOpacity = 0.72
            withAnimation(.easeOut(duration: 0.22)) {
                shutterBlinkOpacity = 0.0
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data, .data],
            allowsMultipleSelection: false
        ) { result in
            handleLUTImport(result)
        }
        .alert("导入 LUT 失败", isPresented: Binding(
            get: { importErrorMessage != nil },
            set: { if !$0 { importErrorMessage = nil } }
        )) {
            Button("好的", role: .cancel) { importErrorMessage = nil }
        } message: {
            Text(importErrorMessage ?? "")
        }
        .sheet(isPresented: $showLastPhotoSheet) {
            lastPhotoPreviewSheet
        }
    }

    // MARK: - Main Workspace

    private var cameraWorkspace: some View {
        VStack(spacing: 12) {
            topFloatingBar
                .padding(.horizontal, 16)
                .padding(.top, 6)

            viewfinderSection
                .padding(.horizontal, 10)

            focalLengthCapsule

            if showDrawer {
                liquidFilmDrawer
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            bottomShutterDeck
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: showDrawer)
    }

    // MARK: - Top Liquid Glass Bar

    private var topFloatingBar: some View {
        HStack(spacing: 10) {
            // RAW / 48MP mode pill
            HStack(spacing: 2) {
                ForEach(CaptureMode.allCases) { mode in
                    let isSelected = cameraEngine.captureMode == mode
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        cameraEngine.captureMode = mode
                    } label: {
                        Text(mode.badgeTitle)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium, design: .rounded))
                            .tracking(0.6)
                            .foregroundStyle(isSelected ? .black : .white.opacity(0.84))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(mode == .pureRAW ? warmAccent : Color.white.opacity(0.92))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .yuanGlass(in: Capsule(), interactive: true)

            Spacer()

            // DNG toggle (only meaningful in Bayer RAW mode)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                cameraEngine.recipe.saveDNG.toggle()
                cameraEngine.showBanner(cameraEngine.recipe.saveDNG ? "已开启同时保存 DNG 原片" : "已关闭 DNG 原片保存")
            } label: {
                Text("DNG")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(cameraEngine.recipe.saveDNG ? warmAccent : .white.opacity(0.76))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
            }
            .yuanGlass(
                in: Capsule(),
                interactive: true,
                tint: cameraEngine.recipe.saveDNG ? warmAccent : nil
            )
            .opacity(cameraEngine.captureMode == .pureRAW ? 1.0 : 0.45)
            .disabled(cameraEngine.captureMode != .pureRAW)

            // Grid toggle
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showGrid.toggle()
            } label: {
                Image(systemName: showGrid ? "grid" : "grid.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(showGrid ? .white : .white.opacity(0.55))
                    .frame(width: 34, height: 34)
            }
            .yuanGlass(in: Circle(), interactive: true)

            // Import .cube LUT button
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showImporter = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 34, height: 34)
            }
            .yuanGlass(in: Circle(), interactive: true)
            .accessibilityLabel("导入 LUT")
        }
    }

    // MARK: - Viewfinder (4:3 Editorial Frame)

    private var viewfinderSection: some View {
        GeometryReader { geo in
            let frameWidth = geo.size.width
            let frameHeight = min(geo.size.height, frameWidth * 4.0 / 3.0)

            ZStack {
                MetalPreviewView(cameraEngine: cameraEngine)
                    .frame(width: frameWidth, height: frameHeight)
                    .background(Color.black)

                if showGrid {
                    ruleOfThirdsGrid
                        .allowsHitTesting(false)
                }

                // Focus square animation
                if let focusPoint = cameraEngine.focusPointNormalized {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(warmAccent.opacity(0.9), lineWidth: 1.2)
                        .frame(width: 66, height: 66)
                        .position(
                            x: focusPoint.x * frameWidth,
                            y: focusPoint.y * frameHeight
                        )
                        .transition(.scale(scale: 1.18).combined(with: .opacity))
                        .allowsHitTesting(false)
                }

                // Shutter flash overlay
                Color.black
                    .opacity(shutterBlinkOpacity)
                    .allowsHitTesting(false)

                // Top-inside subtle telemetry pill (preset + exposure + ISO/shutter)
                VStack {
                    HStack {
                        HStack(spacing: 8) {
                            Text(activePresetTitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.92))
                            Text("•")
                                .foregroundStyle(.white.opacity(0.35))
                            Text(String(format: "%+.1f EV", cameraEngine.recipe.exposureBias))
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(warmAccent.opacity(0.95))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .yuanGlass(in: Capsule())

                        Spacer()

                        if cameraEngine.liveISO > 0 {
                            Text("ISO \(Int(cameraEngine.liveISO.rounded()))  \(cameraEngine.liveShutterLabel)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.8))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .yuanGlass(in: Capsule())
                        }
                    }
                    .padding(12)

                    Spacer()

                    // Floating glass toast banner
                    if let banner = cameraEngine.statusBanner {
                        Text(banner)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .yuanGlass(in: Capsule())
                            .padding(.bottom, 12)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .allowsHitTesting(false)
            }
            .frame(width: frameWidth, height: frameHeight)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.24), .white.opacity(0.05), .white.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.7
                    )
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        let nx = value.location.x / max(frameWidth, 1)
                        let ny = value.location.y / max(frameHeight, 1)
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            cameraEngine.focusAndExpose(at: CGPoint(x: nx, y: ny))
                        }
                    }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private var ruleOfThirdsGrid: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                path.move(to: CGPoint(x: w / 3, y: 0))
                path.addLine(to: CGPoint(x: w / 3, y: h))
                path.move(to: CGPoint(x: w * 2 / 3, y: 0))
                path.addLine(to: CGPoint(x: w * 2 / 3, y: h))
                path.move(to: CGPoint(x: 0, y: h / 3))
                path.addLine(to: CGPoint(x: w, y: h / 3))
                path.move(to: CGPoint(x: 0, y: h * 2 / 3))
                path.addLine(to: CGPoint(x: w, y: h * 2 / 3))
            }
            .stroke(Color.white.opacity(0.20), lineWidth: 0.5)
        }
    }

    // MARK: - Focal Length Glass Capsule

    private var focalLengthCapsule: some View {
        HStack(spacing: 4) {
            ForEach(FocalLength.allCases) { fl in
                let selected = cameraEngine.focalLength == fl
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.8)) {
                        cameraEngine.focalLength = fl
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(fl.label)
                            .font(.system(size: 13, weight: selected ? .bold : .medium, design: .rounded))
                        if selected {
                            Text("mm")
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                                .opacity(0.75)
                        }
                    }
                    .foregroundStyle(selected ? .black : .white.opacity(0.84))
                    .padding(.horizontal, selected ? 14 : 11)
                    .padding(.vertical, 7)
                    .background {
                        if selected {
                            Capsule().fill(Color.white.opacity(0.95))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .yuanGlass(in: Capsule(), interactive: true)
    }

    // MARK: - Expandable Liquid Glass Film Drawer

    private var liquidFilmDrawer: some View {
        VStack(spacing: 12) {
            // Preset cards horizontal strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(lutStore.availableLUTs) { descriptor in
                        let isSelected = cameraEngine.recipe.presetID == descriptor.id
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            cameraEngine.selectPreset(descriptor)
                        } label: {
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(Color(hex: descriptor.accentHex))
                                    .frame(width: 9, height: 9)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(descriptor.displayName)
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(descriptor.subtitle)
                                        .font(.system(size: 9))
                                        .foregroundStyle(.white.opacity(0.55))
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .yuanGlass(
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous),
                                interactive: true,
                                tint: isSelected ? Color(hex: descriptor.accentHex) : nil
                            )
                            .overlay {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(warmAccent.opacity(0.85), lineWidth: 1.0)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !descriptor.isBuiltIn {
                                Button(role: .destructive) {
                                    lutStore.deleteCustomLUT(descriptor)
                                    if cameraEngine.recipe.presetID == descriptor.id,
                                       let fallback = lutStore.availableLUTs.first {
                                        cameraEngine.selectPreset(fallback)
                                    }
                                } label: {
                                    Label("删除 LUT", systemImage: "trash")
                                }
                            }
                        }
                    }

                    // Import button chip
                    Button {
                        showImporter = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 12))
                            Text("导入 .cube")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .yuanGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 2)
            }

            // Tab selector
            HStack(spacing: 4) {
                ForEach(DrawerTab.allCases) { tab in
                    let isSelected = activeTab == tab
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        activeTab = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background {
                                if isSelected {
                                    Capsule().fill(Color.white.opacity(0.92))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.08)))

            // Tab content
            Group {
                switch activeTab {
                case .tone:
                    toneAndWBPad
                case .film:
                    filmTextureSliders
                case .focus:
                    focusControlPanel
                }
            }
        }
        .padding(14)
        .yuanGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var toneAndWBPad: some View {
        VStack(spacing: 12) {
            recipeSlider(
                title: "曝光补偿",
                valueText: String(format: "%+.1f EV", cameraEngine.recipe.exposureBias),
                value: $cameraEngine.recipe.exposureBias,
                range: -2.0...2.0,
                step: 0.1
            )

            // Ricoh-style 2D White Balance Shift Pad
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("白平衡偏移")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.86))
                    Text(String(format: "A/B %+.1f   G/M %+.1f", cameraEngine.recipe.wbAmberBlue, cameraEngine.recipe.wbGreenMagenta))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(warmAccent)
                    Text("双击归零")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer()
                WhiteBalanceShiftPad(
                    amberBlue: $cameraEngine.recipe.wbAmberBlue,
                    greenMagenta: $cameraEngine.recipe.wbGreenMagenta
                )
                .frame(width: 116, height: 116)
            }
        }
    }

    private var filmTextureSliders: some View {
        VStack(spacing: 8) {
            recipeSlider(
                title: "滤镜强度",
                valueText: "\(Int((cameraEngine.recipe.lutIntensity * 100).rounded()))%",
                value: $cameraEngine.recipe.lutIntensity,
                range: 0.0...1.0
            )
            recipeSlider(
                title: "暗部沉降",
                valueText: "\(Int((cameraEngine.recipe.shadowDepth * 100).rounded()))%",
                value: $cameraEngine.recipe.shadowDepth,
                range: 0.0...1.0
            )
            recipeSlider(
                title: "高光柔化",
                valueText: "\(Int((cameraEngine.recipe.highlightRolloff * 100).rounded()))%",
                value: $cameraEngine.recipe.highlightRolloff,
                range: 0.0...1.0
            )
            recipeSlider(
                title: "黑柔光晕",
                valueText: "\(Int((cameraEngine.recipe.bloomAmount * 100).rounded()))%",
                value: $cameraEngine.recipe.bloomAmount,
                range: 0.0...1.0
            )
            recipeSlider(
                title: "胶片颗粒",
                valueText: "\(Int((cameraEngine.recipe.grainAmount * 100).rounded()))%",
                value: $cameraEngine.recipe.grainAmount,
                range: 0.0...1.0
            )
        }
    }

    private var focusControlPanel: some View {
        VStack(spacing: 12) {
            HStack {
                Text("对焦模式")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
                Spacer()
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    cameraEngine.toggleManualFocus(!cameraEngine.isManualFocus)
                } label: {
                    Text(cameraEngine.isManualFocus ? "手动估焦" : "自动对焦")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(cameraEngine.isManualFocus ? .black : .white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background {
                            Capsule().fill(cameraEngine.isManualFocus ? warmAccent : Color.white.opacity(0.16))
                        }
                }
                .buttonStyle(.plain)
            }

            if cameraEngine.isManualFocus {
                VStack(spacing: 4) {
                    HStack {
                        Text("近景微距")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.55))
                        Spacer()
                        Text(String(format: "%.2f", cameraEngine.manualFocusPosition))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(warmAccent)
                        Spacer()
                        Text("无穷远")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Slider(value: $cameraEngine.manualFocusPosition, in: 0.0...1.0)
                        .tint(warmAccent)
                }
            } else {
                Text("轻点取景框任意位置即可精准对焦与测光")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func recipeSlider(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double? = nil
    ) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.84))
                Spacer()
                Text(valueText)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(warmAccent)
            }
            if let step {
                Slider(value: value, in: range, step: step)
                    .tint(warmAccent)
            } else {
                Slider(value: value, in: range)
                    .tint(warmAccent)
            }
        }
    }

    // MARK: - Bottom Liquid Glass Shutter Deck

    private var bottomShutterDeck: some View {
        HStack {
            // Left: Latest photo thumbnail
            Button {
                if cameraEngine.lastFullPreview != nil {
                    showLastPhotoSheet = true
                }
            } label: {
                Group {
                    if let thumb = cameraEngine.lastThumbnail {
                        Image(uiImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .yuanGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
            }
            .buttonStyle(.plain)

            Spacer()

            // Center: Tactile Liquid Glass Shutter Button
            Button {
                triggerShutter()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.clear)
                        .frame(width: 78, height: 78)
                        .yuanGlass(in: Circle(), interactive: true)

                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.white, Color(hex: 0xF3ECE2)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 60, height: 60)
                        .scaleEffect(shutterPressed || cameraEngine.isCapturing ? 0.88 : 1.0)
                        .shadow(color: .white.opacity(0.22), radius: 8, x: 0, y: 0)
                }
            }
            .buttonStyle(.plain)
            .disabled(cameraEngine.isCapturing)
            .accessibilityLabel("拍照")

            Spacer()

            // Right: Film drawer toggle
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showDrawer.toggle()
            } label: {
                Image(systemName: showDrawer ? "chevron.down" : "slider.horizontal.3")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(showDrawer ? warmAccent : .white.opacity(0.92))
                    .frame(width: 48, height: 48)
            }
            .yuanGlass(
                in: Circle(),
                interactive: true,
                tint: showDrawer ? warmAccent : nil
            )
            .accessibilityLabel("展开调色台")
        }
    }

    // MARK: - Permission Denied View

    private var permissionDeniedView: some View {
        VStack(spacing: 18) {
            Image(systemName: "camera.fill")
                .font(.system(size: 36))
                .foregroundStyle(warmAccent)
            Text("需要相机权限")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
            Text("「源」需要调用后置主摄采集原始 Bayer RAW 画面，请在系统设置中开启相机权限。")
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("前往系统设置")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(warmAccent))
            }
            .buttonStyle(.plain)
        }
        .padding(28)
        .yuanGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 28)
    }

    // MARK: - Quick Preview Sheet

    private var lastPhotoPreviewSheet: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = cameraEngine.lastFullPreview {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(16)
            }
            VStack {
                HStack {
                    Spacer()
                    Button {
                        showLastPhotoSheet = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                    }
                    .yuanGlass(in: Circle(), interactive: true)
                }
                .padding(20)
                Spacer()
            }
        }
    }

    // MARK: - Helpers

    private var activePresetTitle: String {
        if let found = lutStore.availableLUTs.first(where: { $0.id == cameraEngine.recipe.presetID }) {
            return found.displayName
        }
        return "安静暖调"
    }

    private func triggerShutter() {
        guard !cameraEngine.isCapturing else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(response: 0.14, dampingFraction: 0.6)) {
            shutterPressed = true
        }
        cameraEngine.capturePhoto()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                shutterPressed = false
            }
        }
    }

    private func handleLUTImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try lutStore.importLUT(from: url)
                cameraEngine.selectPreset(imported)
                cameraEngine.refreshLUTCacheAndSync()
                cameraEngine.showBanner("已导入：\(imported.displayName)")
            } catch {
                importErrorMessage = error.localizedDescription
            }
        case .failure(let error):
            importErrorMessage = error.localizedDescription
        }
    }
}

// MARK: - Ricoh 2D White Balance Shift Pad

private struct WhiteBalanceShiftPad: View {
    @Binding var amberBlue: Double
    @Binding var greenMagenta: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let dotX = (CGFloat((amberBlue + 10.0) / 20.0)) * w
            let dotY = (CGFloat(1.0 - (greenMagenta + 10.0) / 20.0)) * h

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(hex: 0x355C7D).opacity(0.28),
                                Color(hex: 0xD8A878).opacity(0.28)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(hex: 0x6AA382).opacity(0.22),
                                Color(hex: 0xB86D8E).opacity(0.20)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                // Hairline crosshairs
                Path { path in
                    path.move(to: CGPoint(x: w / 2, y: 8))
                    path.addLine(to: CGPoint(x: w / 2, y: h - 8))
                    path.move(to: CGPoint(x: 8, y: h / 2))
                    path.addLine(to: CGPoint(x: w - 8, y: h / 2))
                }
                .stroke(Color.white.opacity(0.22), lineWidth: 0.6)

                // Tiny axis labels
                VStack {
                    Text("G").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Text("M").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                }
                .padding(.vertical, 4)

                HStack {
                    Text("B").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Text("A").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                }
                .padding(.horizontal, 5)

                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .position(x: min(max(dotX, 8), w - 8), y: min(max(dotY, 8), h - 8))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let nx = min(max(value.location.x / max(w, 1), 0.0), 1.0)
                        let ny = min(max(value.location.y / max(h, 1), 0.0), 1.0)
                        amberBlue = (Double(nx) * 20.0) - 10.0
                        greenMagenta = (Double(1.0 - ny) * 20.0) - 10.0
                    }
            )
            .onTapGesture(count: 2) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                amberBlue = 0.0
                greenMagenta = 0.0
            }
        }
    }
}

// MARK: - Hardware Volume Button Shutter (iOS 17.2+)

private struct HardwareShutterBridge: UIViewRepresentable {
    let onShutter: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        if #available(iOS 17.2, *) {
            let interaction = AVCaptureEventInteraction { event in
                if event.phase == .ended {
                    onShutter()
                }
            }
            view.addInteraction(interaction)
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
