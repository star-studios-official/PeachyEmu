#if canImport(UIKit)
import UIKit
import Metal

/// A UIView whose backing layer is a CAMetalLayer, driven by a display link.
///
/// The game's picture is drawn into the layer directly, with no view hierarchy
/// in the way and no Vulkan layer underneath.
public final class MetalSurfaceView: UIView {
    public override class var layerClass: AnyClass { CAMetalLayer.self }

    public var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    private var context: MetalContext?
    private var renderer: FrameRenderer?
    private var displayLink: CADisplayLink?

    public let resources = ResourceTable()

    /// Where frames come from. Set it when a core is running; without one the
    /// surface shows the test frame.
    public var frameSource: (any FrameSource)?

    /// The CAMetalLayer as a pointer, for a core that draws into it itself.
    public var layerPointer: UInt {
        UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque())
    }

    /// The size the drawable is now, in pixels.
    public var drawableSize: (width: Int, height: Int) {
        (Int(metalLayer.drawableSize.width), Int(metalLayer.drawableSize.height))
    }

    /// The last error, for the UI to show. Nil when the last configure worked.
    public private(set) var configurationError: Error?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
        isOpaque = true
    }

    /// Builds the Metal objects. Safe to call more than once.
    public func configure(config: RendererConfig = RendererConfig()) {
        guard context == nil else { return }
        do {
            let context = try MetalContext(config: config)
            metalLayer.device = context.device
            metalLayer.pixelFormat = config.colorPixelFormat
            metalLayer.framebufferOnly = true
            metalLayer.allowsNextDrawableTimeout = true
            metalLayer.contentsScale = contentScaleFactor
            self.context = context
            self.renderer = FrameRenderer(context: context)
            configurationError = nil
        } catch {
            configurationError = error
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let scale = contentScaleFactor
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(
            width: max(1, bounds.width * scale),
            height: max(1, bounds.height * scale)
        )
    }

    /// Starts presenting. The demo frame proves the Metal path on a device.
    public func start() {
        guard displayLink == nil else { return }
        if context == nil { configure() }
        guard context != nil else { return }

        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    public func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func step() {
        renderFrame()
    }

    /// Draws one frame: the core's commands when a core is running, the demo
    /// triangle otherwise.
    public func renderFrame() {
        guard let renderer, let drawable = metalLayer.nextDrawable() else { return }

        if let source = frameSource, source.isRunning,
           let commands = try? source.nextFrame(), !commands.isEmpty {
            renderer.render(commands: commands, into: drawable, resources: resources)
            return
        }

        renderer.renderDemoFrame(into: drawable, resources: resources)
    }

    deinit {
        stop()
    }
}
#endif
