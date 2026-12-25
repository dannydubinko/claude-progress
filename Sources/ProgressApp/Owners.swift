import Foundation
import ProgressCore

/// Which Claude session started a job: walk up from the job's process until a session's own process is found.
/// Read only. A job started outside Claude Code, or by a session without the hooks, has no owner.
enum Owners {
    /// job id -> the id of that session's Claude job
    static func find(_ jobs: [Job], parents: [Int32: Int32]) -> [String: String] {
        var sessions: [Int32: Job] = [:]   // one process can report several sessions (after /clear): the newest counts
        for j in jobs where j.kind == .claude && j.pid > 0 && (sessions[j.pid]?.updated ?? 0) < j.updated { sessions[j.pid] = j }
        var out: [String: String] = [:]
        for j in jobs where j.kind != .claude && j.pid > 0 {
            var p = j.pid
            for _ in 0..<30 {
                if let s = sessions[p] { out[j.id] = s.id; break }
                guard let up = parents[p], up > 1 else { break }
                p = up
            }
        }
        return out
    }
}
