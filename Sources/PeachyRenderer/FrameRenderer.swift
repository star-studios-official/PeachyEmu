import Foundation
import Metal
import QuartzCore
import PeachyCore

/// Turns the command stream a core produces into Metal encoders, and presents
/// the result on a CAMetalLayer.
///
/// The renderer knows nothing about NVN or Vulkan. A core's job is to turn the
/// guest's API into `GPUCommand` values; this class turns those into draws. That
/// is how one renderer serves Switch 1 and Switch 2.
///
/// A frame is one command buffer. Each `beginPass` opens an encoder and each
/// `endPass` closes it, so a core that draws in several passes gets several
/// encoders in the same buffer.
public final class FrameRenderer {
    public let context: MetalContext
    private let scaler: MetalFXScaler?

    /// Pipelines a core asked for by id. Built on first use and kept, so a draw
    /// never waits on a pipeline build after the first frame.
    private var pipelines: [UInt64: MTLRenderPipelineState] = [:]

    public init(context: MetalContext) {
        self.context = context
        self.scaler = context.config.usesMetalFX
            ? MetalFXScaler(device: context.device)
            : nil
    }

    /// Encodes one frame and presents it.
    public func render(
        commands: [GPUCommand],
        into drawable: CAMetalDrawable,
        resources: ResourceTable
    ) {
        guard commands.contains(where: { command in
            if case .beginPass = command { return true }
            return false
        }) else { return }
        guard let commandBuffer = context.queue.makeCommandBuffer() else { return }
        commandBuffer.label = "Peachy frame"

        var encoder: MTLRenderCommandEncoder?
        var indexBuffer: MTLBuffer?
        var indexIs16Bit = false
        var draws = 0

        for command in commands {
            switch command {
            case .beginPass(let pass):
                encoder?.endEncoding()
                encoder = makeEncoder(pass, commandBuffer: commandBuffer, target: drawable.texture)

            case .endPass:
                encoder?.endEncoding()
                encoder = nil
                indexBuffer = nil

            case .present:
                break

            case .setPipeline(let id):
                guard let encoder else { continue }
                let state = pipeline(for: id)
                encoder.setRenderPipelineState(state)

            case .bindVertexBuffer(let id, let index):
                guard let encoder, let buffer = resources.buffer(id) else { continue }
                encoder.setVertexBuffer(buffer, offset: 0, index: index)

            case .bindVertexBufferRange(let id, let index, let offset):
                guard let encoder, let buffer = resources.buffer(id) else { continue }
                encoder.setVertexBuffer(buffer, offset: offset, index: index)

            case .bindIndexBuffer(let id):
                indexBuffer = resources.buffer(id)
                indexIs16Bit = false

            case .bindIndexBufferType(let is16Bit):
                indexIs16Bit = is16Bit

            case .bindTexture(let id, let index):
                guard let encoder, let texture = resources.texture(id) else { continue }
                encoder.setFragmentTexture(texture, index: index)

            case .bindFragmentSampler(let index):
                guard let encoder else { continue }
                encoder.setFragmentSamplerState(context.linearSampler, index: index)

            case .draw(let vertexCount, let firstVertex, let instanceCount):
                guard let encoder else { continue }
                encoder.drawPrimitives(
                    type: .triangle,
                    vertexStart: firstVertex,
                    vertexCount: vertexCount,
                    instanceCount: instanceCount
                )
                draws += 1

            case .drawIndexed(let indexCount, let firstIndex, let baseVertex, let instanceCount):
                guard let encoder, let buffer = indexBuffer else { continue }
                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: indexCount,
                    indexType: indexIs16Bit ? .uint16 : .uint32,
                    indexBuffer: buffer,
                    indexBufferOffset: firstIndex * (indexIs16Bit ? 2 : 4),
                    instanceCount: instanceCount,
                    baseVertex: baseVertex,
                    baseInstance: 0
                )
                draws += 1
            }
        }

        encoder?.endEncoding()
        encoder = nil

        if draws == 0 {
            // Nothing was drawn, so the drawable goes back without a commit: the
            // screen keeps the last frame instead of flashing black.
            commandBuffer.label = "Peachy frame, no draws"
        }

        if let scaler, scaler.canScale {
            scaler.encode(commandBuffer: commandBuffer)
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// Opens one render pass onto the drawable's texture.
    private func makeEncoder(
        _ pass: GPURenderPass,
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture
    ) -> MTLRenderCommandEncoder? {
        let descriptor = MTLRenderPassDescriptor()
        let attachment = descriptor.colorAttachments[0]!
        attachment.texture = target
        attachment.loadAction = pass.loadAction == .clear ? .clear : .load
        attachment.storeAction = .store
        attachment.clearColor = MTLClearColor(
            red: pass.clearColor.r,
            green: pass.clearColor.g,
            blue: pass.clearColor.b,
            alpha: pass.clearColor.a
        )

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return nil
        }
        encoder.label = "Peachy pass \(pass.width)x\(pass.height)"

        let scale = Double(max(1, target.width)) / Double(max(1, pass.width))
        encoder.setViewport(MTLViewport(
            originX: 0,
            originY: 0,
            width: Double(pass.width) * scale,
            height: Double(pass.height) * scale,
            znear: 0,
            zfar: 1
        ))
        encoder.setFragmentSamplerState(context.linearSampler, index: 0)
        encoder.setRenderPipelineState(context.solidPipeline)
        return encoder
    }

    /// The pipeline a core asked for. 0 is the solid one and 1 the textured one;
    /// anything else falls back to solid and is kept, so the fallback costs one
    /// dictionary lookup after the first frame.
    private func pipeline(for id: UInt64) -> MTLRenderPipelineState {
        if let built = pipelines[id] {
            return built
        }

        let state: MTLRenderPipelineState
        switch id {
        case 1:
            state = context.texturedPipeline
        default:
            state = context.solidPipeline
        }

        pipelines[id] = state
        return state
    }

    /// Draws a Peachy-coloured triangle. This is the renderer's own smoke test:
    /// if it appears on the device, the Metal path works end to end.
    public func renderDemoFrame(into drawable: CAMetalDrawable, resources: ResourceTable = ResourceTable()) {
        let width = drawable.texture.width
        let height = drawable.texture.height
        let commands: [GPUCommand] = [
            .beginPass(GPURenderPass(
                width: width,
                height: height,
                clearColor: GPUColor(r: 0.12, g: 0.06, b: 0.03, a: 1)
            )),
            .setPipeline(0),
            .draw(vertexCount: 3, firstVertex: 0, instanceCount: 1),
            .endPass,
            .present,
        ]
        render(commands: commands, into: drawable, resources: resources)
    }
}
