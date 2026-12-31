import CoreImage
import GlancerCore
import Metal
import QuartzCore

/// Draws filtered camera frames with the graphics chip. The camera's own preview can't be filtered, so this covers it.
final class FilterScreen {
    let layer = CAMetalLayer()
    private let commands: MTLCommandQueue?
    private let context: CIContext
    private let colors = CGColorSpace(name: CGColorSpace.displayP3)!

    init() {
        let device = MTLCreateSystemDefaultDevice()
        commands = device?.makeCommandQueue()
        context = commands.map { CIContext(mtlCommandQueue: $0, options: [.cacheIntermediates: false]) } ?? CIContext()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = false // Core Image writes into it
        layer.colorspace = colors
        layer.isOpaque = true
        layer.zPosition = 0.5 // above the live picture, below a frozen one
    }

    /// Call from one queue only. Returns false if the picture couldn't be drawn.
    func draw(_ picture: CIImage) -> Bool {
        let size = picture.extent.size
        if layer.drawableSize != size { layer.drawableSize = size }
        guard let buffer = commands?.makeCommandBuffer(), let drawable = layer.nextDrawable() else { return false }
        let target = CIRenderDestination(width: Int(size.width), height: Int(size.height), pixelFormat: layer.pixelFormat, commandBuffer: buffer) { drawable.texture }
        target.isFlipped = true // textures start at the top, Core Image at the bottom
        target.colorSpace = colors
        guard (try? context.startTask(toRender: picture, from: picture.extent, to: target, at: .zero)) != nil else { return false }
        buffer.present(drawable)
        buffer.commit()
        return true
    }
}
