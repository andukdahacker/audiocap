import Foundation

public enum AudioCapError: Error, CustomStringConvertible {
    case setup(String)
    case runtime(String)
    case permission(String)

    public var description: String {
        switch self {
        case .setup(let m): return m
        case .runtime(let m): return m
        case .permission(let m): return m
        }
    }
}

/// Write a line to stderr (used for the live meter and diagnostics so they
/// don't pollute stdout, which is reserved for --list-apps output).
public func eprint(_ s: String, terminator: String = "\n") {
    FileHandle.standardError.write(Data((s + terminator).utf8))
}
