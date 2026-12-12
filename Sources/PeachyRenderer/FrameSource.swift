import PeachyCore

/// Where the renderer gets one frame's commands.
///
/// A core that hands back commands (a pure Metal backend) implements this. A
/// core that draws into the layer on its own thread does not: the surface then
/// shows the test frame instead, because there is nothing to encode.
@MainActor
public protocol FrameSource: AnyObject {
    var isRunning: Bool { get }
    func nextFrame() throws -> [GPUCommand]
}
