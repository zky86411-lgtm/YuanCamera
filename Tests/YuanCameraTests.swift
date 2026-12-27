import XCTest
@testable import YuanCamera

final class YuanCameraTests: XCTestCase {

    func testParseSyntheticCubeLUTOrderingAndDomain() throws {
        let cube = """
        TITLE "Test Cube"
        # comment line
        LUT_3D_SIZE 2
        DOMAIN_MIN 0.0 0.0 0.0
        DOMAIN_MAX 2.0 2.0 2.0

        0.0 0.0 0.0
        2.0 0.0 0.0
        0.0 2.0 0.0
        2.0 2.0 0.0
        0.0 0.0 2.0
        2.0 0.0 2.0
        0.0 2.0 2.0
        2.0 2.0 2.0
        """

        let parsed = try CubeLUTParser.parse(contents: cube, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.title, "Test Cube")
        XCTAssertEqual(parsed.dimension, 2)
        XCTAssertEqual(parsed.rgbaData.count, 2 * 2 * 2 * 4 * MemoryLayout<Float>.size)

        let floats = parsed.rgbaData.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        // Entry 1 (R=1, G=0, B=0) normalized from 2.0/2.0 -> 1.0
        XCTAssertEqual(floats[4], 1.0, accuracy: 1e-5)
        XCTAssertEqual(floats[5], 0.0, accuracy: 1e-5)
        XCTAssertEqual(floats[6], 0.0, accuracy: 1e-5)
        XCTAssertEqual(floats[7], 1.0, accuracy: 1e-5)
        // Entry 4 (R=0, G=0, B=1)
        XCTAssertEqual(floats[16], 0.0, accuracy: 1e-5)
        XCTAssertEqual(floats[17], 0.0, accuracy: 1e-5)
        XCTAssertEqual(floats[18], 1.0, accuracy: 1e-5)
        XCTAssertEqual(floats[19], 1.0, accuracy: 1e-5)
    }

    func testRejectInvalidCubeLUTInputs() {
        XCTAssertThrowsError(try CubeLUTParser.parse(contents: "   \n  ")) { error in
            XCTAssertEqual(error as? CubeLUTError, .emptyFile)
        }

        XCTAssertThrowsError(try CubeLUTParser.parse(contents: "0.0 0.0 0.0\n")) { error in
            XCTAssertEqual(error as? CubeLUTError, .missingSize)
        }

        XCTAssertThrowsError(try CubeLUTParser.parse(contents: "LUT_3D_SIZE 1\n0 0 0\n")) { error in
            XCTAssertEqual(error as? CubeLUTError, .unsupportedSize(1))
        }

        let wrongCount = """
        LUT_3D_SIZE 2
        0.0 0.0 0.0
        1.0 0.0 0.0
        """
        XCTAssertThrowsError(try CubeLUTParser.parse(contents: wrongCount)) { error in
            XCTAssertEqual(error as? CubeLUTError, .invalidRowCount(expected: 8, actual: 2))
        }

        let badNumber = """
        LUT_3D_SIZE 2
        0.0 abc 0.0
        """
        XCTAssertThrowsError(try CubeLUTParser.parse(contents: badNumber)) { error in
            XCTAssertEqual(error as? CubeLUTError, .malformedLine(2))
        }
    }

    func testBundledCubePresetsAreValid33Dimension() throws {
        for preset in BuiltInPreset.all {
            let url = Bundle.main.url(forResource: preset.id, withExtension: "cube", subdirectory: "LUTs")
                ?? Bundle.main.url(forResource: preset.id, withExtension: "cube")
            let unwrappedURL = try XCTUnwrap(url, "Missing bundled LUT: \(preset.id).cube")
            let parsed = try CubeLUTParser.parse(url: unwrappedURL)
            XCTAssertEqual(parsed.dimension, 33)
            XCTAssertEqual(parsed.rgbaData.count, 33 * 33 * 33 * 4 * MemoryLayout<Float>.size)
        }
    }

    func testFilmRecipeClamping() {
        let dirty = FilmRecipe(
            presetID: "QuietWarm",
            lutIntensity: 2.5,
            exposureBias: -9.0,
            wbAmberBlue: 42.0,
            wbGreenMagenta: -15.0,
            shadowDepth: -0.5,
            highlightRolloff: 3.0,
            bloomAmount: .nan,
            grainAmount: 1.9,
            saveDNG: true
        ).clamped()

        XCTAssertEqual(dirty.lutIntensity, 1.0)
        XCTAssertEqual(dirty.exposureBias, -2.0)
        XCTAssertEqual(dirty.wbAmberBlue, 10.0)
        XCTAssertEqual(dirty.wbGreenMagenta, -10.0)
        XCTAssertEqual(dirty.shadowDepth, 0.0)
        XCTAssertEqual(dirty.highlightRolloff, 1.0)
        XCTAssertEqual(dirty.bloomAmount, 0.0)
        XCTAssertEqual(dirty.grainAmount, 1.0)
        XCTAssertTrue(dirty.saveDNG)
    }

    func testFocalLengthCropRectGeometry() {
        let size = CGSize(width: 4000, height: 3000)

        let full = FocalLength.mm26.cropRect(for: size)
        XCTAssertEqual(full, CGRect(x: 0, y: 0, width: 4000, height: 3000))

        let tele = FocalLength.mm52.cropRect(for: size)
        XCTAssertEqual(tele, CGRect(x: 1000, y: 750, width: 2000, height: 1500))

        let gr3x = FocalLength.mm40.cropRect(for: size)
        XCTAssertEqual(gr3x.midX, size.width / 2, accuracy: 0.001)
        XCTAssertEqual(gr3x.midY, size.height / 2, accuracy: 0.001)
        XCTAssertEqual(gr3x.width, 4000.0 / (40.0 / 26.0), accuracy: 0.001)

        XCTAssertEqual(FocalLength.mm35.cropRect(for: .zero), .zero)
    }
}
