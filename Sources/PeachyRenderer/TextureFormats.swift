import Foundation
import Metal

/// The texture formats a Switch game asks for, mapped to Metal.
///
/// NVN and Vulkan name their formats by number. The table below covers the ones
/// retail games use most. A format missing from it is a bring-up task, not a
/// silent fallback: `MetalTextureFormat.forGuest(_:)` returns nil so the caller
/// can say which format is missing.
public enum MetalTextureFormat {
    /// Common NVN texture formats. The raw values are NVNformat enum values.
    public static func forGuest(_ nvn: UInt32) -> MTLPixelFormat? {
        switch nvn {
        case 0x0000_0000: .invalid // NVN_FORMAT_NONE
        case 0x0000_0001: .r8Unorm
        case 0x0000_0003: .r8Uint
        case 0x0000_000C: .rg8Unorm
        case 0x0000_0012: .rgba8Unorm
        case 0x0000_0013: .rgba8Unorm_srgb
        case 0x0000_0018: .rgba8Uint
        case 0x0000_001F: .bgra8Unorm
        case 0x0000_0034: .rgba16Float
        case 0x0000_0035: .rgba16Float
        case 0x0000_003B: .rgba32Float
        case 0x0000_0040: .r16Float
        case 0x0000_0047: .depth32Float
        case 0x0000_004C: .depth32Float_stencil8
        // BC formats, for the compressed textures most games ship.
        case 0x0000_0060: .bc1_rgba
        case 0x0000_0061: .bc1_rgba_srgb
        case 0x0000_0062: .bc2_rgba
        case 0x0000_0063: .bc2_rgba_srgb
        case 0x0000_0064: .bc3_rgba
        case 0x0000_0065: .bc3_rgba_srgb
        case 0x0000_006A: .bc4_rUnorm
        case 0x0000_006C: .bc5_rgUnorm
        case 0x0000_006E: .bc6H_rgbFloat
        case 0x0000_006F: .bc7_rgbaUnorm
        case 0x0000_0070: .bc7_rgbaUnorm_srgb
        default: nil
        }
    }

    /// Reported by the app's diagnostics screen so a player can tell a
    /// missing-format bug from a driver bug.
    public static var supportedCount: Int { 24 }
}

#if canImport(MetalFX)
import MetalFX

/// Spatial upscaling on the GPU, in Metal. This is the part that replaces the
/// Vulkan upscalers a MoltenVK build would carry: the guest renders below the
/// display size and MetalFX enlarges the frame.
public final class MetalFXScaler {
    private let device: MTLDevice
    private var scaler: MTLFXSpatialScaler?
    private var builtInputSize: CGSize = .zero
    private var builtOutputSize: CGSize = .zero

    public private(set) var inputTexture: MTLTexture?
    public private(set) var outputTexture: MTLTexture?

    public init(device: MTLDevice) {
        self.device = device
    }

    public var canScale: Bool { scaler != nil }

    /// Builds the scaler for a frame size. Called again when the size changes.
    public func prepare(input: CGSize, output: CGSize, pixelFormat: MTLPixelFormat) {
        guard input.width > 0, input.height > 0, output.width > 0, output.height > 0 else { return }
        guard input != builtInputSize || output != builtOutputSize else { return }

        let descriptor = MTLFXSpatialScalerDescriptor()
        descriptor.inputWidth = Int(input.width)
        descriptor.inputHeight = Int(input.height)
        descriptor.outputWidth = Int(output.width)
        descriptor.outputHeight = Int(output.height)
        descriptor.colorTextureFormat = pixelFormat
        descriptor.outputTextureFormat = pixelFormat
        descriptor.colorProcessingMode = .perceptual

        guard let scaler = descriptor.makeSpatialScaler(device: device) else {
            self.scaler = nil
            return
        }
        self.scaler = scaler
        self.builtInputSize = input
        self.builtOutputSize = output
    }

    public func encode(commandBuffer: MTLCommandBuffer) {
        guard let scaler, let input = inputTexture, let output = outputTexture else { return }
        scaler.colorTexture = input
        scaler.outputTexture = output
        scaler.encode(commandBuffer: commandBuffer)
    }
}
#endif
