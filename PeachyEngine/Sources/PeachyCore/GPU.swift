import Foundation

/// The seam between an emulator core and the Metal renderer.
///
/// A core does not touch Metal. It turns the guest's graphics commands (NVN,
/// Vulkan or OpenGL, whatever the game speaks) into this small command stream,
/// and the renderer turns that into Metal encoders. Keeping the boundary this
/// narrow is what lets PeachyEmu have one renderer for both consoles.
public enum GPUCommand: Sendable {
    case beginPass(GPURenderPass)
    case setPipeline(UInt64)
    case bindVertexBuffer(resource: UInt64, index: Int)
    /// A vertex buffer that starts at a byte offset, for a sub-allocation.
    case bindVertexBufferRange(resource: UInt64, index: Int, offset: Int)
    case bindIndexBuffer(resource: UInt64)
    /// Wide 32-bit indices. The default is 16-bit, as NVN's most common case.
    case bindIndexBufferType(is16Bit: Bool)
    case bindTexture(resource: UInt64, index: Int)
    /// Binds the renderer's linear sampler to a fragment slot.
    case bindFragmentSampler(index: Int)
    case drawIndexed(indexCount: Int, firstIndex: Int, baseVertex: Int, instanceCount: Int)
    case draw(vertexCount: Int, firstVertex: Int, instanceCount: Int)
    case endPass
    case present
}

public struct GPURenderPass: Sendable {
    public enum LoadAction: Sendable {
        case clear
        case load
    }

    public var width: Int
    public var height: Int
    public var loadAction: LoadAction
    public var clearColor: GPUColor

    public init(
        width: Int,
        height: Int,
        loadAction: LoadAction = .clear,
        clearColor: GPUColor = GPUColor(r: 0, g: 0, b: 0, a: 1)
    ) {
        self.width = width
        self.height = height
        self.loadAction = loadAction
        self.clearColor = clearColor
    }
}

public struct GPUColor: Sendable, Hashable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }
}

/// What one emulated frame produced.
public struct FrameResult: Sendable {
    public var commands: [GPUCommand]
    public var frameIndex: UInt64
    public var audioSampleFrames: Int

    public init(commands: [GPUCommand], frameIndex: UInt64, audioSampleFrames: Int = 0) {
        self.commands = commands
        self.frameIndex = frameIndex
        self.audioSampleFrames = audioSampleFrames
    }
}
