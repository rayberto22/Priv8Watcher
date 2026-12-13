import SwiftUI
import WatcherCore

/// The main screen: dongle status, start/end, the current level, and this drive's hits.
/// Set up before moving; nothing here is meant to be touched while driving.
struct DriveView: View {
    @Environment(AppModel.self) private var model
    /// When "Mark police" was last tapped, to show "Marked" for a few seconds.
    @State private var markedAt: Date?
    /// The mark just made, so "Not sure" can change it for a few seconds.
    @State private var lastMark: UUID?
    @State private var lastMarkUnsure = false

    var body: some View {
        List {
            if model.isDemo {
                Section {
                    Label(model.isSimulator ? "Demo mode: replaying a recorded capture with a made-up police scene (Simulator has no Bluetooth)."
                                            : "Demo mode: replaying a recorded capture with a made-up police scene.",
                          systemImage: "play.rectangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if model.session == nil, let note = model.learnedNote {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(note, systemImage: "sparkles").font(.footnote)
                        HStack {
                            NavigationLink("See what it learned") { LearnedRulesView() }.font(.footnote.bold())
                            Spacer()
                            Button("OK") { model.learnedNote = nil }.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
            }
            Section { statusCard }
            Section {
                if model.session == nil {
                    Button {
                        model.startDrive(origin: .button)
                    } label: {
                        Label("Start drive", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                } else {
                    markPoliceButton
                    notSureButton
                    Button(role: .destructive) {
                        model.endDrive(reason: "End button")
                    } label: {
                        Label("End drive", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            } footer: {
                Text("Hits mean “possible”, not proof. Set up before you move and never touch the phone while driving.")
            }
            if let s = model.session {
                Section("This drive") {
                    LabeledContent("Running for") { Text(s.record.start, style: .timer) }
                    if model.listensToDongle {
                        LabeledContent("Heard", value: "\(s.bleCount) Bluetooth · \(s.wifiCount) WiFi")
                        LabeledContent("Devices", value: "\(s.record.deviceCount)")
                        LabeledContent("Alerts", value: "\(s.record.alertCount)")
                    }
                    let unsure = s.marks.filter(\.isUnsure).count
                    LabeledContent("Police marked", value: unsure > 0 ? "\(s.marks.count) (\(unsure) not sure)" : "\(s.marks.count)")
                    if let n = s.cameraNote, let at = s.cameraNoteAt {
                        TimelineView(.periodic(from: at, by: 5)) { ctx in
                            if ctx.date.timeIntervalSince(at) < 60 {
                                VStack(alignment: .leading, spacing: 10) {
                                    Label("\(n) (\(at.formatted(date: .omitted, time: .shortened)))", systemImage: "camera.viewfinder")
                                        .foregroundStyle(.purple)
                                    CameraMuteRow()
                                }
                            }
                        }
                    }
                    if let n = s.spotNote, let at = s.spotNoteAt {
                        TimelineView(.periodic(from: at, by: 5)) { ctx in
                            if ctx.date.timeIntervalSince(at) < 60 {
                                Label("\(n) (\(at.formatted(date: .omitted, time: .shortened)))", systemImage: "light.beacon.max")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    LabeledContent("Known cameras on phone") {
                        Text(model.settings.knownCameras ? "\(model.cameras.map.count)" : "Off")
                    }
                    if let n = s.heatNote { Label(n, systemImage: "thermometer.sun").foregroundStyle(.orange) }
                    if let n = s.statusNote { Text(n).font(.footnote).foregroundStyle(.secondary) }
                    if let p = model.live.problem { Text(p).font(.footnote).foregroundStyle(.secondary) }
                }
                if model.listensToDongle {
                    Section("Hits") {
                        if s.alertingIncidents.isEmpty {
                            Text("Nothing yet.").foregroundStyle(.secondary)
                        }
                        ForEach(s.alertingIncidents) { inc in
                            IncidentRow(incident: inc, encounters: s.engine.encounters(in: inc))
                        }
                    }
                }
                Section {
                    Text("While driving, say “Hey Siri, Watcher mark police” instead of tapping. After a camera warning, “Hey Siri, Watcher mute camera” stops warnings for that camera.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Priv8Watcher")
    }

    /// Big and near the top: marks where you saw a police car, to line up with what the dongle heard.
    private var markPoliceButton: some View {
        Button {
            lastMark = model.markPolice()
            lastMarkUnsure = false
            markedAt = Date()
        } label: {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                if let t = markedAt, ctx.date.timeIntervalSince(t) < 4 {
                    Label(lastMarkUnsure ? "Marked \(t.formatted(date: .omitted, time: .shortened)), not sure"
                                         : "Marked \(t.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                } else {
                    Label("Mark police", systemImage: "light.beacon.max.fill").frame(maxWidth: .infinity)
                }
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(.blue)
        .controlSize(.extraLarge)
        .sensoryFeedback(.success, trigger: markedAt)
        .accessibilityHint("Saves this time and place as a police sighting")
    }

    /// For 10 seconds after a mark: "Not sure?" makes it count half (tap again to undo).
    private var notSureButton: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let t = markedAt, let id = lastMark, ctx.date.timeIntervalSince(t) < 10 {
                Button {
                    lastMarkUnsure.toggle()
                    model.setRunningMarkUnsure(lastMarkUnsure, mark: id)
                } label: {
                    Label(lastMarkUnsure ? "Marked as not sure. Tap if you're sure." : "Not sure it was police?",
                          systemImage: lastMarkUnsure ? "questionmark.circle.fill" : "questionmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .sensoryFeedback(.selection, trigger: lastMarkUnsure)
            }
        }
    }

    private var currentLevel: AlertLevel {
        guard let s = model.session, let recent = s.alertingIncidents.first,
              recent.end > Date().addingTimeInterval(-120) else { return .none }
        return recent.level
    }

    private var statusCard: some View {
        let level = currentLevel
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Circle().fill(level.color.gradient).frame(width: 44, height: 44)
                    .overlay(Image(systemName: level == .none ? "eye" : "exclamationmark").font(.title2.bold()).foregroundStyle(.white))
                VStack(alignment: .leading) {
                    Text(model.listensToDongle && model.linkState.isPairing ? "Not listening yet" : model.session == nil ? "Not running" : level == .none ? "Watching" : (model.session?.alertingIncidents.first?.headline ?? ""))
                        .font(.title3.bold())
                    Text(model.listensToDongle ? model.linkState.title : "Camera warnings only (no dongle)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let m = model.message {
                Label(m, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
            }
            if model.otherAppNoticed {
                Label("Another app (Priv8Scout?) is using the dongle. Close it for drives.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if !model.listensToDongle {
                EmptyView()
            } else if model.linkState.isPairing {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Pair the dongle (one time)", systemImage: "lock.open").font(.subheadline.bold())
                    Text("1. Look at the dongle's screen: it shows six digits.")
                    Text("2. Type them into the box your iPhone shows.")
                    Text("No box? Keep Watcher open for a few seconds. The dongle waits 90 seconds, then you can try again.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .padding(10)
                .background(.orange.opacity(0.15), in: .rect(cornerRadius: 10))
            }
            if model.listensToDongle {
                if case .failed = model.linkState {
                    Button("Try connecting again") { model.connectDongle() }.buttonStyle(.borderedProminent)
                }
                if case .idle = model.linkState, model.session == nil, !model.isDemo {
                    Text("Dongle free for other apps. Watcher connects again when a drive starts.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if model.session == nil, !model.isDemo, !model.knowsADongle, !model.linkState.isConnected {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No Priv8 dongle? Watcher still warns before known Flock, red-light and speed cameras.")
                        Button("Use without a dongle") { model.settings.useDongle = false }.buttonStyle(.bordered)
                    }
                    .font(.footnote)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct IncidentRow: View {
    let incident: Incident
    let encounters: [Encounter]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: incident.mainCategory?.symbol ?? "dot.radiowaves.left.and.right")
                .foregroundStyle(incident.level.color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(incident.headline).font(.headline)
                Text("\(incident.start.formatted(date: .omitted, time: .shortened)) · \(incident.level.title) · \(Int(incident.probability * 100))% · \(encounters.count) device\(encounters.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
                if let r = incident.suppressedReason { Text(r).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if let l = incident.label { Text(l.short).font(.caption.bold()).padding(4).background(.thinMaterial, in: .capsule) }
        }
    }
}

/// Under a camera warning: mute the camera(s) it was for, or undo that.
private struct CameraMuteRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let last = model.cameras.lastWarning()
        if !last.isEmpty {
            if last.allSatisfy({ model.cameras.mutes.isMuted($0.id) }) {
                HStack {
                    Label("Muted", systemImage: "speaker.slash").foregroundStyle(.secondary)
                    Spacer()
                    Button("Undo") { model.cameras.unmute(Set(last.map(\.id))) }.buttonStyle(.bordered)
                }
            } else {
                Button {
                    model.cameras.mute(last)
                } label: {
                    Label(last.count == 1 ? "Don't warn for this camera again" : "Don't warn for these cameras again",
                          systemImage: "speaker.slash")
                }
                .buttonStyle(.bordered)
            }
        }
    }
}
