import Foundation
import Darwin

/// Whether this process may make memory executable.
///
/// An emulator that translates guest ARM64 code at run time needs a page that
/// is writable and then executable. iOS refuses that unless the process carries
/// the JIT entitlement **and** a debugger attached it. So this check is the
/// difference between "the game will run" and "the game will stop at once".
///
/// The check maps one page, asks the kernel to make it executable, and reads the
/// answer. It changes nothing else and is safe to run at any time.
enum JITStatus: Equatable {
    /// Writable code memory was accepted: translation can work.
    case available
    /// The mapping was refused. The app needs a debugger, or a JIT-less path.
    case needsDebugger
    /// Something else failed, with the reason.
    case failed(String)

    var title: String {
        switch self {
        case .available: "JIT available"
        case .needsDebugger: "JIT blocked"
        case .failed: "JIT unknown"
        }
    }

    var detail: String {
        switch self {
        case .available:
            "This build can make memory executable, so a translating core can run."
        case .needsDebugger:
            "iOS refused executable memory. Start the app with a JIT launcher or a "
                + "debugger attached, or let the core run guest code through the hypervisor."
        case .failed(let reason):
            "The check did not finish: \(reason)."
        }
    }

    var canTranslate: Bool { self == .available }
}

enum JIT {
    /// One page, mapped read-write, asked to become executable, then freed.
    static func probe() -> JITStatus {
        let pageSize = Int(getpagesize())

        guard let memory = mmap(
            nil,
            pageSize,
            PROT_READ | PROT_WRITE,
            MAP_PRIVATE | MAP_ANONYMOUS,
            -1,
            0
        ), memory != MAP_FAILED else {
            return .failed("mmap")
        }

        defer { munmap(memory, pageSize) }

        // Write one instruction word first, as a translator would.
        memory.storeBytes(of: UInt32(0xD503201F), as: UInt32.self) // nop

        if mprotect(memory, pageSize, PROT_READ | PROT_EXEC) != 0 {
            return .needsDebugger
        }

        return .available
    }

    /// The status, cached: the answer cannot change while the app runs.
    private static var cached: JITStatus?

    static func status(recheck: Bool = false) -> JITStatus {
        if !recheck, let cached { return cached }
        let result = probe()
        cached = result
        return result
    }
}
