import Foundation

/// Errors raised when validating and parsing an Adobe `.cube` 3D LUT file.
public enum CubeLUTError: Error, LocalizedError, Equatable {
    case emptyFile
    case missingSize
    case unsupportedSize(Int)
    case invalidRowCount(expected: Int, actual: Int)
    case malformedLine(Int)

    public var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "LUT 文件为空。"
        case .missingSize:
            return "缺少 LUT_3D_SIZE 定义，仅支持 3D .cube LUT。"
        case .unsupportedSize(let size):
            return "不支持的 LUT 维度：\(size)（允许范围 2~65）。"
        case .invalidRowCount(let expected, let actual):
            return "LUT 数据行数不匹配：期望 \(expected) 行，实际 \(actual) 行。"
        case .malformedLine(let lineNumber):
            return "LUT 第 \(lineNumber) 行格式无效。"
        }
    }
}

/// Parsed 3D LUT packed as little-endian Float32 RGBA data (ready for `CIColorCubeWithColorSpace`).
/// Standard `.cube` order is preserved: R varies fastest, G middle, B slowest.
public struct ParsedCubeLUT: Equatable {
    public let title: String
    public let dimension: Int
    public let rgbaData: Data

    public init(title: String, dimension: Int, rgbaData: Data) {
        self.title = title
        self.dimension = dimension
        self.rgbaData = rgbaData
    }
}

/// Strict, zero-dependency parser for Adobe `.cube` 3D LUT files.
public struct CubeLUTParser {
    public static func parse(url: URL) throws -> ParsedCubeLUT {
        let contents = try String(contentsOf: url, encoding: .utf8)
        let fallback = url.deletingPathExtension().lastPathComponent
        return try parse(contents: contents, fallbackTitle: fallback)
    }

    public static func parse(contents: String, fallbackTitle: String = "Custom LUT") throws -> ParsedCubeLUT {
        let normalized = contents
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmedAll = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else {
            throw CubeLUTError.emptyFile
        }

        var title = fallbackTitle
        var dimension: Int?
        var domainMin: (Float, Float, Float) = (0.0, 0.0, 0.0)
        var domainMax: (Float, Float, Float) = (1.0, 1.0, 1.0)
        var triplets: [Float] = []

        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, rawLine) in lines.enumerated() {
            let lineNumber = index + 1
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }

            if line.hasPrefix("TITLE") {
                let value = line.dropFirst("TITLE".count).trimmingCharacters(in: .whitespaces)
                let cleaned = value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !cleaned.isEmpty {
                    title = cleaned
                }
                continue
            }

            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard parts.count >= 2, let parsedSize = Int(parts[1]) else {
                    throw CubeLUTError.malformedLine(lineNumber)
                }
                guard (2...65).contains(parsedSize) else {
                    throw CubeLUTError.unsupportedSize(parsedSize)
                }
                dimension = parsedSize
                triplets.reserveCapacity(parsedSize * parsedSize * parsedSize * 4)
                continue
            }

            if line.hasPrefix("DOMAIN_MIN") {
                domainMin = try parseTriplet(from: line, skipFirstToken: true, lineNumber: lineNumber)
                continue
            }

            if line.hasPrefix("DOMAIN_MAX") {
                domainMax = try parseTriplet(from: line, skipFirstToken: true, lineNumber: lineNumber)
                continue
            }

            // Skip harmless metadata directives if present in third-party .cube files
            if line.hasPrefix("LUT_1D_SIZE") || line.hasPrefix("LUT_3D_INPUT_RANGE") || line.hasPrefix("LUT_1D_INPUT_RANGE") {
                if line.hasPrefix("LUT_1D_SIZE") {
                    throw CubeLUTError.missingSize
                }
                continue
            }

            let (r, g, b) = try parseTriplet(from: line, skipFirstToken: false, lineNumber: lineNumber)
            let spanR = max(domainMax.0 - domainMin.0, 1e-6)
            let spanG = max(domainMax.1 - domainMin.1, 1e-6)
            let spanB = max(domainMax.2 - domainMin.2, 1e-6)

            let nr = clamp01((r - domainMin.0) / spanR)
            let ng = clamp01((g - domainMin.1) / spanG)
            let nb = clamp01((b - domainMin.2) / spanB)

            triplets.append(nr)
            triplets.append(ng)
            triplets.append(nb)
            triplets.append(1.0)
        }

        guard let dim = dimension else {
            throw CubeLUTError.missingSize
        }

        let expectedCount = dim * dim * dim
        let actualCount = triplets.count / 4
        guard actualCount == expectedCount else {
            throw CubeLUTError.invalidRowCount(expected: expectedCount, actual: actualCount)
        }

        let data = triplets.withUnsafeBufferPointer { buffer in
            Data(buffer: buffer)
        }
        return ParsedCubeLUT(title: title, dimension: dim, rgbaData: data)
    }

    private static func parseTriplet(from line: String, skipFirstToken: Bool, lineNumber: Int) throws -> (Float, Float, Float) {
        let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
        let start = skipFirstToken ? 1 : 0
        guard parts.count == start + 3,
              let r = Float(parts[start]),
              let g = Float(parts[start + 1]),
              let b = Float(parts[start + 2]),
              r.isFinite, g.isFinite, b.isFinite else {
            throw CubeLUTError.malformedLine(lineNumber)
        }
        return (r, g, b)
    }

    private static func clamp01(_ value: Float) -> Float {
        min(max(value, 0.0), 1.0)
    }
}
