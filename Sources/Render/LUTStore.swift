import Foundation
import Combine

public struct LUTDescriptor: Identifiable, Equatable {
    public let id: String
    public let displayName: String
    public let subtitle: String
    public let fileURL: URL
    public let isBuiltIn: Bool
    public let accentHex: UInt32

    public init(
        id: String,
        displayName: String,
        subtitle: String,
        fileURL: URL,
        isBuiltIn: Bool,
        accentHex: UInt32 = 0xC8B8A6
    ) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.fileURL = fileURL
        self.isBuiltIn = isBuiltIn
        self.accentHex = accentHex
    }
}

/// Manages bundled signature `.cube` LUTs and user-imported LUTs persisted in `Documents/LUTs/`.
@MainActor
public final class LUTStore: ObservableObject {
    @Published public private(set) var availableLUTs: [LUTDescriptor] = []

    private var cache: [String: ParsedCubeLUT] = [:]
    private let fileManager = FileManager.default

    private var customDirectoryURL: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("LUTs", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    public init() {
        reloadAll()
    }

    public func reloadAll() {
        var descriptors: [LUTDescriptor] = []

        // 1. Built-in presets (support both `LUTs/` subfolder and flattened bundle root).
        for preset in BuiltInPreset.all {
            if let url = locateBundledCube(named: preset.id) {
                descriptors.append(
                    LUTDescriptor(
                        id: preset.id,
                        displayName: preset.displayName,
                        subtitle: preset.subtitle,
                        fileURL: url,
                        isBuiltIn: true,
                        accentHex: preset.accentHex
                    )
                )
            }
        }

        // 2. Persisted user-imported `.cube` LUTs.
        let dir = customDirectoryURL
        let urls = (try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        let customURLs = urls
            .filter { $0.pathExtension.lowercased() == "cube" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        for url in customURLs {
            let baseName = url.deletingPathExtension().lastPathComponent
            let id = "custom:\(baseName)"
            descriptors.append(
                LUTDescriptor(
                    id: id,
                    displayName: baseName,
                    subtitle: "自定义 LUT",
                    fileURL: url,
                    isBuiltIn: false,
                    accentHex: 0xD4D4D8
                )
            )
        }

        availableLUTs = descriptors
    }

    public func parsedLUT(for id: String) -> ParsedCubeLUT? {
        if let cached = cache[id] {
            return cached
        }
        guard let descriptor = availableLUTs.first(where: { $0.id == id }) else {
            return nil
        }
        guard let parsed = try? CubeLUTParser.parse(url: descriptor.fileURL) else {
            return nil
        }
        cache[id] = parsed
        return parsed
    }

    /// Validates a user-selected `.cube` file BEFORE copying it into the sandbox.
    public func importLUT(from sourceURL: URL) throws -> LUTDescriptor {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        // Validate syntax and dimensions before touching sandbox storage.
        let parsed = try CubeLUTParser.parse(url: sourceURL)

        let rawName = sourceURL.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBaseName = rawName.isEmpty ? "CustomLUT" : sanitizeFilename(rawName)
        var targetName = safeBaseName
        var targetURL = customDirectoryURL.appendingPathComponent("\(targetName).cube")

        var suffix = 2
        while fileManager.fileExists(atPath: targetURL.path) {
            targetName = "\(safeBaseName)_\(suffix)"
            targetURL = customDirectoryURL.appendingPathComponent("\(targetName).cube")
            suffix += 1
        }

        try fileManager.copyItem(at: sourceURL, to: targetURL)
        let descriptor = LUTDescriptor(
            id: "custom:\(targetName)",
            displayName: targetName,
            subtitle: "\(parsed.dimension)³ LUT",
            fileURL: targetURL,
            isBuiltIn: false,
            accentHex: 0xD4D4D8
        )
        cache[descriptor.id] = parsed
        reloadAll()
        return descriptor
    }

    public func deleteCustomLUT(_ descriptor: LUTDescriptor) {
        guard !descriptor.isBuiltIn else { return }
        try? fileManager.removeItem(at: descriptor.fileURL)
        cache.removeValue(forKey: descriptor.id)
        reloadAll()
    }

    private func locateBundledCube(named name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: "cube", subdirectory: "LUTs") {
            return url
        }
        return Bundle.main.url(forResource: name, withExtension: "cube")
    }

    private func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
        return name.components(separatedBy: invalid).joined(separator: "_")
    }
}
