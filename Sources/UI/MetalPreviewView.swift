import SwiftUI
import MetalKit
import CoreImage

/// High-frequency Metal viewfinder backed by the shared `CIContext` from `FilmPipeline`.
/// Receives live `CIImage` frames directly on the background queue with zero SwiftUI diff overhead.
public struct MetalPreviewView: UIViewRepresentable {
    let cameraEngine: CameraEngine

    public func makeCoordinator() -> Coordinator {
        Coordinator(pipeline: cameraEngine.pipeline)
    }

    public func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView(frame: .zero, device: cameraEngine.pipeline.device)
        mtkView.framebufferOnly = false
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = false
        mtkView.backgroundColor = .black
        mtkView.contentMode = .scaleAspectFill
        mtkView.clearColor = MTLClearColorMake(0, 0, 0, 1)

        context.coordinator.mtkView = mtkView
        cameraEngine.onPreviewImage = { [weak coordinator = context.coordinator] image in
            coordinator?.render(image)
        }
        return mtkView
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {
        // Live frames are pushed imperatively via `cameraEngine.onPreviewImage`.
    }

    public static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        coordinator.mtkView = nil
    }

    public final class Coordinator {
        weak var mtkView: MTKView?
        private let pipeline: FilmPipeline
        private let drawLock = NSLock()
        private var isDrawing = false

        init(pipeline: FilmPipeline) {
            self.pipeline = pipeline
        }

        func render(_ image: CIImage) {
            drawLock.lock()
            if isDrawing {
                drawLock.unlock()
                return
            }
            isDrawing = true
            drawLock.unlock()

            defer {
                drawLock.lock()
                isDrawing = false
                drawLock.unlock()
            }

            guard let mtkView,
                  let commandQueue = pipeline.commandQueue,
                  let drawable = mtkView.currentDrawable,
                  let commandBuffer = commandQueue.makeCommandBuffer() else {
                return
            }

            let drawableSize = mtkView.drawableSize
            guard drawableSize.width > 1, drawableSize.height > 1 else { return }

            let srcExtent = image.extent
            guard srcExtent.width > 1, srcExtent.height > 1 else { return }

            // Aspect-fill scaling into the 4:3 viewfinder drawable.
            let scaleX = drawableSize.width / srcExtent.width
            let scaleY = drawableSize.height / srcExtent.height
            let scale = max(scaleX, scaleY)

            let scaledWidth = srcExtent.width * scale
            let scaledHeight = srcExtent.height * scale
            let offsetX = (drawableSize.width - scaledWidth) * 0.5
            let offsetY = (drawableSize.height - scaledHeight) * 0.5

            let transform = CGAffineTransform(translationX: -srcExtent.origin.x, y: -srcExtent.origin.y)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: offsetX, y: offsetY)

            let scaledImage = image
                .transformed(by: transform)
                .cropped(to: CGRect(origin: .zero, size: drawableSize))

            let destination = CIRenderDestination(
                width: Int(drawableSize.width),
                height: Int(drawableSize.height),
                pixelFormat: mtkView.colorPixelFormat,
                commandBuffer: commandBuffer,
                mtlTextureProvider: { () -> MTLTexture in
                    drawable.texture
                }
            )
            destination.isFlipped = false

            do {
                try pipeline.ciContext.startTask(toRender: scaledImage, to: destination)
                commandBuffer.present(drawable)
                commandBuffer.commit()
            } catch {
                // Skip single frame on transient GPU error.
            }
        }
    }
}
