import Foundation
import WatcherCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Self-tuning in the app: after each drive, learn from the owner's police marks (see WatcherCore's SelfTuning).
extension AppModel {
    var learnedRules: [LearnedRule] { learning.learnedRules ?? [] }

    /// Built-in rules plus every enabled learned rule that passes the catalog checks.
    func rebuildMatcher() {
        var catalog = Self.bundledCatalog
        var ids = Set(catalog.signatures.map(\.id))
        for r in learnedRules where r.enabled && !ids.contains(r.id) {
            let alone = SignatureCatalog(version: 0, updated: nil, signatures: [r.signature])
            guard alone.problems().isEmpty else { Log("Learning").error("learned rule \(r.id) skipped: \(alone.problems())"); continue }
            catalog.signatures.append(r.signature)
            ids.insert(r.id)
        }
        matcher = SignatureMatcher(catalog: catalog)
    }

    /// At the end of a drive, before its final save.
    func selfTune(after s: DriveSession) {
        guard !isDemo, !s.record.demo else { return }
        let log = Log("Learning")
        let now = Date()
        // A hit within the window of a police mark is a confirmed hit: the owner saw police there.
        // A "Not sure" mark confirms nothing by itself.
        var confirmed = 0
        for inc in s.engine.incidents.values where inc.level > .none && inc.label == nil {
            guard s.marks.contains(where: { !$0.isUnsure &&  SelfTuning.window($0).overlaps(inc.start...inc.end) }) else { continue }
            learning.apply(.confirmed, previous: nil, incidentID: inc.id, signatureIDs: s.engine.scoringSignatures(inc),
                           emitters: s.engine.learningEmitters(inc), location: inc.location, categories: inc.categories, at: now)
            s.setLabel(.confirmed, seen: nil, for: inc.id)
            confirmed += 1
        }
        var memory = learning.tuning ?? SelfTuningMemory()
        let reports = s.marks.map { markReport($0, devices: s.engine.devices, memory: memory) }
        SelfTuning.record(drive: s.record.id, marks: s.marks, reports: reports, devices: s.engine.devices, memory: &memory,
                          key: Self.cachedTrimKey)
        learning.tuning = memory
        let new = learnNew(at: now)
        log.notice("self-tuning: \(s.marks.count) mark(s), \(confirmed) hit(s) confirmed by a mark, "
                   + "\(reports.map { $0.candidates.filter(\.isStrong).count }.reduce(0, +)) strong candidate(s), "
                   + "\(new.count) new rule(s); background \(memory.drives) drive(s)")
        saveLearning()
    }

    /// Proposes and adds the rules the marks so far support (when learning is on). Returns the new ones.
    @discardableResult
    func learnNew(at now: Date = Date()) -> [LearnedRule] {
        guard settings.autoLearn, let memory = learning.tuning else { return [] }
        let new = SelfTuning.propose(memory: memory, existing: learnedRules, catalog: matcher.catalog, at: now)
        guard !new.isEmpty else { return [] }
        learning.learnedRules = learnedRules + new
        rebuildMatcher()
        learnedNote = new.count == 1
            ? "Watcher learned a new rule from your police marks: \(new[0].summary)"
            : "Watcher learned \(new.count) new rules from your police marks."
        explain(new.map(\.id))
        return new
    }

    func markReport(_ m: Mark, devices: DeviceLog, memory: SelfTuningMemory? = nil) -> MarkReport {
        SelfTuning.report(for: m, devices: devices, memory: memory ?? learning.tuning ?? SelfTuningMemory(),
                          fleetPrefixes: SelfTuning.fleetPrefixes(Self.bundledCatalog), catalog: matcher.catalog,
                          key: Self.cachedTrimKey)
    }

    /// "Not sure" on a mark (on the Drive screen or later in Review): saved with the drive and in self-tuning.
    func setMarkUnsure(_ unsure: Bool, mark id: UUID, in snapshot: DriveSnapshot) async -> DriveSnapshot {
        var snap = snapshot
        guard let i = snap.marks.firstIndex(where: { $0.id == id }) else { return snap }
        snap.marks[i].unsure = unsure ? true : nil
        if session?.record.id == snap.record.id {
            session?.setMarkUnsure(unsure, mark: id)
        } else {
            try? await store.saveMarks(snap.marks, drive: snap.record.id)
            guard !snap.record.demo, var memory = learning.tuning else { return snap }
            SelfTuning.setUnsure(unsure, mark: id, memory: &memory)
            learning.tuning = memory
            learnNew()
            saveLearning()
        }
        return snap
    }

    /// Review → "Watch for this car": learn this one device from a single mark.
    func watch(_ c: MarkCandidate) {
        guard let r = SelfTuning.deviceRule(for: c, at: Date()), !learnedRules.contains(where: { $0.id == r.id }) else { return }
        learning.tuning?.refused.remove(r.source)
        learning.learnedRules = learnedRules + [r]
        rebuildMatcher()
        saveLearning()
        explain([r.id])
    }

    func isWatching(_ c: MarkCandidate) -> Bool {
        guard let r = SelfTuning.deviceRule(for: c, at: Date()) else { return false }
        return learnedRules.contains { $0.id == r.id }
    }

    func setLearnedRule(_ id: String, enabled: Bool) {
        guard let i = learning.learnedRules?.firstIndex(where: { $0.id == id }) else { return }
        learning.learnedRules?[i].enabled = enabled
        if enabled {
            learning.learnedRules?[i].disabledReason = nil
            learning.signatureCounts[id] = nil   // a fresh start: the old "not police" labels don't turn it off again at once
        }
        rebuildMatcher()
        saveLearning()
    }

    /// Delete a learned rule; Watcher won't propose it again.
    func deleteLearnedRule(_ id: String) {
        guard let r = learnedRules.first(where: { $0.id == id }) else { return }
        learning.learnedRules = learnedRules.filter { $0.id != id }
        var memory = learning.tuning ?? SelfTuningMemory()
        memory.refused.insert(r.source)
        learning.tuning = memory
        rebuildMatcher()
        saveLearning()
    }

    /// Learned rules that "Not police" labels showed to be wrong turn themselves off.
    func applyTurnDown() {
        var rules = learnedRules
        let off = SelfTuning.turnDown(&rules, learning: learning)
        guard !off.isEmpty else { return }
        learning.learnedRules = rules
        rebuildMatcher()
        Log("Learning").notice("turned off \(off.count) learned rule(s) after false alarms")
    }

    /// Drives from before self-tuning (or ended while the app was killed) count into the background once.
    func countOldDrivesForSelfTuning() async {
        var memory = learning.tuning ?? SelfTuningMemory()
        let todo = drives.filter { !$0.active && !$0.demo && !memory.analyzed.contains($0.id) }.sorted { $0.start < $1.start }
        guard !todo.isEmpty else { return }
        var counted = 0
        for d in todo {
            guard let snap = try? await store.load(d.id) else { continue }   // locked while the iPhone is: next time
            let reports = snap.marks.map { markReport($0, devices: snap.devices, memory: memory) }
            if SelfTuning.record(drive: d.id, marks: snap.marks, reports: reports, devices: snap.devices, memory: &memory,
                                 key: Self.cachedTrimKey) { counted += 1 }
        }
        learning.tuning = memory
        Log("Learning").notice("self-tuning: counted \(counted) earlier drive(s) into the background")
        learnNew()
        saveLearning()
    }

    // MARK: Apple Intelligence

    static var canExplain: Bool { RuleExplainer.available }

    func explain(_ ids: [String]) {
        guard settings.aiExplanations, RuleExplainer.available else { return }
        Task {
            for id in ids {
                guard let r = learnedRules.first(where: { $0.id == id }), r.explanation == nil,
                      let text = await RuleExplainer.explain(r),
                      let i = learning.learnedRules?.firstIndex(where: { $0.id == id }) else { continue }
                learning.learnedRules?[i].explanation = text
            }
            saveLearning()
        }
    }
}

/// Plain-words explanations of learned rules from the on-device model (Apple Intelligence). Optional: the rules
/// themselves are made by counting, never by the model.
enum RuleExplainer {
    static var available: Bool {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    static func explain(_ r: LearnedRule) async -> String? {
        #if canImport(FoundationModels)
        guard available else { return nil }
        let session = LanguageModelSession(instructions: """
            You explain a rule in a driving-safety app in two short, plain sentences for a non-technical driver: \
            what kind of device it recognises and why the app learned it from the driver's own sightings. \
            No hex codes, no jargon, no advice, no warnings.
            """)
        let prompt = "Rule name: \(r.signature.name)\nWhat it matches: \(r.summary)\nWhy: \(r.signature.why)"
        do {
            let text = try await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : String(text.prefix(400))
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }
}
