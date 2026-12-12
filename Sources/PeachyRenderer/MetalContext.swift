import Foundation
import Metal

public enum RendererError: Error, LocalizedError {
    case noDevice
    case noCommandQueue
    case shaderCompilation(String)
    case pipelineCreation(String)

    public var errorDescription: String? {
        switch self {
        case .noDevice:
            "This device has no Metal device."
        case .noCommandQueue:
            "Metal did not make a command queue."
        case .shaderCompilation(let message):
            "The Metal shaders did not compile: \(message)"
        case .pipelineCreation(let message):
            "The Metal pipeline did not build: \(message)"
        }
    }
}

public struct RendererConfig: Sendable {
    /// What the swapchain stores. BGRA8 is the fastest format for a CAMetalLayer.
    public var colorPixelFormat: MTLPixelFormat
    public var preferredFramesPerSecond: Int
    /// Spatial upscaling with MetalFX, when the frame is drawn below the
    /// display's native size.
    public var usesMetalFX: Bool
    public var label: String

    public init(
        colorPixelFormat: MTLPixelFormat = .bgra8Unorm,
        preferredFramesPerSecond: Int = 60,
        usesMetalFX: Bool = false,
        label: String = "Peachy Metal"
    ) {
        self.colorPixelFormat = colorPixelFormat
        self.preferredFramesPerSecond = preferredFramesPerSecond
        self.usesMetalFX = usesMetalFX
        self.label = label
    }
}

/// Everything the renderer creates once. One per app, kept alive for the life of
/// the process.
public final class MetalContext {
    public let device: MTLDevice
    public let queue: MTLCommandQueue
    public let library: MTLLibrary
    public let config: RendererConfig

    let solidPipeline: MTLRenderPipelineState
    let texturedPipeline: MTLRenderPipelineState
    let linearSampler: MTLSamplerState

    /// A18 and A17 Pro read BC textures directly, so most Switch textures need
    /// no conversion. Checked at runtime, because older devices do not.
    public let supportsBCTextureCompression: Bool

    public init(config: RendererConfig = RendererConfig()) throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RendererError.noDevice
        }
        guard let queue = device.makeCommandQueue() else {
            throw RendererError.noCommandQueue
        }

        self.device = device
        self.queue = queue
        self.config = config
        self.supportsBCTextureCompression = device.supportsBCTextureCompression

        do {
            self.library = try device.makeLibrary(source: ShaderSource.metal, options: nil)
        } catch {
            throw RendererError.shaderCompilation("\(error)")
        }

        self.solidPipeline = try Self.makePipeline(
            device: device,
            library: library,
            vertex: ShaderSource.vertexFunction,
            fragment: ShaderSource.solidFragmentFunction,
            pixelFormat: config.colorPixelFormat
        )
        self.texturedPipeline = try Self.makePipeline(
            device: device,
            library: library,
            vertex: ShaderSource.vertexFunction,
            fragment: ShaderSource.texturedFragmentFunction,
            pixelFormat: config.colorPixelFormat
        )

        let sampler = MTLSamplerDescriptor()
        sampler.minFilter = .linear
        sampler.magFilter = .linear
        sampler.sAddressMode = .clampToEdge
        sampler.tAddressMode = .clampToEdge
        sampler.label = "Peachy linear sampler"
        guard let linearSampler = device.makeSamplerState(descriptor: sampler) else {
            throw RendererError.pipelineCreation("sampler")
        }
        self.linearSampler = linearSampler

        queue.label = config.label
    }

    private static func makePipeline(
        device: MTLDevice,
        library: MTLLibrary,
        vertex: String,
        fragment: String,
        pixelFormat: MTLPixelFormat
    ) throws -> MTLRenderPipelineState {
        guard let vertexFunction = library.makeFunction(name: vertex) else {
            throw RendererError.pipelineCreation("missing vertex function \(vertex)")
        }
        guard let fragmentFunction = library.makeFunction(name: fragment) else {
            throw RendererError.pipelineCreation("missing fragment function \(fragment)")
        }

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "\(vertex)/\(fragment)"
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction

        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = pixelFormat
        attachment.isBlendingEnabled = true
        attachment.rgbBlendOperation = .add
        attachment.alphaBlendOperation = .add
        attachment.sourceRGBBlendFactor = .sourceAlpha
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw RendererError.pipelineCreation("\(error)")
        }
    }
}

/// Handles the core hands to the renderer. A core owns guest memory and uploads
/// it; the renderer only looks buffers and textures up by id.
public final class ResourceTable {
    private var buffers: [UInt64: MTLBuffer] = [:]
    private var textures: [UInt64: MTLTexture] = [:]

    public init() {}

    public func set(_ buffer: MTLBuffer, for id: UInt64) {
        buffers[id] = buffer
    }

    public func set(_ texture: MTLTexture, for id: UInt64) {
        textures[id] = texture
    }

    public func buffer(_ id: UInt64) -> MTLBuffer? { buffers[id] }
    public func texture(_ id: UInt64) -> MTLTexture? { textures[id] }

    public func removeAll() {
        buffers.removeAll()
        textures.removeAll()
    }
}
