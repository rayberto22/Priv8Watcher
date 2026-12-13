import CoreLocation
import Foundation
import UIKit
import WatcherCore

/// Where the car is, for stamping hits and for the speed gate. While a drive runs it also keeps Watcher
/// alive in the background (location background mode). The demo version moves along a straight line.
@MainActor
protocol LocationSource: AnyObject {
    var onUpdate: ((GeoPoint) -> Void)? { get set }
    /// Every fix, drive or not (the camera list follows where you are).
    var onFix: ((GeoPoint) -> Void)? { get set }
    var latest: GeoPoint? { get }
    /// One fix now, with no drive running (needs the app open, or "Always").
    func requestOneFix()
    var authorizationText: String { get }
    func start()
    func stop()
    /// Parked for a long time: coarser, cheaper updates (the drive keeps running).
    func setLowPower(_ on: Bool)

    /// After a drive: called once the phone is about 200 m from where the drive ended. iOS relaunches Watcher for
    /// it, so it works with the app closed. Needs "Always" location.
    var onDeparture: (() -> Void)? { get set }
    var canWatchDeparture: Bool { get }
    func watchDeparture(from point: GeoPoint)
    /// At launch: listen again for a departure watch set before (the event may be why iOS launched the app).
    func resumeDepartureWatch()
    func cancelDepartureWatch()
}

@MainActor
final class LocationTracker: NSObject, LocationSource, CLLocationManagerDelegate {
    var onUpdate: ((GeoPoint) -> Void)?
    var onFix: ((GeoPoint) -> Void)?
    private(set) var latest: GeoPoint?
    private let manager = CLLocationManager()
    private var backgroundSession: CLBackgroundActivitySession?
    private var running = false
    var onDeparture: (() -> Void)?
    /// One CLMonitor per name may exist at a time: created once, shared.
    private lazy var departureMonitor = Task { await CLMonitor(Self.monitorName) }
    private var listening: Task<Void, Never>?
    /// Which listening task is the current one (an ended one must not clear its successor).
    private var listeningRound = 0
    private static let monitorName = "WatcherDeparture"   // letters and digits only: CLMonitor aborts on anything else
    private static let departureID = "LeftDriveEnd"
    private let log = Log("Location")

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 10
        manager.pausesLocationUpdatesAutomatically = false
    }

    var authorizationText: String {
        switch manager.authorizationStatus {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "While using (tap to allow Always)"
        case .denied, .restricted: return "Off — hits won't have a location"
        case .notDetermined: return "Not asked yet"
        @unknown default: return "Unknown"
        }
    }

    func requestPermission() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        default: break
        }
    }

    func start() {
        guard !running else {
            // Started from the background earlier (where the session does nothing): make it now, in the foreground.
            if UIApplication.shared.applicationState == .active {
                backgroundSession?.invalidate()
                backgroundSession = CLBackgroundActivitySession()
            }
            return
        }
        running = true
        setLowPower(false)
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        // allowsBackgroundLocationUpdates needs the `location` background mode (it is in Info.plist).
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        // With only When-In-Use permission, this session is what lets updates continue in the background.
        // It must be created while the app is in the foreground; from the background it simply does nothing.
        backgroundSession = CLBackgroundActivitySession()
    }

    func requestOneFix() {
        guard !running else { return }   // a drive is running: fixes are coming anyway
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.desiredAccuracy = kCLLocationAccuracyKilometer
            manager.requestLocation()
        default: break
        }
    }

    func setLowPower(_ on: Bool) {
        manager.desiredAccuracy = on ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = on ? 100 : 10
    }

    func stop() {
        running = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        backgroundSession?.invalidate()
        backgroundSession = nil
    }

    // MARK: departure watch (re-arms auto-start after a drive)

    var canWatchDeparture: Bool { manager.authorizationStatus == .authorizedAlways }

    func watchDeparture(from p: GeoPoint) {
        guard canWatchDeparture else { return }
        let monitor = departureMonitor
        Task {
            let m = await monitor.value
            await m.remove(Self.departureID)
            await m.add(CLMonitor.CircularGeographicCondition(center: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude),
                                                              radius: 200),
                        identifier: Self.departureID, assuming: .satisfied)
        }
        listenForDeparture()
    }

    func resumeDepartureWatch() { listenForDeparture() }

    func cancelDepartureWatch() {
        stopListeningForDeparture()
        guard canWatchDeparture else { return }   // without "Always" none was set, and asking would wake location
        let monitor = departureMonitor
        Task { await monitor.value.remove(Self.departureID) }
    }

    /// The watch only works with "Always", so without it no monitor is made and nothing waits on one (waiting on a
    /// monitor's events is itself a use of location). Only between drives.
    private func listenForDeparture() {
        guard canWatchDeparture, listening == nil else { return }
        listeningRound += 1
        let round = listeningRound
        let monitor = departureMonitor
        listening = Task { [weak self] in
            let m = await monitor.value
            do {
                for try await e in await m.events where e.identifier == Self.departureID && e.state == .unsatisfied {
                    guard !Task.isCancelled else { break }
                    self?.log.notice("departure watch: the car left the place the last drive ended")
                    await m.remove(Self.departureID)
                    self?.onDeparture?()
                }
            } catch is CancellationError {
            } catch {
                self?.log.error("departure watch stopped: \(error.localizedDescription)")
            }
            if self?.listeningRound == round { self?.listening = nil }
        }
    }

    private func stopListeningForDeparture() {
        listening?.cancel()
        listening = nil
        listeningRound += 1
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // A failed fix has a negative accuracy. And when updates start, iOS can hand over a fix cached minutes ago:
        // good enough to choose which camera areas to keep, but not where the car is now.
        guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        let fresh = l.timestamp.timeIntervalSinceNow > -30
        let p = GeoPoint(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude,
                         speed: l.speed >= 0 ? l.speed : nil, accuracy: l.horizontalAccuracy,
                         course: l.course >= 0 && l.courseAccuracy >= 0 && l.courseAccuracy < 45 ? l.course : nil)
        MainActor.assumeIsolated {
            if fresh {
                latest = p
                onUpdate?(p)
            }
            onFix?(p)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Log("Location").notice("location permission: \(manager.authorizationStatus.rawValue) (0 not asked, 2 off, 3 always, 4 while using)")
        let always = manager.authorizationStatus == .authorizedAlways
        MainActor.assumeIsolated { if !always { stopListeningForDeparture() } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Log("Location").error("location error: \(error.localizedDescription)")
    }
}

/// Demo: drives east at 15 m/s (about 34 mph) from a fixed point.
@MainActor
final class DemoLocationSource: LocationSource {
    var onUpdate: ((GeoPoint) -> Void)?
    var onFix: ((GeoPoint) -> Void)?
    static let origin = GeoPoint(latitude: 37.3349, longitude: -122.0090)
    func requestOneFix() { if task == nil { onFix?(latest ?? Self.origin) } }
    private(set) var latest: GeoPoint?
    let authorizationText = "Demo (simulated drive)"
    private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        let start = Date()
        task = Task { [weak self] in
            while !Task.isCancelled {
                let t = Date().timeIntervalSince(start)
                let p = GeoPoint(latitude: Self.origin.latitude, longitude: Self.origin.longitude + t * 15 / 88_000, speed: 15,
                                 accuracy: 5, course: 90)
                self?.latest = p
                self?.onUpdate?(p)
                self?.onFix?(p)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }
    func setLowPower(_ on: Bool) {}
    var onDeparture: (() -> Void)?
    let canWatchDeparture = false
    func watchDeparture(from point: GeoPoint) {}
    func resumeDepartureWatch() {}
    func cancelDepartureWatch() {}
}
