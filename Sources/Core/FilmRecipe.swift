import Foundation

/// Dual capture mode engineered specifically for the single-lens 48MP iPhone 16e.
public enum CaptureMode: String, CaseIterable, Identifiable, Codable, Equatable {
    case pureRAW
    case fusionSafe

    public var id: String { rawValue }

    public var badgeTitle: String {
        switch self {
        case .pureRAW: return "RAW"
        case .fusionSafe: return "48MP"
        }
    }

    public var detailDescription: String {
        switch self {
        case .pureRAW: return "Bayer RAW · 零锐化"
        case .fusionSafe: return "高解析融合 · 暗光兜底"
        }
    }
}

/// Complete, serializable rendering recipe for 「源」.
public struct FilmRecipe: Equatable, Codable {
    public var presetID: String
    /// Blend intensity for the active 3D `.cube` LUT (`0.0...1.0`).
    public var lutIntensity: Double
    /// Exposure compensation bias in EV (`-2.0...2.0`). Default `-0.3` protects highlights like Ricoh GR.
    public var exposureBias: Double
    /// Amber–Blue white balance shift (`-10.0...10.0`). Positive = warmer amber.
    public var wbAmberBlue: Double
    /// Green–Magenta white balance shift (`-10.0...10.0`). Positive = subtle Ricoh green.
    public var wbGreenMagenta: Double
    /// Deepens shadows for calm quiet contrast (`0.0...1.0`).
    public var shadowDepth: Double
    /// Softens highlight rolloff shoulder (`0.0...1.0`).
    public var highlightRolloff: Double
    /// Restrained black-mist highlight bloom (`0.0...1.0`).
    public var bloomAmount: Double
    /// Organic silver-halide film grain (`0.0...1.0`).
    public var grainAmount: Double
    /// When true in Bayer RAW mode, also saves the raw DNG file to Photos.
    public var saveDNG: Bool

    public init(
        presetID: String = "QuietWarm",
        lutIntensity: Double = 0.85,
        exposureBias: Double = -0.3,
        wbAmberBlue: Double = 1.5,
        wbGreenMagenta: Double = 0.5,
        shadowDepth: Double = 0.35,
        highlightRolloff: Double = 0.45,
        bloomAmount: Double = 0.20,
        grainAmount: Double = 0.22,
        saveDNG: Bool = false
    ) {
        self.presetID = presetID
        self.lutIntensity = lutIntensity
        self.exposureBias = exposureBias
        self.wbAmberBlue = wbAmberBlue
        self.wbGreenMagenta = wbGreenMagenta
        self.shadowDepth = shadowDepth
        self.highlightRolloff = highlightRolloff
        self.bloomAmount = bloomAmount
        self.grainAmount = grainAmount
        self.saveDNG = saveDNG
    }

    public func clamped() -> FilmRecipe {
        var copy = self
        copy.lutIntensity = Self.clamp(lutIntensity, to: 0.0...1.0)
        copy.exposureBias = Self.clamp(exposureBias, to: -2.0...2.0)
        copy.wbAmberBlue = Self.clamp(wbAmberBlue, to: -10.0...10.0)
        copy.wbGreenMagenta = Self.clamp(wbGreenMagenta, to: -10.0...10.0)
        copy.shadowDepth = Self.clamp(shadowDepth, to: 0.0...1.0)
        copy.highlightRolloff = Self.clamp(highlightRolloff, to: 0.0...1.0)
        copy.bloomAmount = Self.clamp(bloomAmount, to: 0.0...1.0)
        copy.grainAmount = Self.clamp(grainAmount, to: 0.0...1.0)
        return copy
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        if value.isNaN { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Built-in signature film presets bundled with 「源」.
public struct BuiltInPreset: Identifiable, Equatable {
    public let id: String
    public let displayName: String
    public let subtitle: String
    public let accentHex: UInt32
    public let defaultRecipe: FilmRecipe

    public static let all: [BuiltInPreset] = [
        BuiltInPreset(
            id: "QuietWarm",
            displayName: "安静暖调",
            subtitle: "Quiet Warm",
            accentHex: 0xD8A878,
            defaultRecipe: FilmRecipe(
                presetID: "QuietWarm",
                lutIntensity: 0.85,
                exposureBias: -0.3,
                wbAmberBlue: 1.5,
                wbGreenMagenta: 0.5,
                shadowDepth: 0.35,
                highlightRolloff: 0.45,
                bloomAmount: 0.20,
                grainAmount: 0.22
            )
        ),
        BuiltInPreset(
            id: "RealNeg",
            displayName: "克制负片",
            subtitle: "Real Neg",
            accentHex: 0x8CA6A0,
            defaultRecipe: FilmRecipe(
                presetID: "RealNeg",
                lutIntensity: 0.82,
                exposureBias: -0.2,
                wbAmberBlue: 0.2,
                wbGreenMagenta: 1.2,
                shadowDepth: 0.22,
                highlightRolloff: 0.52,
                bloomAmount: 0.16,
                grainAmount: 0.28
            )
        ),
        BuiltInPreset(
            id: "WarmPortrait",
            displayName: "暖调人像",
            subtitle: "Warm Portrait",
            accentHex: 0xE2AE93,
            defaultRecipe: FilmRecipe(
                presetID: "WarmPortrait",
                lutIntensity: 0.78,
                exposureBias: -0.1,
                wbAmberBlue: 1.8,
                wbGreenMagenta: -0.2,
                shadowDepth: 0.20,
                highlightRolloff: 0.60,
                bloomAmount: 0.32,
                grainAmount: 0.16
            )
        ),
        BuiltInPreset(
            id: "QuietMono",
            displayName: "静谧黑白",
            subtitle: "Quiet Mono",
            accentHex: 0xB8B8BC,
            defaultRecipe: FilmRecipe(
                presetID: "QuietMono",
                lutIntensity: 1.00,
                exposureBias: -0.4,
                wbAmberBlue: 0.0,
                wbGreenMagenta: 0.0,
                shadowDepth: 0.50,
                highlightRolloff: 0.38,
                bloomAmount: 0.12,
                grainAmount: 0.34
            )
        )
    ]

    public static func find(id: String) -> BuiltInPreset? {
        all.first { $0.id == id }
    }
}
