import AppKit
import CoreAudio
import Foundation

/// One audio-capable process as seen by the Core Audio HAL.
public struct AudioProcess {
    /// The HAL object id — this is what `CATapDescription` wants, NOT the Unix pid.
    public let objectID: AudioObjectID
    public let pid: pid_t
    public let bundleID: String?
    public let name: String
    public let isRunningOutput: Bool

    /// Friendly display name, resolved via NSRunningApplication when possible,
    /// falling back to the bundle id or a "pid N" label.
    static func displayName(pid: pid_t, bundleID: String?) -> String {
        if pid > 0, let app = NSRunningApplication(processIdentifier: pid),
           let localized = app.localizedName, !localized.isEmpty {
            return localized
        }
        if let bundleID, !bundleID.isEmpty {
            return bundleID
        }
        return "pid \(pid)"
    }
}

public enum AudioProcesses {
    /// Every process the HAL knows about that is currently producing output audio.
    ///
    /// Note: the prompt suggested `kAudioProcessPropertyIsRunningInput`, but that
    /// flags processes *recording* (mic) input. For "what is currently *playing*"
    /// the correct selector is `kAudioProcessPropertyIsRunningOutput`, which is
    /// what we filter on. (Changed deliberately — see README.)
    public static func all(onlyProducingAudio: Bool) -> [AudioProcess] {
        let ids = CA.objectList(systemObject, kAudioHardwarePropertyProcessObjectList)
        var result: [AudioProcess] = []
        for id in ids {
            let pid: pid_t = CA.value(id, kAudioProcessPropertyPID, default: -1) ?? -1
            let bundleID = CA.string(id, kAudioProcessPropertyBundleID)
            let runningOutput: UInt32 = CA.value(id, kAudioProcessPropertyIsRunningOutput, default: 0) ?? 0
            let isOutput = runningOutput != 0

            if onlyProducingAudio && !isOutput { continue }

            let name = AudioProcess.displayName(pid: pid, bundleID: bundleID)
            result.append(AudioProcess(objectID: id,
                                       pid: pid,
                                       bundleID: bundleID,
                                       name: name,
                                       isRunningOutput: isOutput))
        }
        return result
    }

    /// Print processes currently producing audio, with pids, for `--list-apps`.
    public static func printList() {
        let procs = all(onlyProducingAudio: true)
        if procs.isEmpty {
            print("No processes are currently producing audio.")
            print("Start playing something (music, a video, a browser tab) and try again.")
            return
        }
        func pad(_ s: String, _ width: Int) -> String {
            s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
        }
        print("Processes currently producing audio:")
        print("  " + pad("PID", 8) + pad("NAME", 32) + "BUNDLE ID")
        for p in procs.sorted(by: { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) {
            let pidStr = p.pid > 0 ? String(p.pid) : "?"
            let name = String(p.name.prefix(30))
            print("  " + pad(pidStr, 8) + pad(name, 32) + (p.bundleID ?? "-"))
        }
    }

    /// Resolve an `--app` query to a set of HAL process object ids to tap.
    ///
    /// Matches case-insensitively on display name or bundle id. Candidates are
    /// grouped by bundle id: if every match belongs to the same app (possibly
    /// several helper processes), that's unambiguous and we tap them together.
    /// If matches span more than one distinct app, we return `.ambiguous`.
    public enum Resolution {
        case matched(objectIDs: [AudioObjectID], label: String)
        case none
        case ambiguous([AudioProcess])
    }

    public static func resolve(query: String) -> Resolution {
        let procs = all(onlyProducingAudio: false)
        let needle = query.lowercased()
        let matches = procs.filter { p in
            if p.name.lowercased().contains(needle) { return true }
            if let b = p.bundleID?.lowercased(), b.contains(needle) { return true }
            return false
        }
        if matches.isEmpty { return .none }

        // Group by a stable app identity (bundle id if present, else name).
        let groups = Dictionary(grouping: matches) { $0.bundleID ?? $0.name }
        if groups.count == 1 {
            let group = matches
            let label = group.first?.name ?? query
            return .matched(objectIDs: group.map { $0.objectID }, label: label)
        }
        return .ambiguous(matches)
    }
}
