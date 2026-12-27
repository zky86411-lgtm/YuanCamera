import Foundation
import CoreImage
import CoreGraphics
import Metal
import UniformTypeIdentifiers

/// Shared GPU-backed rendering pipeline used by BOTH the live viewfinder and final high-res exports.
/// This guarantees WYSIWYG parity between preview frames and saved photos.
public final class FilmPipeline {
    public let device: MTLDevice?
    public let commandQueue: MTLCommandQueue?
    public let ciContext: CIContext

    private let computePipelineState: MTLComputePipelineState?
    private let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let grainNoiseSource: CIImage

    public init() {
        let mtlDevice = MTLCreateSystemDefaultDevice()
        self.device = mtlDevice
        self.commandQueue = mtlDevice?.makeCommandQueue()

        let options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.linearSRGB) as Any,
            .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
            .cacheIntermediates: false
        ]

        if let mtlDevice {
            self.ciContext = CIContext(mtlDevice: mtlDevice, options: options)
            if let library = mtlDevice.makeDefaultLibrary(),
               let function = library.makeFunction(name: "filmicGrainAndRolloff") {
                self.computePipelineState = try? mtlDevice.makeComputePipelineState(function: function)
            } else {
                self.computePipelineState = nil
            }
        } else {
            self.ciContext = CIContext(options: options)
            self.computePipelineState = nil
        }

        // Pre-build an infinite monochrome noise pattern source for consistent grain generation.
        if let noiseFilter = CIFilter(name: "CIRandomGenerator"),
           let rawNoise = noiseFilter.outputImage {
            self.grainNoiseSource = rawNoise
        } else {
            self.grainNoiseSource = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1.0))
        }
    }

    /// Decodes raw Bayer DNG sensor data with Apple's default oversharpening and local tone mapping disabled.
    public func decodeBayerRAW(dngData: Data, recipe: FilmRecipe) -> CIImage? {
        guard let rawFilter = CIRAWFilter(imageData: dngData, identifierHint: UTType.rawImage.identifier) else {
            return nil
        }

        let safeRecipe = recipe.clamped()
        rawFilter.isDraftModeEnabled = false
        rawFilter.boostAmount = 0.76
        rawFilter.boostShadowAmount = Float(max(0.35, 0.72 - safeRecipe.shadowDepth * 0.45))
        rawFilter.isGamutMappingEnabled = true

        if rawFilter.isLensCorrectionSupported {
            rawFilter.isLensCorrectionEnabled = true
        }
        if rawFilter.isSharpnessSupported {
            rawFilter.sharpnessAmount = 0.0
        }
        if rawFilter.isDetailSupported {
            rawFilter.detailAmount = 0.0
        }
        if rawFilter.isContrastSupported {
            rawFilter.contrastAmount = 0.0
        }
        if rawFilter.isLocalToneMapSupported {
            rawFilter.localToneMapAmount = 0.0
        }
        if rawFilter.isLuminanceNoiseReductionSupported {
            rawFilter.luminanceNoiseReductionAmount = 0.06
        }
        if rawFilter.isColorNoiseReductionSupported {
            rawFilter.colorNoiseReductionAmount = 0.45
        }

        return rawFilter.outputImage
    }

    /// Applies the full Ricoh-inspired film pipeline onto a `CIImage`.
    public func applyLook(
        to input: CIImage,
        recipe: FilmRecipe,
        lut: ParsedCubeLUT?,
        focalLength: FocalLength,
        applyCrop: Bool,
        isPreview: Bool
    ) -> CIImage {
        let safeRecipe = recipe.clamped()

        // 1. Normalize extent origin to (0, 0).
        var image = input.transformed(
            by: CGAffineTransform(translationX: -input.extent.origin.x, y: -input.extent.origin.y)
        )

        // 2. Optional centered editorial focal-length crop.
        if applyCrop && focalLength.zoomFactor > 1.0 {
            let cropRect = focalLength.cropRect(for: image.extent.size)
            if cropRect.width > 1 && cropRect.height > 1 {
                image = image
                    .cropped(to: cropRect)
                    .transformed(by: CGAffineTransform(translationX: -cropRect.origin.x, y: -cropRect.origin.y))
            }
        }

        let targetExtent = image.extent

        // 3. Ricoh-style Amber/Blue & Green/Magenta white balance shift.
        if abs(safeRecipe.wbAmberBlue) > 0.05 || abs(safeRecipe.wbGreenMagenta) > 0.05 {
            if let wb = CIFilter(name: "CITemperatureAndTint") {
                wb.setValue(image, forKey: kCIInputImageKey)
                wb.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
                wb.setValue(
                    CIVector(
                        x: 6500.0 - safeRecipe.wbAmberBlue * 140.0,
                        y: safeRecipe.wbGreenMagenta * 9.0
                    ),
                    forKey: "inputTargetNeutral"
                )
                if let out = wb.outputImage {
                    image = out.cropped(to: targetExtent)
                }
            }
        }

        // 4. Smooth filmic tone curve (quiet shadow toe + creamy highlight shoulder).
        if let curve = CIFilter(name: "CIToneCurve") {
            let shadowPull = CGFloat(safeRecipe.shadowDepth) * 0.075
            let highlightSoft = CGFloat(safeRecipe.highlightRolloff) * 0.055
            curve.setValue(image, forKey: kCIInputImageKey)
            curve.setValue(CIVector(x: 0.0, y: 0.0), forKey: "inputPoint0")
            curve.setValue(CIVector(x: 0.25, y: max(0.14, 0.25 - shadowPull)), forKey: "inputPoint1")
            curve.setValue(CIVector(x: 0.50, y: 0.50 - shadowPull * 0.15), forKey: "inputPoint2")
            curve.setValue(CIVector(x: 0.78, y: 0.78 - highlightSoft * 0.35), forKey: "inputPoint3")
            curve.setValue(CIVector(x: 1.0, y: max(0.90, 1.0 - highlightSoft)), forKey: "inputPoint4")
            if let out = curve.outputImage {
                image = out.cropped(to: targetExtent)
            }
        }

        // 5. 3D `.cube` LUT application blended by `lutIntensity`.
        if let lut, safeRecipe.lutIntensity > 0.005 {
            if let cube = CIFilter(name: "CIColorCubeWithColorSpace") {
                cube.setValue(image, forKey: kCIInputImageKey)
                cube.setValue(lut.dimension, forKey: "inputCubeDimension")
                cube.setValue(lut.rgbaData, forKey: "inputCubeData")
                cube.setValue(sRGBColorSpace, forKey: "inputColorSpace")
                if let lutOutput = cube.outputImage?.cropped(to: targetExtent) {
                    if safeRecipe.lutIntensity >= 0.995 {
                        image = lutOutput
                    } else if let alphaFilter = CIFilter(name: "CIColorMatrix"),
                              let blend = CIFilter(name: "CISourceOverCompositing") {
                        alphaFilter.setValue(lutOutput, forKey: kCIInputImageKey)
                        alphaFilter.setValue(CIVector(x: 0, y: 0, z: 0, w: CGFloat(safeRecipe.lutIntensity)), forKey: "inputAVector")
                        if let fadedLUT = alphaFilter.outputImage {
                            blend.setValue(fadedLUT, forKey: kCIInputImageKey)
                            blend.setValue(image, forKey: kCIInputBackgroundImageKey)
                            if let blended = blend.outputImage {
                                image = blended.cropped(to: targetExtent)
                            }
                        }
                    }
                }
            }
        }

        // 6. Restrained Black-Mist highlight bloom (kills harsh digital edge glare).
        if safeRecipe.bloomAmount > 0.01 {
            let blurScale: CGFloat = isPreview ? 0.012 : 0.009
            let blurRadius = max(4.0, min(42.0, targetExtent.width * blurScale))
            if let threshold = CIFilter(name: "CIColorMatrix"),
               let clamp = CIFilter(name: "CIColorClamp"),
               let blur = CIFilter(name: "CIGaussianBlur"),
               let tint = CIFilter(name: "CIColorMatrix"),
               let screen = CIFilter(name: "CIScreenBlendMode") {
                // Isolate highlights above ~0.78
                threshold.setValue(image, forKey: kCIInputImageKey)
                threshold.setValue(CIVector(x: 1.6, y: 0, z: 0, w: 0), forKey: "inputRVector")
                threshold.setValue(CIVector(x: 0, y: 1.6, z: 0, w: 0), forKey: "inputGVector")
                threshold.setValue(CIVector(x: 0, y: 0, z: 1.6, w: 0), forKey: "inputBVector")
                threshold.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                threshold.setValue(CIVector(x: -1.18, y: -1.18, z: -1.18, w: 0), forKey: "inputBiasVector")

                clamp.setValue(threshold.outputImage, forKey: kCIInputImageKey)
                clamp.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputMinComponents")
                clamp.setValue(CIVector(x: 1, y: 1, z: 1, w: 1), forKey: "inputMaxComponents")

                if let clampedHigh = clamp.outputImage?.clampedToExtent() {
                    blur.setValue(clampedHigh, forKey: kCIInputImageKey)
                    blur.setValue(blurRadius, forKey: kCIInputRadiusKey)

                    let strength = CGFloat(safeRecipe.bloomAmount) * 0.42
                    // Very subtle warm halation tint
                    tint.setValue(blur.outputImage?.cropped(to: targetExtent), forKey: kCIInputImageKey)
                    tint.setValue(CIVector(x: strength * 1.06, y: 0, z: 0, w: 0), forKey: "inputRVector")
                    tint.setValue(CIVector(x: 0, y: strength * 0.96, z: 0, w: 0), forKey: "inputGVector")
                    tint.setValue(CIVector(x: 0, y: 0, z: strength * 0.84, w: 0), forKey: "inputBVector")

                    screen.setValue(tint.outputImage, forKey: kCIInputImageKey)
                    screen.setValue(image, forKey: kCIInputBackgroundImageKey)
                    if let out = screen.outputImage {
                        image = out.cropped(to: targetExtent)
                    }
                }
            }
        }

        // 7. Resolution-proportional organic monochrome film grain.
        if safeRecipe.grainAmount > 0.01 {
            let grainScale = max(1.0, targetExtent.width / 1100.0)
            let grainAlpha = CGFloat(safeRecipe.grainAmount) * 0.16
            let scaledNoise = grainNoiseSource
                .transformed(by: CGAffineTransform(scaleX: grainScale, y: grainScale))
                .cropped(to: targetExtent)

            if let mono = CIFilter(name: "CIColorControls"),
               let matrix = CIFilter(name: "CIColorMatrix"),
               let blend = CIFilter(name: "CISoftLightBlendMode") {
                mono.setValue(scaledNoise, forKey: kCIInputImageKey)
                mono.setValue(0.0, forKey: kCIInputSaturationKey)
                mono.setValue(0.65, forKey: kCIInputContrastKey)

                matrix.setValue(mono.outputImage, forKey: kCIInputImageKey)
                matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: grainAlpha), forKey: "inputAVector")

                blend.setValue(matrix.outputImage, forKey: kCIInputImageKey)
                blend.setValue(image, forKey: kCIInputBackgroundImageKey)
                if let out = blend.outputImage {
                    image = out.cropped(to: targetExtent)
                }
            }
        }

        return image.cropped(to: targetExtent)
    }

    /// Optional Metal compute pass for still captures (applies AgX-like shoulder and pixel grain).
    public func renderWithMetalKernelIfAvailable(image: CIImage, recipe: FilmRecipe) -> CIImage {
        guard let device,
              let commandQueue,
              let pipelineState = computePipelineState,
              image.extent.width > 0,
              image.extent.height > 0 else {
            return image
        }

        let width = Int(image.extent.width.rounded())
        let height = Int(image.extent.height.rounded())
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]

        guard let inTex = device.makeTexture(descriptor: desc),
              let outTex = device.makeTexture(descriptor: desc),
              let cmdBuffer = commandQueue.makeCommandBuffer() else {
            return image
        }

        let dest = CIRenderDestination(mtlTexture: inTex, commandBuffer: cmdBuffer)
        dest.isFlipped = false
        guard (try? ciContext.startTask(toRender: image, to: dest)) != nil,
              let encoder = cmdBuffer.makeComputeCommandEncoder() else {
            return image
        }

        struct FilmShaderParams {
            var grainAmount: Float
            var highlightRolloff: Float
            var shadowDepth: Float
            var seed: Float
        }

        var params = FilmShaderParams(
            grainAmount: Float(recipe.grainAmount * 0.55),
            highlightRolloff: Float(recipe.highlightRolloff * 0.50),
            shadowDepth: Float(recipe.shadowDepth * 0.35),
            seed: Float.random(in: 1.0...999.0)
        )

        encoder.setComputePipelineState(pipelineState)
        encoder.setTexture(inTex, index: 0)
        encoder.setTexture(outTex, index: 1)
        encoder.setBytes(&params, length: MemoryLayout<FilmShaderParams>.stride, index: 0)

        let threadWidth = pipelineState.threadExecutionWidth
        let threadHeight = max(1, pipelineState.maxTotalThreadsPerThreadgroup / threadWidth)
        let threadsPerGroup = MTLSize(width: threadWidth, height: threadHeight, depth: 1)
        let gridSize = MTLSize(width: width, height: height, depth: 1)
        encoder.dispatchThreads(gridSize, threadsPerThreadgroup: threadsPerGroup)
        encoder.endEncoding()

        cmdBuffer.commit()
        cmdBuffer.waitUntilCompleted()

        if let result = CIImage(mtlTexture: outTex, options: [.colorSpace: sRGBColorSpace]) {
            return result
        }
        return image
    }

    /// Exports a rendered `CIImage` to HEIF (preferred) or JPEG preserving orientation/EXIF metadata.
    public func exportHEIFOrJPEGData(from image: CIImage, properties: [String: Any]? = nil) -> (data: Data, uniformType: UTType)? {
        var merged = image
        if let properties {
            merged = image.settingProperties(properties)
        }
        if let heif = ciContext.heifRepresentation(
            of: merged,
            format: .RGBA8,
            colorSpace: sRGBColorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.94]
        ) {
            return (heif, .heif)
        }
        if let jpeg = ciContext.jpegRepresentation(
            of: merged,
            colorSpace: sRGBColorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.94]
        ) {
            return (jpeg, .jpeg)
        }
        return nil
    }
}
