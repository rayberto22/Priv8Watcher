import Charts
import MapKit
import SwiftUI
import WatcherCore

/// Past drives, newest first.
struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if !model.spotSuggestions.isEmpty {
                Section {
                    ForEach(model.spotSuggestions) { s in SpotSuggestionRow(suggestion: s) }
                } header: {
                    Text("Suggested known spots")
                } footer: {
                    Text("Watcher alerted at these places on several drives. If it's a station or a usual parked police car, quiet it: hits there are still logged, just not spoken.")
                }
            }
            if model.drives.isEmpty {
                ContentUnavailableView("No drives yet", systemImage: "car", description: Text("Drives appear here after you start one."))
            }
            ForEach(model.drives) { d in
                NavigationLink {
                    DriveReviewView(driveID: d.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(d.start.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                            if d.demo { Text("DEMO").font(.caption2.bold()).padding(3).background(.yellow.opacity(0.3), in: .capsule) }
                            if d.active { Text("RUNNING").font(.caption2.bold()).padding(3).background(.green.opacity(0.3), in: .capsule) }
                        }
                        Text("\(d.incidentCount) hit\(d.incidentCount == 1 ? "" : "s") · \(d.alertCount) alert\(d.alertCount == 1 ? "" : "s") · \(String(format: "%.1f", d.distanceMeters / 1609)) mi · \(d.deviceCount) devices")
                            .font(.caption).foregroundStyle(.secondary)
                        if let n = d.cameraWarningCount, n > 0 {
                            Label("\(n) camera warning\(n == 1 ? "" : "s")", systemImage: "camera.fill")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
            }
            .onDelete { idx in
                let ids = idx.map { model.drives[$0].id }
                Task { for id in ids { await model.deleteDrive(id) } }
            }
        }
        .navigationTitle("Review")
        .refreshable { await model.refreshDrives(); await model.refreshSuggestions() }
        .task { await model.refreshDrives(); await model.refreshSuggestions() }
    }
}

/// One drive: label each hit; see marks and what was around.
struct DriveReviewView: View {
    @Environment(AppModel.self) private var model
    let driveID: UUID
    @State private var snapshot: DriveSnapshot?
    @State private var exportURL: URL?
    @State private var fullExportURL: URL?
    @State private var rawExportURL: URL?

    var body: some View {
        List {
            if let snap = snapshot {
                let shown = snap.incidents.filter { $0.level > .none || $0.label != nil }.sorted { $0.start < $1.start }
                Section {
                    Text("Label each hit after the drive. “Not sure” is fine and changes nothing. Only say “Not police” when you saw what it really was.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !snap.track.isEmpty || shown.contains(where: { $0.location != nil }) || !snap.cameraWarnings.isEmpty {
                    Section { DriveMapView(snapshot: snap, incidents: shown).frame(height: 240).listRowInsets(EdgeInsets()) }
                }
                if shown.isEmpty { Section { Text("No hits on this drive.").foregroundStyle(.secondary) } }
                ForEach(shown) { inc in
                    Section {
                        IncidentCard(incident: inc, snapshot: snap) { label, seen in
                            Task { snapshot = await model.label(label, seen: seen, incident: inc, in: snap) }
                        }
                    }
                }
                if !snap.cameraWarnings.isEmpty {
                    Section {
                        ForEach(snap.cameraWarnings.sorted { $0.time < $1.time }) { w in CameraWarningRow(warning: w) }
                    } header: {
                        Text("Camera warnings (\(snap.cameraWarnings.count))")
                    } footer: {
                        Text("Known cameras from the map that Watcher warned you about. Gone, or one you pass every day? Mute it in Settings → Known cameras.")
                    }
                }
                ForEach(snap.marks.sorted { $0.time < $1.time }) { m in
                    MarkReportSection(mark: m, devices: snap.devices) { unsure in
                        Task { snapshot = await model.setMarkUnsure(unsure, mark: m.id, in: snap) }
                    }
                }
                Section("Logged only") {
                    let quiet = snap.incidents.filter { $0.level == .none && $0.label == nil }
                    Text("\(quiet.count) context-only hits (routers, radios) · \(snap.devices.devices.count) devices kept · \(snap.devices.shapes.values.reduce(0) { $0 + $1.count }) counted by type only")
                        .font(.footnote).foregroundStyle(.secondary)
                    let contextHits = snap.incidents.filter { $0.level == .none }.count
                    if contextHits > 0 {   // stays while labelling, so the screen doesn't close under you
                        NavigationLink("Label context-only hits (\(quiet.count) of \(contextHits) unlabelled)") { ContextHitsView(snapshot: $snapshot) }
                    }
                    NavigationLink("All devices heard") {
                        AroundView(title: "All devices", devices: snap.devices.devices.values.sorted { $0.maxRSSI > $1.maxRSSI })
                    }
                }
                Section("Export") {
                    if let exportURL { ShareLink("Share drive (privacy-reduced)", item: exportURL) }
                    if let fullExportURL { ShareLink("Share drive (full detail)", item: fullExportURL) }
                    if let rawExportURL { ShareLink("Share raw dongle data", item: rawExportURL) }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(snapshot.map { $0.record.start.formatted(date: .abbreviated, time: .shortened) } ?? "Drive")
        .task {
            snapshot = try? await model.store.load(driveID)
            if let snap = snapshot, snap.cameraWarnings.isEmpty, !snap.record.active {
                // A drive from before warnings were saved: rebuild them once from its raw recording.
                let map = model.cameras.map
                let found = await model.store.recoverCameraWarnings(driveID) { map.camera(id: $0) }
                if !found.isEmpty { snapshot?.cameraWarnings = found; await model.refreshDrives() }
            }
            exportURL = try? await model.store.exportFile(driveID, redacted: true)
            fullExportURL = try? await model.store.exportFile(driveID, redacted: false)
            if snapshot?.record.active == true { model.session?.flushRaw() }
            rawExportURL = try? await model.store.exportRaw(driveID)
        }
    }
}

struct IncidentCard: View {
    let incident: Incident
    let snapshot: DriveSnapshot
    let onLabel: (Verdict, SeenVehicle?) -> Void

    private var encounters: [Encounter] { incident.encounterIDs.compactMap { id in snapshot.encounters.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(incident.level.color).frame(width: 12, height: 12)
                Text(incident.headline).font(.headline)
                Spacer()
                Text("\(Int(incident.probability * 100))%").font(.headline.monospacedDigit())
            }
            Text("\(incident.start.formatted(date: .omitted, time: .standard)) – \(incident.end.formatted(date: .omitted, time: .standard)) · \(incident.level.title)\(incident.alertedLevel != nil ? " · spoken" : "")")
                .font(.caption).foregroundStyle(.secondary)
            if let r = incident.suppressedReason { Text(r).font(.caption).foregroundStyle(.secondary) }
            if let p = incident.pacing {
                Label("Stayed with you \(Int(p.minutes)) min over \(String(format: "%.1f", p.meters / 1609.344)) mi", systemImage: "car.2.fill")
                    .font(.caption.bold()).foregroundStyle(.red)
            }

            if let p = incident.location {
                Map(initialPosition: .region(MKCoordinateRegion(center: .init(latitude: p.latitude, longitude: p.longitude),
                                                                latitudinalMeters: 600, longitudinalMeters: 600))) {
                    Marker(incident.headline, coordinate: .init(latitude: p.latitude, longitude: p.longitude)).tint(incident.level.color)
                }
                .frame(height: 140)
                .clipShape(.rect(cornerRadius: 10))
                .allowsHitTesting(false)
            }

            ForEach(encounters) { e in
                VStack(alignment: .leading, spacing: 2) {
                    // verbatim: a network or device name is someone else's text and must never be read as Markdown (links).
                    Label { Text(verbatim: "\(e.category.title): \(e.label)") } icon: { Image(systemName: e.category.symbol) }
                        .font(.subheadline)
                    Text("\(e.medium == .ble ? "Bluetooth" : "WiFi") \(e.address)\(e.vendor.map { " · \($0)" } ?? "") · peak \(e.peakRSSI) dBm · \(Int(e.duration)) s")
                        .font(.caption2).foregroundStyle(.secondary)
                    ForEach(strongEvidence(e), id: \.self) { line in
                        Text("• \(line)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }

            SignalChart(encounters: encounters)

            NavigationLink("Also around at the time") {
                AroundView(title: "Around this hit", devices: snapshot.devices.around(incident.start, incident.end, window: 60))
            }
            .font(.footnote)

            // Labels: "Not sure" first and biggest.
            Button { onLabel(.unsure, nil) } label: {
                Text(Verdict.unsure.title).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(incident.label == .unsure ? .accentColor : .gray)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    labelButton(.confirmed, .red)
                    labelButton(.parked, .orange)
                }
                GridRow {
                    labelButton(.falseAlarm, .blue)
                    labelButton(.mine, .green)
                }
            }
            // Not police, and you saw what it was: saved with the label for tuning the rules later.
            Text("Not police? Tap what it was:").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(SeenVehicle.allCases) { v in
                    Button { onLabel(.falseAlarm, v) } label: {
                        Label(v.title, systemImage: v.symbol).font(.footnote).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .tint(incident.seen == v ? .blue : .secondary)
                }
            }
        }
        .buttonStyle(.bordered)
    }

    /// The evidence worth reading: the rules that can alert on their own, or all of them if none can.
    private func strongEvidence(_ e: Encounter) -> [String] {
        let sigs = e.signatureIDs.compactMap { AppModel.shared.matcher.catalog.signature($0) }
        let strong = sigs.filter(\.alertAlone)
        return Array(Set((strong.isEmpty ? sigs : strong).map(\.why))).sorted()
    }

    private func labelButton(_ l: Verdict, _ c: Color) -> some View {
        Button { onLabel(l, nil) } label: {
            Text(l.title).font(.footnote).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 36)
        }
        .tint(incident.label == l && incident.seen == nil ? c : .secondary)
        .buttonStyle(.bordered)
    }
}

/// Devices heard around a moment — where new signatures come from.
struct AroundView: View {
    let title: String
    let devices: [DeviceSummary]

    var body: some View {
        List(devices) { d in
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name ?? (d.ssid?.isEmpty == false ? d.ssid! : d.address)).font(.subheadline)
                Text("\(d.medium == .ble ? "BLE" : "WiFi") \(d.address) · \(addressKind(d))\(d.vendor.map { " · \($0)" } ?? "")")
                    .font(.caption2).foregroundStyle(.secondary)
                Text("peak \(d.maxRSSI) dBm · \(d.count)× · \(d.firstSeen.formatted(date: .omitted, time: .standard))\(d.companyIDs.isEmpty ? "" : " · company " + d.companyIDs.map { String(format: "0x%04X", $0) }.joined(separator: ","))")
                    .font(.caption2).foregroundStyle(.secondary)
                if !d.signatureIDs.isEmpty { Text("Matched: \(d.signatureIDs.joined(separator: ", "))").font(.caption2).foregroundStyle(.orange) }
                if let hex = d.sampleHex { Text(hex).font(.caption2.monospaced()).lineLimit(2).foregroundStyle(.tertiary) }
            }
        }
        .navigationTitle(title)
    }

    private func addressKind(_ d: DeviceSummary) -> String {
        if d.redacted == true { return "hashed" }
        if d.medium == .ble { return d.addressType == 1 ? "random" : "public" }
        return MACAddress(d.address)?.isLocallyAdministered == true ? "local" : "public"
    }
}

/// One known-camera warning: what was said, when, how far ahead, and who makes the camera.
struct CameraWarningRow: View {
    let warning: CameraWarning

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "camera.fill").foregroundStyle(.orange).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(warning.speech).font(.subheadline.bold())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var detail: String {
        let distance = Measurement(value: warning.distance, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
        let makers = Set(warning.cameras.compactMap(\.maker)).sorted().joined(separator: ", ")
        return [warning.time.formatted(date: .omitted, time: .standard), "\(distance) ahead", makers]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The whole drive on a map: the route, each hit by colour, known cameras you were warned about, and your marks.
struct DriveMapView: View {
    let snapshot: DriveSnapshot
    let incidents: [Incident]

    private var route: [CLLocationCoordinate2D] {
        let t = snapshot.track
        let step = max(1, t.count / 1500)
        return stride(from: 0, to: t.count, by: step).map { CLLocationCoordinate2D(latitude: t[$0].lat, longitude: t[$0].lon) }
    }

    /// Each camera warned about, once.
    private var warnedCameras: [KnownCamera] {
        var seen = Set<Int64>()
        return snapshot.cameraWarnings.flatMap(\.cameras).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        Map(initialPosition: .automatic) {
            if route.count > 1 { MapPolyline(coordinates: route).stroke(.blue.opacity(0.7), lineWidth: 4) }
            ForEach(incidents.filter { $0.location != nil }) { inc in
                Marker(inc.headline.replacingOccurrences(of: "Possible ", with: ""), systemImage: inc.pacing != nil ? "car.2.fill" : "exclamationmark",
                       coordinate: CLLocationCoordinate2D(latitude: inc.location!.latitude, longitude: inc.location!.longitude))
                    .tint(inc.level.color)
            }
            ForEach(warnedCameras) { c in
                Marker(c.spokenName.prefix(1).uppercased() + c.spokenName.dropFirst(), systemImage: "camera.fill",
                       coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon))
                    .tint(.orange)
            }
            ForEach(snapshot.marks.filter { $0.location != nil }) { m in
                Marker(m.isUnsure ? "Your mark (not sure)" : "Your mark", systemImage: "hand.raised.fill",
                       coordinate: CLLocationCoordinate2D(latitude: m.location!.latitude, longitude: m.location!.longitude))
                    .tint(.purple)
            }
        }
    }
}

/// Signal strength of each device in a hit over time: coming closer, passing, or staying with you.
struct SignalChart: View {
    let encounters: [Encounter]

    private struct Point: Identifiable {
        let id: Int
        let encounter: UUID
        let device: String
        let time: Date
        let dBm: Int
    }

    private var points: [Point] {
        var out: [Point] = []
        for e in encounters where (e.rssiTrace?.count ?? 0) >= 2 {   // a single reading draws nothing useful
            for p in e.rssiTrace ?? [] {
                out.append(Point(id: out.count, encounter: e.id, device: e.label, time: e.firstSeen.addingTimeInterval(Double(p.s)), dBm: p.r))
            }
        }
        return out
    }

    var body: some View {
        let pts = points
        if pts.count >= 2 {
            VStack(alignment: .leading, spacing: 4) {
                Text("Signal strength").font(.caption.bold())
                Chart(pts) { p in
                    LineMark(x: .value("Time", p.time), y: .value("dBm", p.dBm), series: .value("Encounter", p.encounter.uuidString))
                        .foregroundStyle(by: .value("Device", p.device))
                        .interpolationMethod(.monotone)
                }
                .chartYScale(domain: -100 ... -30)
                .chartYAxisLabel("dBm")
                .chartLegend(Set(pts.map(\.device)).count > 1 ? .visible : .hidden)
                .frame(height: 120)
                ForEach(encounters.filter { $0.trend != nil }) { e in
                    Text(verbatim: "\(encounters.count > 1 ? e.label + ": " : "")\(e.trend!)").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Hits that were only logged (routers and radios on their own). Fire trucks and ambulances often carry the same
/// routers as police, so labelling these is how the rules learn to tell them apart.
struct ContextHitsView: View {
    @Environment(AppModel.self) private var model
    @Binding var snapshot: DriveSnapshot?

    var body: some View {
        List {
            Section {
                Text("These were logged, not spoken. If you saw what one was, label it: that's how the router rules get tuned.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let snap = snapshot {
                ForEach(snap.incidents.filter { $0.level == .none }.sorted { $0.start < $1.start }) { inc in
                    Section {
                        IncidentCard(incident: inc, snapshot: snap) { label, seen in
                            Task { snapshot = await model.label(label, seen: seen, incident: inc, in: snap) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Context-only hits")
    }
}

/// "Alerted here on 3 drives: quiet this spot?"
struct SpotSuggestionRow: View {
    @Environment(AppModel.self) private var model
    let suggestion: SpotSuggestion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let c = CLLocationCoordinate2D(latitude: suggestion.latitude, longitude: suggestion.longitude)
            Map(initialPosition: .region(MKCoordinateRegion(center: c, latitudinalMeters: 500, longitudinalMeters: 500))) {
                Marker(suggestion.headline, coordinate: c).tint(.orange)
            }
            .frame(height: 120)
            .clipShape(.rect(cornerRadius: 10))
            .allowsHitTesting(false)
            Text("\(suggestion.headline) on \(suggestion.driveCount) drives").font(.subheadline.bold())
            Text(suggestion.dates.map { $0.formatted(date: .abbreviated, time: .shortened) }.joined(separator: " · "))
                .font(.caption2).foregroundStyle(.secondary)
            HStack {
                Button("Quiet this spot") { model.acceptSpot(suggestion) }.buttonStyle(.borderedProminent).tint(.orange)
                Button("Keep alerting") { model.dismissSpot(suggestion) }.buttonStyle(.bordered)
            }
            .font(.footnote)
        }
    }
}

/// One police mark: what Watcher heard around it, best guesses first, and "Watch for this car".
struct MarkReportSection: View {
    @Environment(AppModel.self) private var model
    let mark: Mark
    let devices: DeviceLog
    var setUnsure: (Bool) -> Void = { _ in }
    @State private var report: MarkReport?

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { mark.isUnsure }, set: { setUnsure($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not sure it was police")
                    Text("Counts half when Watcher learns, and confirms no hits by itself.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let r = report {
                if !r.alreadyKnown.isEmpty {
                    Label(mark.isUnsure ? "Watcher heard \(r.alreadyKnown.joined(separator: ", ")) here."
                                        : "Watcher heard \(r.alreadyKnown.joined(separator: ", ")) here. That hit counts as confirmed.",
                          systemImage: "checkmark.seal")
                        .font(.footnote)
                }
                if r.candidates.isEmpty {
                    Text(r.alreadyKnown.isEmpty
                         ? "Nothing stood out around this mark. This car may not broadcast anything Watcher can hear."
                         : "Nothing else stood out.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(r.candidates) { c in CandidateRow(candidate: c) }
            } else {
                ProgressView()
            }
            NavigationLink("Everything heard around it") {
                AroundView(title: "Around your mark",
                           devices: devices.around(mark.time.addingTimeInterval(-SelfTuning.before), mark.time, window: SelfTuning.after))
            }
        } header: {
            Text(mark.isUnsure ? "Maybe police at \(mark.time.formatted(date: .omitted, time: .standard))"
                               : "Police marked at \(mark.time.formatted(date: .omitted, time: .standard))")
        } footer: {
            Text("Heard from 3 minutes before your mark to 1 minute after, leaving out what Watcher hears on other drives too. When the same car or the same kind of gear shows up near more of your marks, Watcher learns it by itself.")
        }
        .task { report = model.markReport(mark, devices: devices) }
    }
}

private struct CandidateRow: View {
    @Environment(AppModel.self) private var model
    let candidate: MarkCandidate

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(candidate.title).font(.subheadline.bold())
                Spacer()
                if candidate.isStrong { Text("Likely").font(.caption.bold()).foregroundStyle(.orange) }
            }
            Text("\(candidate.firstSeen.formatted(date: .omitted, time: .standard)) · peak \(candidate.peakRSSI) dBm · \(DetectionEngine.distanceWord(candidate.peakRSSI))")
                .font(.caption).foregroundStyle(.secondary)
            if !candidate.reasons.isEmpty {
                Text(candidate.reasons.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            if candidate.publicAddress {
                if model.isWatching(candidate) {
                    Label("Watching for this car", systemImage: "eye").font(.caption.bold()).foregroundStyle(.green)
                } else {
                    Button { model.watch(candidate) } label: { Label("Watch for this car", systemImage: "eye") }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// Settings → Learning → Learned from your marks.
struct LearnedRulesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if model.learnedRules.isEmpty {
                Section {
                    Text("Nothing learned yet. Tap **Mark police** (or say “Hey Siri, Watcher mark police”) when you see a police car. After the drive Watcher looks at what it heard around your mark. The same car near 2 of your marks, or the same kind of gear near 3 marks on different days or in different places, becomes a rule here.")
                        .font(.footnote)
                }
            }
            ForEach(model.learnedRules.sorted { $0.created > $1.created }) { r in
                Section {
                    Toggle(isOn: Binding(get: { r.enabled }, set: { model.setLearnedRule(r.id, enabled: $0) })) {
                        Text(r.kind == .device ? "That car" : r.signature.name.replacingOccurrences(of: "Learned: ", with: "").capitalizedFirst)
                            .font(.headline)
                    }
                    Text(r.summary).font(.footnote)
                    if let e = r.explanation {
                        Label { Text(e).font(.footnote).italic() } icon: { Image(systemName: "apple.intelligence") }
                    }
                    if let why = r.disabledReason { Text(why).font(.caption).foregroundStyle(.orange) }
                    Text("Learned \(r.created.formatted(date: .abbreviated, time: .omitted)) · warns as “\(r.signature.tier >= 4 ? "alert" : "caution")”")
                        .font(.caption).foregroundStyle(.secondary)
                    ShareLink(item: SelfTuning.shareText(r)) { Label("Share this rule", systemImage: "square.and.arrow.up") }
                    Button("Delete", role: .destructive) { model.deleteLearnedRule(r.id) }
                }
            }
        }
        .navigationTitle("Learned from your marks")
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
