import CoreAudio
import Foundation

/// Thin helpers over the AudioObject property API so the rest of the code
/// isn't drowning in `AudioObjectPropertyAddress` boilerplate.
enum CA {
    /// Format an OSStatus as both its numeric value and, when printable, its
    /// four-char-code spelling (Core Audio loves 4CC error codes).
    static func describe(_ status: OSStatus) -> String {
        let code = UInt32(bitPattern: status)
        let chars = [
            UInt8((code >> 24) & 0xff),
            UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff),
            UInt8(code & 0xff)
        ]
        if chars.allSatisfy({ $0 >= 32 && $0 < 127 }) {
            let fourCC = String(bytes: chars, encoding: .ascii) ?? ""
            return "\(status) ('\(fourCC)')"
        }
        return "\(status)"
    }

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    /// Read a fixed-size scalar property (pid_t, UInt32, AudioObjectID, ASBD...).
    static func value<T>(_ object: AudioObjectID,
                         _ selector: AudioObjectPropertySelector,
                         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                         default def: T) -> T? {
        var addr = address(selector, scope)
        guard AudioObjectHasProperty(object, &addr) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        var out = def
        let status = withUnsafeMutablePointer(to: &out) {
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
        }
        return status == noErr ? out : nil
    }

    /// Read a CFString property (bundle id, device UID...).
    static func string(_ object: AudioObjectID,
                       _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> String? {
        var addr = address(selector, scope)
        guard AudioObjectHasProperty(object, &addr) else { return nil }
        var size = UInt32(MemoryLayout<CFString?>.size)
        var cf: CFString? = nil
        let status = withUnsafeMutablePointer(to: &cf) {
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let cf else { return nil }
        return cf as String
    }

    /// Read a variable-length array of AudioObjectIDs (e.g. the process list).
    static func objectList(_ object: AudioObjectID,
                           _ selector: AudioObjectPropertySelector,
                           _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> [AudioObjectID] {
        var addr = address(selector, scope)
        guard AudioObjectHasProperty(object, &addr) else { return [] }
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.stride
        var buffer = [AudioObjectID](repeating: 0, count: count)
        let status = buffer.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? buffer : []
    }
}

let systemObject = AudioObjectID(kAudioObjectSystemObject)
