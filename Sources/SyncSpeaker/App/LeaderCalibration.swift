import Foundation

extension LeaderNode {
    /// Lines up every speaker with the leader's own, one after another, by playing chirps and listening for them.
    func calibrateSync() async {
        let started = lock.withLock { () -> Bool in
            guard !calibrating else { return false }
            calibrating = true // mutes the music on every speaker
            calibration = .init(status: "running", message: "Listening for chirps…")
            return true
        }
        guard started else { return }
        let result = await calibrateAll()
        lock.withLock {
            calibration = result
            calibrating = false
        }
    }

    private func calibrateAll() async -> UIState.Calibration {
        let members = presentMembers
        guard let reference = members.first(where: { $0.host === local && $0.output == OutputPlan.main }), members.count > 1 else {
            return .init(status: "failed", message: "Connect another speaker first")
        }
        // A device's added outputs are measured against its main one, so that goes first.
        let others = members.filter { $0.settings.id != reference.settings.id }
            .sorted { ($0.output == OutputPlan.main ? 0 : 1, $0.settings.id) < ($1.output == OutputPlan.main ? 0 : 1, $1.settings.id) }
        var problems: [String] = []
        for (index, id) in others.map(\.settings.id).enumerated() {
            do {
                try await waitUntilInStep(id)
                lock.withLock { calibration.message = "Measuring speaker \(id.rawValue) (\(index + 1) of \(others.count))…" }
                // Looked up again, because its timing can change and it can leave while the others are measured.
                let members = presentMembers
                guard let member = members.first(where: { $0.settings.id == id }) else { throw AudioError("disconnected") }
                let main = members.first { $0.host === member.host && $0.output == OutputPlan.main }
                let late = if member.output != OutputPlan.main, let main {
                    try await measureNearby(member, against: main, microphone: main.host)
                } else {
                    try await measure(member, against: reference)
                }
                addTrim(late, to: id)
            } catch {
                problems.append("\(id.rawValue): \(error)")
            }
        }
        guard problems.isEmpty else { return .init(status: "failed", message: problems.joined(separator: "\n")) }
        return .init(status: "done", message: others.count == 1 ? "1 speaker lined up" : "\(others.count) speakers lined up")
    }

    /// What a clock that is still settling is off by would end up in the speaker's timing, and stay there.
    private func waitUntilInStep(_ id: SpeakerID) async throws {
        for _ in 0..<80 {
            guard let host = presentMembers.first(where: { $0.settings.id == id })?.host else { throw AudioError("disconnected") }
            if host === local || host.status?.clock.isSettled == true { return }
            lock.withLock { calibration.message = "Waiting for speaker \(id.rawValue) to get in step…" }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw AudioError("not in step with the leader yet, try again in a minute")
    }

    /// How late `member` plays compared with the leader's speaker. Other Macs listen too, which cancels out the distance.
    private func measure(_ member: Member, against reference: Member) async throws -> Double {
        guard member.host.kind == .mac else { return try await measureNearby(member, against: reference, microphone: local) }
        let command = try await chirp(reference, then: member)
        async let mine = local.listen(command)
        async let theirs = member.host.listen(command)
        guard let mine = await mine, let theirs = await theirs else { throw AudioError("\(member.host.name) did not report back") }
        let result = Calibration.solve(xReference: try Self.interval(mine), xOther: try Self.interval(theirs))
        guard result.distanceMeters < 30, abs(result.lateBySeconds) < 1 else {
            throw AudioError(String(format: "implausible result (%.2f m, %.1f ms), try a quieter room",
                                    result.distanceMeters, result.lateBySeconds * 1000))
        }
        if member.settings.id == .b { settings.baselineMeters = result.distanceMeters }
        return result.lateBySeconds
    }

    /// The same with a single microphone, next to `reference`. The distance is taken from the room scan if there is one.
    private func measureNearby(_ member: Member, against reference: Member, microphone: any SpeakerHost) async throws -> Double {
        let command = try await chirp(reference, then: member)
        guard let report = await microphone.listen(command) else { throw AudioError("\(microphone.name) did not report back") }
        let (from, to) = lock.withLock { (anchor(reference.settings.id), anchor(member.settings.id)) }
        let meters = from.flatMap { from in to.map { ($0 - from).length } } ?? 0
        let late = Calibration.solve(x: try Self.interval(report), extraMeters: meters)
        guard abs(late) < 1 else { throw AudioError(String(format: "implausible result (%.0f ms), try a quieter room", late * 1000)) }
        return late
    }

    /// Schedules an upward chirp on `reference` and a downward one on `other`, and returns when to listen.
    private func chirp(_ reference: Member, then other: Member) async throws -> ListenCommand {
        // Let the music fade and the last chirp die away.
        try await Task.sleep(for: .milliseconds(300))
        // Slow outputs need their audio early, so leave them time.
        let slowest = [reference, other].map { ($0.status?.playout.outputLatencyMs ?? 0) / 1000 + max(0, $0.settings.trimSeconds) }.max()!
        let start = HostClock.nowNs() + Int64((0.9 + slowest) * 1e9)
        let first = start + 300_000_000
        reference.host.play(ChirpCommand(output: reference.output, up: true, startClusterNs: first))
        other.host.play(ChirpCommand(output: other.output, up: false,
                                     startClusterNs: first + Int64(Calibration.staggerSeconds * 1e9)))
        return ListenCommand(id: .random(in: 1...UInt64.max), startClusterNs: start, seconds: 1.8)
    }

    /// Seconds from the reference's chirp to the other speaker's, in one recording.
    private static func interval(_ report: ChirpReport) throws -> Double {
        guard let up = report.up, let down = report.down else { throw AudioError(report.error ?? "no chirps detected") }
        return down - up
    }
}
