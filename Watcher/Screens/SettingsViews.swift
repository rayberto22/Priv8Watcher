import AVFoundation
import MapKit
import SwiftUI
import WatcherCore

/// The catalog with what Watcher has learned per signature (read-only, with a reset).
struct SignaturesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                Text("Each rule starts with a confidence from the research. Your labels move it, at most one level either way.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(SignatureCategory.allCases, id: \.self) { cat in
                let sigs = model.matcher.catalog.signatures.filter { $0.category == cat }
                if !sigs.isEmpty {
                    Section(cat.title) {
                        ForEach(sigs) { s in
                            let c = model.learning.signatureCounts[s.id]
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(s.name).font(.subheadline)
                                    Spacer()
                                    Text("\(Int(model.learning.probability(of: s) * 100))%").monospacedDigit()
                                }
                                Text(s.why).font(.caption2).foregroundStyle(.secondary)
                                Text("Tier \(s.tier)\(s.alertAlone ? "" : " · context only")\(c.map { " · \(Int($0.confirmed)) police / \(Int($0.falseAlarm)) not" } ?? "")")
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                            .swipeActions {
                                if c != nil {
                                    Button("Reset") { model.learning.resetSignature(s.id); model.saveLearning() }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Signatures (\(model.matcher.catalog.signatures.count))")
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReset = false
    @State private var tuningURL: URL?
    @State private var preparing = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Sound") {
                Toggle("Speak alerts", isOn: $model.settings.voice)
                Picker("Sound from", selection: $model.settings.minimumSoundLevel) {
                    Text("Info and up").tag(AlertLevel.info)
                    Text("Caution and up").tag(AlertLevel.caution)
                    Text("Alerts only").tag(AlertLevel.alert)
                }
                NavigationLink {
                    VoicePickerView()
                } label: {
                    LabeledContent("Voice", value: model.speaker.chosenVoice.map(VoicePickerView.title) ?? "iPhone default")
                }
                NavigationLink("Alert sounds and volume") { AlertSoundsView() }
                if model.settings.useDongle {
                    Toggle("Chime for cameras the dongle hears", isOn: $model.settings.cameraChime)
                }
                Toggle(isOn: $model.settings.notifications) {
                    Text("Show alerts on Apple Watch")
                    Text("As notifications. iPhone sends them to your watch while it's locked. Police alerts tap 3 times; camera warnings get a Mute button. For stronger taps: Watch app → Sounds & Haptics → Prominent Haptic.")
                }
                Button("Test alert") { model.speaker.test() }
                if model.settings.notifications {
                    Button("Test on Apple Watch") { model.notifier.test() }
                    Text("Lock your iPhone right after tapping. At 10 seconds a test police alert taps your watch 3 times; at 20 seconds a test camera warning shows Mute camera. Its buttons change nothing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !model.speaker.lastRouteNote.isEmpty {
                    Text(model.speaker.lastRouteNote).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle(isOn: $model.settings.useDongle) {
                    Text("Use a Priv8 dongle")
                    Text("Off: camera warnings only. Drives start from the Start button, Siri, the widget or a Shortcuts automation, and end after the car stands still 10 minutes.")
                }
                .disabled(model.session != nil)
                if model.settings.useDongle {
                    Toggle("Start a drive when the dongle connects", isOn: $model.settings.autoStartWithDongle)
                    LabeledContent("Dongle", value: model.dongleName.map { "\($0) · fw \(model.dongleFirmware ?? "?")" } ?? model.linkState.title)
                    if !model.isDemo {
                        Button("Pair a different dongle") { model.pairDifferentDongle() }.disabled(model.session != nil)
                    }
                }
                LabeledContent("Location", value: model.location.authorizationText)
                if let t = model.location as? LocationTracker { Button("Allow location (then Always)") { t.requestPermission() } }
            } header: {
                Text("Drives")
            } footer: {
                Text("When a drive ends, Watcher lets go of the dongle so other apps (Priv8Scout) can use it. The next drive starts by itself once the car has moved about 200 m (needs location “Always”), or at once from the widget, Control Center or a Shortcuts automation: “When CarPlay connects → Start Watcher Drive” and “disconnects → End Watcher Drive”.")
            }
            if model.settings.useDongle {
                Section {
                    let ready = model.homeFocusReady
                    let need = PoliceSpots.homeFocusHits, needDrives = PoliceSpots.homeFocusDrives
                    Button(model.settings.homeCenter == nil ? "Set home to where I am now" : "Move home to where I am now") {
                        if let p = model.location.latest { model.settings.homeCenter = GeoPoint(latitude: p.latitude, longitude: p.longitude) }
                        else { model.location.requestOneFix() }
                    }
                    if model.location.latest == nil {
                        Text("Finding where you are… tap again in a few seconds.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let c = model.settings.homeCenter {
                        Picker("Radius", selection: $model.settings.homeRadiusMiles) {
                            ForEach([5, 10, 15, 25], id: \.self) { Text("\($0) mi").tag($0) }
                        }
                        if let p = model.location.latest {
                            let mi = p.distance(to: c) / 1609.34
                            LabeledContent("You are", value: mi * 1609.34 <= model.settings.homeRadiusMeters
                                           ? "Inside (\(String(format: "%.1f", mi)) mi)" : "Outside (\(Int(mi.rounded())) mi)")
                        }
                        if let n = model.homeFocusProgress {
                            LabeledContent("Local police confirmed",
                                           value: ready ? "Ready (\(n.hits) hits)" : "\(min(n.hits, need)) of \(need) hits, \(min(n.drives, needDrives)) of \(needDrives) drives")
                        }
                    }
                    Toggle(isOn: Binding(get: { model.settings.homeFocus && ready }, set: { model.settings.homeFocus = $0 })) {
                        Text("Home area focus")
                        Text(ready
                             ? "Near home, WiFi scans stay on the channels local police gear uses, so a passing car is checked about every 6 s instead of 12."
                             : "Unlocks after \(need) confirmed police hits inside your home area, on \(needDrives) or more drives.")
                    }
                    .disabled(!ready)
                } header: {
                    Text("Home area")
                } footer: {
                    Text("Watcher first learns what your local police carry: confirm police hits in Review (or mark police while driving, which confirms the hit). Hits you called “Not police”, and “Not sure” marks, don't count. Once on, inside the area it checks channels 1, 6, 11 and 149–165 on 5 of every 6 scans and every other channel about every 2 minutes, so gear from a visiting agency is still heard, just later. Outside: all bands as usual. Bluetooth (body cameras) is the same everywhere. Your home spot stays on this iPhone.")
                }
            }
            Section {
                Toggle(isOn: $model.settings.hotSpotWarnings) {
                    Text("Warn before police spots")
                    Text("Places where police were heard or marked on 2 or more drives. Works even when the patrol car is switched off.")
                }
                NavigationLink("Police spots (\(model.policeSpots.count))") { PoliceSpotsView() }
            } header: {
                Text("Police spots")
            }
            Section {
                Toggle("Warn about known cameras", isOn: $model.settings.knownCameras)
                if model.settings.knownCameras {
                    Toggle("Flock and other plate readers", isOn: $model.settings.warnPlateReaders)
                    Toggle("Red-light and speed cameras", isOn: $model.settings.warnRedLightSpeed)
                    LabeledContent("On this phone") {
                        Text("\(model.cameras.index.cameraCount) cameras · \(model.cameras.index.tiles.count) areas")
                    }
                    if let d = model.cameras.lastUpdate {
                        LabeledContent("Updated", value: d.formatted(.relative(presentation: .named)))
                    }
                    if let p = model.cameras.lastProblem { Text(p).font(.footnote).foregroundStyle(.secondary) }
                    NavigationLink("Muted cameras (\(model.cameras.mutes.muted.count))") { CameraMutesView() }
                    Button(model.cameras.busy ? "Downloading…" : "Update now") { model.updateCameras() }
                        .disabled(model.cameras.busy)
                    Button("Delete camera list", role: .destructive) { model.cameras.deleteAll() }
                }
            } header: {
                Text("Known cameras")
            } footer: {
                Text("Watcher keeps cameras for about 250 km around wherever you are and warns about 20 seconds before one that faces your road (at least 400 m), with a falling two-note tone. Areas you haven't been near for 30 days are deleted; areas you're in refresh weekly. Camera locations © OpenStreetMap contributors, mapped largely by DeFlock volunteers, so some cameras are missing. Downloading tells the map server which 1° area you're in: overpass-api.de (Germany), or when it's busy, overpass.openstreetmap.fr (OpenStreetMap France), overpass.kumi.systems or overpass.private.coffee. No servers in Russia.")
            }
            Section {
                Toggle(isOn: $model.settings.autoLearn) {
                    Text("Learn from my police marks")
                    Text("After each drive, Watcher looks at what it heard around your marks and adds rules by itself.")
                }
                NavigationLink("Learned from your marks (\(model.learnedRules.filter(\.enabled).count))") { LearnedRulesView() }
                if AppModel.canExplain {
                    Toggle("Explain them with Apple Intelligence", isOn: $model.settings.aiExplanations)
                }
            } header: {
                Text("Self-tuning")
            } footer: {
                Text("Learned rules warn as “caution” and turn themselves off if you label their hits “Not police”. Share a good one so it can be added for everyone.")
            }
            Section("Learning") {
                NavigationLink("Known spots (\(model.learning.lockouts.count))") { LockoutsView() }
                LabeledContent("Muted devices", value: "\(model.learning.muted.count)")
                LabeledContent("Watchlist", value: "\(model.learning.watchlist.count)")
                Button("Forget everything learned", role: .destructive) { confirmReset = true }
            }
            Section {
                Toggle("Record raw dongle data", isOn: $model.settings.recordRaw)
                if let tuningURL {
                    ShareLink("Share all data for tuning (zip)", item: tuningURL)
                } else {
                    Button(preparing ? "Preparing…" : "Prepare data for tuning") {
                        preparing = true
                        Task { tuningURL = await model.exportAllForTuning(); preparing = false }
                    }
                    .disabled(preparing)
                }
            } header: {
                Text("Tuning")
            } footer: {
                Text("Raw data is everything the dongle heard, other people's devices included. It's deleted with the drive and never backed up. The zip holds every drive in full detail plus your labels and the debug log (app events and crashes, no devices or places): send it to tune the rules or chase a bug.")
            }
            Section {
                Picker("Keep drives for", selection: $model.settings.keepDays) {
                    Text("7 days").tag(7); Text("30 days").tag(30); Text("90 days").tag(90)
                }
            } header: {
                Text("Privacy")
            } footer: {
                Text("Everything stays on this iPhone and isn't backed up to iCloud. Devices that matched nothing are reduced to a hash or a count unless they were near a hit or one of your marks.")
            }
            Section {
                Toggle("Demo mode (restart the app to switch)", isOn: $model.settings.demoMode)
                    .disabled(model.isSimulator)
            } header: {
                Text("Demo")
            } footer: {
                Text("Replays a recorded capture with a made-up police scene, to try the app without a car.")
            }
            Section {
                HStack(spacing: 14) {
                    Image("P8AppsLogo").resizable().scaledToFit().frame(width: 56, height: 86)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Priv8Watcher").font(.title3.bold())
                        Text("Version \(AppInfo.version) (\(AppInfo.build))").font(.subheadline).foregroundStyle(.secondary)
                        Text("by Priv8Apps").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                NavigationLink("What's new") { WhatsNewView() }
                Link(destination: AppInfo.website) { Label("priv8apps.com", systemImage: "safari") }
                Link(destination: AppInfo.userGuide) { Label("User guide", systemImage: "book") }
                if let source = AppInfo.sourceCode {
                    Link(destination: source) { Label("Source code (GPL-3.0)", systemImage: "chevron.left.forwardslash.chevron.right") }
                }
            } header: {
                Text("About")
            } footer: {
                Text("Free and open source under the GPL-3.0. The Priv8 name and logo belong to Priv8Apps: builds changed by others must use their own name and icon.")
            }
            Section {
                Text("Priv8Watcher only listens for what devices broadcast. Like any phone looking for WiFi or Bluetooth, the dongle sends ordinary “who's there?” scan requests. It never connects to, interferes with or imitates anyone's equipment, and it never changes the dongle's firmware. A hit means “possible”, not proof — drive the same either way.")
                    .font(.footnote)
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Forget all labels, known spots, mutes and the watchlist?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Forget everything", role: .destructive) { model.learning.resetAll(); model.saveLearning() }
        }
    }
}

struct LockoutsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if model.learning.lockouts.isEmpty {
                Text("None yet. Label a hit “Police, parked / known spot” to quiet that place.").foregroundStyle(.secondary)
            }
            ForEach(model.learning.lockouts) { l in
                VStack(alignment: .leading) {
                    Text(l.note)
                    Text("\(String(format: "%.4f, %.4f", l.latitude, l.longitude)) · \(l.categories.map(\.title).joined(separator: ", ")) · \(l.created.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .onDelete { idx in
                for i in idx { model.learning.removeLockout(model.learning.lockouts[i].id) }
                model.saveLearning()
            }
        }
        .navigationTitle("Known spots")
    }
}

/// Cameras you muted (unmute any) and the latest warnings (mute after the drive, never while driving).
struct CameraMutesView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmUnmuteAll = false

    var body: some View {
        let cams = model.cameras
        List {
            Section {
                if cams.mutes.recent.isEmpty {
                    Text("No camera warnings yet.").foregroundStyle(.secondary)
                }
                ForEach(cams.mutes.recent) { r in
                    HStack {
                        CameraLine(camera: r.camera, when: "Warned \(r.warnedAt.formatted(.relative(presentation: .named)))")
                        Spacer()
                        if cams.mutes.isMuted(r.camera.id) {
                            Button("Unmute") { cams.unmute([r.camera.id]) }.buttonStyle(.bordered)
                        } else {
                            Button("Mute") { cams.mute([r.camera]) }.buttonStyle(.borderedProminent).tint(.purple)
                        }
                    }
                }
            } header: {
                Text("Recent warnings")
            } footer: {
                Text("Mute a camera that's gone or that you pass every day. While driving, say “Hey Siri, mute camera in Watcher” right after a warning instead.")
            }
            Section {
                if cams.mutes.muted.isEmpty {
                    Text("None muted.").foregroundStyle(.secondary)
                }
                ForEach(cams.mutes.muted) { m in
                    HStack {
                        CameraLine(camera: m.camera, when: "Muted \(m.mutedAt.formatted(date: .abbreviated, time: .shortened))")
                        Spacer()
                        Button("Unmute") { cams.unmute([m.camera.id]) }.buttonStyle(.bordered)
                    }
                }
                .onDelete { idx in cams.unmute(Set(idx.map { cams.mutes.muted[$0].camera.id })) }
                if cams.mutes.muted.count > 1 {
                    Button("Unmute all", role: .destructive) { confirmUnmuteAll = true }
                }
            } header: {
                Text("Muted")
            } footer: {
                Text("Muted cameras stay muted when the list refreshes and if you delete it. If a camera is really gone, anyone can fix the map for everyone: open it on OpenStreetMap and edit it with a free account.")
            }
        }
        .navigationTitle("Muted cameras")
        .confirmationDialog("Warn for all \(cams.mutes.muted.count) muted cameras again?", isPresented: $confirmUnmuteAll, titleVisibility: .visible) {
            Button("Unmute all", role: .destructive) { cams.unmuteAll() }
        }
    }
}

/// One camera: what it is, when, and links to see it on a map.
private struct CameraLine: View {
    let camera: KnownCamera
    let when: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(camera.spokenName.prefix(1).uppercased() + camera.spokenName.dropFirst())
            Text(when).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                if let maps = URL(string: "https://maps.apple.com/?ll=\(camera.lat),\(camera.lon)&q=\(camera.spokenName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Camera")") {
                    Link("Map", destination: maps)
                }
                if let osm = URL(string: "https://www.openstreetmap.org/node/\(camera.id)") {
                    Link("OpenStreetMap", destination: osm)
                }
            }
            .font(.caption)
            .buttonStyle(.borderless)
        }
    }
}

/// Pick the spoken voice: Apple's, or one an app adds to iOS (Piper TTS and the like). Tapping a voice picks it and
/// says a sample.
struct VoicePickerView: View {
    @Environment(AppModel.self) private var model
    @State private var voices: [AVSpeechSynthesisVoice] = []

    /// "Amy (Piper) · US", "Ava · Premium"...
    static func title(_ v: AVSpeechSynthesisVoice) -> String {
        var parts = [v.name]
        if isFromApp(v) {
            parts.append(appName(v))
        } else if v.quality == .premium {
            parts.append("Premium")
        } else if v.quality == .enhanced {
            parts.append("Enhanced")
        }
        return parts.joined(separator: " · ")
    }

    static func isFromApp(_ v: AVSpeechSynthesisVoice) -> Bool { !v.identifier.hasPrefix("com.apple.") }

    static func appName(_ v: AVSpeechSynthesisVoice) -> String {
        v.identifier.localizedCaseInsensitiveContains("piper") ? "Piper" : "App voice"
    }

    var body: some View {
        let fromApps = voices.filter(Self.isFromApp)
        let apple = voices.filter { !Self.isFromApp($0) }
        List {
            Section {
                row(nil, title: "iPhone default", detail: "Set in Settings → Accessibility → Spoken Content")
            }
            Section {
                if fromApps.isEmpty {
                    Text("None found. Open Piper TTS, download a voice, then come back here.").foregroundStyle(.secondary)
                }
                ForEach(fromApps, id: \.identifier) { v in row(v.identifier, title: Self.title(v), detail: v.language) }
            } header: {
                Text("From apps (Piper TTS…)")
            } footer: {
                Text("An app voice may take a moment longer to start speaking. If it's removed from the phone, Watcher goes back to the iPhone default.")
            }
            Section("Apple") {
                ForEach(apple, id: \.identifier) { v in row(v.identifier, title: Self.title(v), detail: v.language) }
            }
        }
        .navigationTitle("Voice")
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in load() }
    }

    private func row(_ id: String?, title: String, detail: String) -> some View {
        Button {
            model.settings.voiceID = id
            model.speaker.preview(id)
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.settings.voiceID == id { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
    }

    /// English voices, app voices first, then by quality and name.
    private func load() {
        voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { a, b in
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                return (a.name, a.language) < (b.name, b.language)
            }
    }
}

/// Settings → Alert sounds: for each kind of alert, one of 3 tones and a volume in steps of 10%.
struct AlertSoundsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            ForEach(AlertSoundKind.allCases) { kind in
                Section {
                    Picker("Tone", selection: toneBinding(kind)) {
                        ForEach(Array(ToneMaker.tones(kind).enumerated()), id: \.offset) { i, t in Text(t.name).tag(i) }
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("Volume", value: model.settings.sounds[kind].volume == 0 ? "Off (words only)" : "\(model.settings.sounds[kind].volume)%")
                        Slider(value: volumeBinding(kind), in: 0...100, step: 10) { editing in
                            if !editing { play(kind) }
                        }
                    }
                    Button { play(kind) } label: { Label("Play", systemImage: "play.circle") }
                } header: {
                    Text(kind.title)
                } footer: {
                    if kind == .policeCaution { Text("“Dongle lost” and “Dongle back” use this sound too.") }
                    if kind == .camera { Text("Known cameras from the map, and cameras the dongle hears.") }
                }
            }
            Section {
                Button("Back to the standard sounds") { model.settings.sounds = AlertSounds() }
            } footer: {
                Text("Volume is the tone only, compared with the spoken words. The iPhone or car volume sets both.")
            }
        }
        .navigationTitle("Alert sounds")
    }

    private func toneBinding(_ kind: AlertSoundKind) -> Binding<Int> {
        Binding {
            model.settings.sounds[kind].tone
        } set: { t in
            model.settings.sounds[kind] = AlertSoundChoice(tone: t, volume: model.settings.sounds[kind].volume)
            play(kind)
        }
    }

    private func volumeBinding(_ kind: AlertSoundKind) -> Binding<Double> {
        Binding {
            Double(model.settings.sounds[kind].volume)
        } set: { v in
            model.settings.sounds[kind] = AlertSoundChoice(tone: model.settings.sounds[kind].tone, volume: Int(v.rounded()))
        }
    }

    private func play(_ kind: AlertSoundKind) { model.speaker.previewSound(kind, model.settings.sounds[kind]) }
}

/// Version, links, and the change log bundled from CHANGELOG.md at build time.
enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    static let website = URL(string: "https://priv8apps.com")!
    static let userGuide = URL(string: "https://priv8apps.com/watcher/guide")!
    /// Set once the code is on GitHub.
    static let sourceCode: URL? = URL(string: "https://github.com/rayberto22/Priv8Watcher")
    static var changelog: String {
        Bundle.main.url(forResource: "CHANGELOG", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}

/// Settings → About → What's new: CHANGELOG.md, drawn simply (headings, bullets, bold and links).
struct WhatsNewView: View {
    private struct Line: Identifiable {
        enum Kind { case h2, h3, bullet, text }
        let id: Int
        let kind: Kind
        let text: AttributedString
    }

    private var lines: [Line] {
        var out: [(Line.Kind, String)] = []
        for raw in AppInfo.changelog.components(separatedBy: "\n") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("# ") { continue }
            if t.hasPrefix("## ") { out.append((.h2, String(t.dropFirst(3)).replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: ""))) }
            else if t.hasPrefix("### ") { out.append((.h3, String(t.dropFirst(4)))) }
            else if t.hasPrefix("- ") { out.append((.bullet, String(t.dropFirst(2)))) }
            else if raw.hasPrefix("  "), let last = out.last, last.0 == .bullet { out[out.count - 1].1 += " " + t }
            else if let last = out.last, last.0 == .text { out[out.count - 1].1 += " " + t }
            else { out.append((.text, t)) }
        }
        // A version heading with nothing under it ("Unreleased" between releases) isn't shown.
        out = out.enumerated().filter { i, l in l.0 != .h2 || (i + 1 < out.count && out[i + 1].0 != .h2) }.map(\.element)
        return out.enumerated().map { i, l in
            Line(id: i, kind: l.0, text: (try? AttributedString(markdown: l.1)) ?? AttributedString(l.1))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(lines) { l in
                    switch l.kind {
                    case .h2: Text(l.text).font(.title3.bold()).padding(.top, 12)
                    case .h3: Text(l.text).font(.headline).padding(.top, 4)
                    case .bullet: HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•"); Text(l.text) }.font(.subheadline)
                    case .text: Text(l.text).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("What's new")
    }
}

/// Settings → Police spots: places where police were heard or marked on 2+ drives, with "Don't warn here".
struct PoliceSpotsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if model.policeSpots.isEmpty {
                Text("No police spots yet. When police are heard or marked in the same place on 2 drives, it shows here and Watcher warns as you drive towards it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(model.policeSpots) { s in
                Section {
                    Map(initialPosition: .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: s.center.latitude, longitude: s.center.longitude),
                                                                    latitudinalMeters: 1200, longitudinalMeters: 1200))) {
                        MapCircle(center: CLLocationCoordinate2D(latitude: s.center.latitude, longitude: s.center.longitude), radius: PoliceSpots.radius)
                            .foregroundStyle(.orange.opacity(0.3))
                    }
                    .frame(height: 140)
                    .allowsHitTesting(false)
                    .listRowInsets(EdgeInsets())
                    Text("Police on \(s.drives) drives\(s.marks > 0 ? " (\(s.marks) marked)" : "") · last \(s.lastSeen.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline)
                    Button("Don't warn here", role: .destructive) { model.mutePoliceSpot(s) }
                }
            }
            if !(model.learning.mutedPoliceSpots ?? []).isEmpty {
                Section {
                    Button("Warn again at the \(model.learning.mutedPoliceSpots?.count ?? 0) muted spot(s)") { Task { await model.unmutePoliceSpots() } }
                }
            }
            Section {
                Text("Kept on this iPhone for 180 days: only where and when, nothing about what was heard. Hits you labelled Not police, Mine or Known spot, and marks you weren't sure of, don't count.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Police spots")
        .task { await model.refreshPoliceSpots() }
    }
}
