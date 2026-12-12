import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum CoreLoadError: Error, LocalizedError, Equatable {
    case libraryNotFound(String)
    case missingSymbol(String)
    case startFailed(String)

    public var errorDescription: String? {
        switch self {
        case .libraryNotFound(let name):
            "The core library \(name) is not in the app bundle."
        case .missingSymbol(let name):
            "The core library does not export \(name). Is it the build that matches this app?"
        case .startFailed(let reason):
            "The core did not start: \(reason)"
        }
    }
}

/// A symbol lookup a core is built from. Production code looks symbols up in a
/// shared library; a test supplies closures instead, so the adapter can be
/// checked without a device or a .NET runtime.
public struct NativeFunctionTable {
    public typealias Lookup = (String) -> UnsafeMutableRawPointer?

    private let lookup: Lookup

    public init(lookup: @escaping Lookup) {
        self.lookup = lookup
    }

    public func pointer(_ name: String) -> UnsafeMutableRawPointer? {
        lookup(name)
    }

    /// A table over a loaded library.
    public static func library(_ library: NativeLibrary) -> NativeFunctionTable {
        NativeFunctionTable { name in library.symbol(name) }
    }
}

/// A shared library opened at run time.
///
/// PeachyEmu does not link a core at build time: MeloNX publishes a .NET
/// framework and lichii a C++ one, each built on its own schedule. Loading it by
/// name keeps the app buildable with no core present, and turns a missing core
/// into a message instead of a link error.
public final class NativeLibrary {
    public let path: String
    private var handle: UnsafeMutableRawPointer?

    /// Opens one library. Returns nil when the file cannot be opened.
    public init?(path: String) {
        self.path = path

        #if canImport(Darwin) || canImport(Glibc)
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            return nil
        }
        self.handle = handle
        #else
        return nil
        #endif
    }

    /// Tries each candidate path and keeps the first that opens.
    public static func firstAvailable(candidates: [String]) -> NativeLibrary? {
        for candidate in candidates {
            if let library = NativeLibrary(path: candidate) {
                return library
            }
        }
        return nil
    }

    public func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        #if canImport(Darwin) || canImport(Glibc)
        guard let handle else { return nil }
        return dlsym(handle, name)
        #else
        return nil
        #endif
    }

    public func close() {
        #if canImport(Darwin) || canImport(Glibc)
        if let handle { dlclose(handle) }
        #endif
        handle = nil
    }

    deinit {
        close()
    }
}

/// The usual places a core framework can sit inside an iOS app bundle.
public enum CoreLibrarySearch {
    public static func paths(frameworkName: String, executable: String? = nil) -> [String] {
        let binary = executable ?? frameworkName
        return [
            "@rpath/\(frameworkName).framework/\(binary)",
            "@rpath/\(frameworkName).framework/\(frameworkName)",
            "@rpath/lib\(frameworkName).dylib",
            "@loader_path/\(frameworkName).framework/\(binary)",
        ]
    }

    /// A core the player put in the app's own folder, through the Files app.
    /// This is how a framework built on a Mac reaches a phone without a rebuild:
    /// drop `PeachyMeloNX.framework` into `Documents/Cores/`.
    public static func documentsPaths(frameworkName: String, executable: String? = nil) -> [String] {
        let binary = executable ?? frameworkName
        let documentDirectories = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
        guard let documents = documentDirectories.first else { return [] }

        let cores = documents.appendingPathComponent("Cores", isDirectory: true)
        return [
            cores.appendingPathComponent("\(frameworkName).framework/\(binary)").path,
            cores.appendingPathComponent("\(frameworkName).framework/\(frameworkName)").path,
            cores.appendingPathComponent("lib\(frameworkName).dylib").path,
        ]
    }

    /// Bundle first, then the player's own folder. A framework in the app wins,
    /// because that one was signed with the app.
    public static func allPaths(frameworkName: String, executable: String? = nil) -> [String] {
        paths(frameworkName: frameworkName, executable: executable)
            + documentsPaths(frameworkName: frameworkName, executable: executable)
    }
}

/// Reads a C string the core wrote into a buffer, for an error message.
public func stringFromBuffer(_ buffer: inout [CChar]) -> String {
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
}
