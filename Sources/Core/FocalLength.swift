import Foundation
import CoreGraphics

/// Four editorial focal lengths tuned for iPhone 16e's 26mm f/1.6 main sensor.
public enum FocalLength: Int, CaseIterable, Identifiable, Codable, Equatable {
    case mm26 = 26
    case mm35 = 35
    case mm40 = 40
    case mm52 = 52

    public var id: Int { rawValue }

    /// Relative zoom factor against the native 26mm lens.
    public var zoomFactor: CGFloat {
        switch self {
        case .mm26: return 1.0
        case .mm35: return 35.0 / 26.0
        case .mm40: return 40.0 / 26.0
        case .mm52: return 2.0
        }
    }

    public var label: String {
        "\(rawValue)"
    }

    public var subtitle: String {
        switch self {
        case .mm26: return "扫街"
        case .mm35: return "纪实"
        case .mm40: return "GR3x"
        case .mm52: return "人像"
        }
    }

    /// Computes a centered crop rectangle for a given image size.
    /// Returns `.zero` if the input size is non-positive.
    public func cropRect(for size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else {
            return .zero
        }
        guard zoomFactor > 1.0 else {
            return CGRect(origin: .zero, size: size)
        }
        let croppedWidth = size.width / zoomFactor
        let croppedHeight = size.height / zoomFactor
        let originX = (size.width - croppedWidth) * 0.5
        let originY = (size.height - croppedHeight) * 0.5
        return CGRect(x: originX, y: originY, width: croppedWidth, height: croppedHeight)
    }
}
