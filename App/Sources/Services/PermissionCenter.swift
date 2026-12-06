import AVFoundation
import CoreBluetooth
import CoreLocation
import CoreMotion
import EventKit
import Foundation
import Network
import UserNotifications

enum AppPermission: CaseIterable, Hashable {
    case bluetooth
    case localNetwork
    case notifications
    case camera
    case microphone
    case location
    case motion
    case calendar
    case reminders

    var title: String {
        switch self {
        case .bluetooth: return "Bluetooth pairing"
        case .localNetwork: return "Local network"
        case .notifications: return "Notifications"
        case .camera: return "Camera"
        case .microphone: return "Microphone"
        case .location: return "Location while in use"
        case .motion: return "Motion sensors"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        }
    }
}

enum PermissionState: String {
    case notDetermined = "Not requested"
    case granted = "Granted"
    case denied = "Denied"
    case restricted = "Restricted"
    case unavailable = "Unavailable"
}

final class PermissionCenter: NSObject {
    private var bluetoothManager: CBPeripheralManager?
    private var bluetoothCompletion: ((PermissionState) -> Void)?
    private lazy var locationManager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        return manager
    }()
    private var locationCompletion: ((PermissionState) -> Void)?
    private var localNetworkBrowser: NWBrowser?
    private var localNetworkService: NetService?
    private var localNetworkCompletion: ((PermissionState) -> Void)?
    private var localNetworkTimeout: DispatchWorkItem?
    private var localNetworkBrowserReady = false
    private var localNetworkServicePublished = false
    private var localNetworkTimedOut = false
    private var localNetworkState: PermissionState
    private var notificationState: PermissionState = .notDetermined
    private var motionManager: CMMotionActivityManager?
    private let eventStore = EKEventStore()

    override init() {
        // iOS has no public API that returns the Local Network privacy state, so the last real
        // probe result is remembered. Tapping the row probes again (no prompt once decided).
        let saved = UserDefaults.standard.string(forKey: Self.localNetworkKey)
        localNetworkState = saved.flatMap(PermissionState.init(rawValue:)) ?? .notDetermined
        super.init()
        refreshNotificationsStatus(completion: nil)
    }

    func refreshNotificationsStatus(completion: ((PermissionState) -> Void)?) {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let mapped: PermissionState
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                mapped = .granted
            case .denied:
                mapped = .denied
            case .notDetermined:
                mapped = .notDetermined
            @unknown default:
                mapped = .unavailable
            }
            DispatchQueue.main.async {
                self?.notificationState = mapped
                completion?(mapped)
            }
        }
    }

    func status(for permission: AppPermission) -> PermissionState {
        switch permission {
        case .bluetooth:
            if #available(iOS 13.1, *) {
                switch CBManager.authorization {
                case .allowedAlways: return .granted
                case .denied: return .denied
                case .restricted: return .restricted
                case .notDetermined: return .notDetermined
                @unknown default: return .unavailable
                }
            }
            return .notDetermined
        case .localNetwork:
            return localNetworkState
        case .notifications:
            return notificationState
        case .camera:
            return map(AVCaptureDevice.authorizationStatus(for: .video))
        case .microphone:
            return map(AVAudioSession.sharedInstance().recordPermission)
        case .location:
            let value: CLAuthorizationStatus
            if #available(iOS 14.0, *) { value = locationManager.authorizationStatus }
            else { value = CLLocationManager.authorizationStatus() }
            switch value {
            case .authorizedAlways, .authorizedWhenInUse: return .granted
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .unavailable
            }
        case .motion:
            switch CMMotionActivityManager.authorizationStatus() {
            case .authorized: return .granted
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .unavailable
            }
        case .calendar:
            if #available(iOS 17.0, *) {
                switch EKEventStore.authorizationStatus(for: .event) {
                case .fullAccess, .writeOnly: return .granted
                case .denied: return .denied
                case .restricted: return .restricted
                case .notDetermined: return .notDetermined
                @unknown default: return .unavailable
                }
            }
            return map(EKEventStore.authorizationStatus(for: .event))
        case .reminders:
            if #available(iOS 17.0, *) {
                switch EKEventStore.authorizationStatus(for: .reminder) {
                case .fullAccess, .writeOnly: return .granted
                case .denied: return .denied
                case .restricted: return .restricted
                case .notDetermined: return .notDetermined
                @unknown default: return .unavailable
                }
            }
            return map(EKEventStore.authorizationStatus(for: .reminder))
        }
    }

    func request(_ permission: AppPermission, completion: @escaping (PermissionState) -> Void) {
        switch permission {
        case .bluetooth:
            let current = status(for: permission)
            guard current == .notDetermined else { completion(current); return }
            bluetoothCompletion = completion
            bluetoothManager = CBPeripheralManager(delegate: self, queue: .main)
        case .localNetwork:
            requestLocalNetwork(completion: completion)
        case .notifications:
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
                self?.refreshNotificationsStatus(completion: completion)
            }
        case .camera:
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async { completion(self.status(for: permission)) }
            }
        case .microphone:
            AVAudioSession.sharedInstance().requestRecordPermission { _ in
                DispatchQueue.main.async { completion(self.status(for: permission)) }
            }
        case .location:
            let current = status(for: permission)
            guard current == .notDetermined else { completion(current); return }
            locationCompletion = completion
            locationManager.requestWhenInUseAuthorization()
        case .motion:
            guard CMMotionActivityManager.isActivityAvailable() else { completion(.unavailable); return }
            let manager = CMMotionActivityManager()
            motionManager = manager
            manager.queryActivityStarting(from: Date(), to: Date(), to: .main) { _, _ in
                completion(self.status(for: permission))
                self.motionManager = nil
            }
        case .calendar:
            if #available(iOS 17.0, *) {
                eventStore.requestFullAccessToEvents { [weak self] granted, _ in
                    DispatchQueue.main.async {
                        completion(granted ? .granted : (self?.status(for: permission) ?? .unavailable))
                    }
                }
            } else {
                eventStore.requestAccess(to: .event) { [weak self] granted, _ in
                    DispatchQueue.main.async {
                        completion(granted ? .granted : (self?.status(for: permission) ?? .unavailable))
                    }
                }
            }
        case .reminders:
            if #available(iOS 17.0, *) {
                eventStore.requestFullAccessToReminders { [weak self] granted, _ in
                    DispatchQueue.main.async {
                        completion(granted ? .granted : (self?.status(for: permission) ?? .unavailable))
                    }
                }
            } else {
                eventStore.requestAccess(to: .reminder) { [weak self] granted, _ in
                    DispatchQueue.main.async {
                        completion(granted ? .granted : (self?.status(for: permission) ?? .unavailable))
                    }
                }
            }
        }
    }

    private func requestLocalNetwork(completion: @escaping (PermissionState) -> Void) {
        localNetworkBrowser?.cancel()
        localNetworkService?.stop()
        localNetworkTimeout?.cancel()
        localNetworkBrowserReady = false
        localNetworkServicePublished = false
        localNetworkCompletion = completion
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let serviceName = "Pal Again permission \(UUID().uuidString)"
        let serviceType = "_pal-local-permission._tcp"
        let browser = NWBrowser(
            for: .bonjour(type: serviceType, domain: "local."),
            using: parameters
        )
        localNetworkBrowser = browser
        browser.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.localNetworkCompletion != nil else { return }
                switch state {
                case .ready:
                    self.localNetworkBrowserReady = true
                    self.completeLocalNetworkProbeIfReady()
                case .waiting:
                    self.finishLocalNetworkRequest(.denied)
                case .failed:
                    self.finishLocalNetworkRequest(.denied)
                default:
                    break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard results.contains(where: { result in
                guard case let .service(name, _, _, _) = result.endpoint else { return false }
                return name == serviceName
            }) else { return }
            DispatchQueue.main.async {
                self?.localNetworkServicePublished = true
                self?.completeLocalNetworkProbeIfReady()
            }
        }
        browser.start(queue: DispatchQueue(label: "MuseGadgetLegacy.local-network-permission"))

        // Browsing and publishing a Bonjour service is Apple's supported way to exercise the
        // Local Network privacy gate. Both operations must succeed before access is shown as allowed.
        let service = NetService(domain: "local.", type: serviceType + ".", name: serviceName, port: 9)
        service.delegate = self
        localNetworkService = service
        service.publish()

        let timeout = DispatchWorkItem { [weak self] in
            self?.localNetworkTimedOut = true
            self?.finishLocalNetworkRequest(.denied)
        }
        localNetworkTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
    }

    static let localNetworkKey = "MuseGadgetLegacy.localNetworkPermission"

    private func finishLocalNetworkRequest(_ state: PermissionState) {
        // A timed-out probe must not erase an earlier confirmed grant.
        if !(state == .denied && localNetworkState == .granted && localNetworkTimedOut) {
            localNetworkState = state
            UserDefaults.standard.set(state.rawValue, forKey: Self.localNetworkKey)
        }
        localNetworkTimedOut = false
        let completion = localNetworkCompletion
        localNetworkCompletion = nil
        localNetworkTimeout?.cancel()
        localNetworkTimeout = nil
        localNetworkBrowser?.cancel()
        localNetworkBrowser = nil
        localNetworkService?.stop()
        localNetworkService?.delegate = nil
        localNetworkService = nil
        completion?(state)
    }

    private func completeLocalNetworkProbeIfReady() {
        guard localNetworkCompletion != nil,
              localNetworkBrowserReady,
              localNetworkServicePublished else { return }
        finishLocalNetworkRequest(.granted)
    }

    private func map(_ status: AVAuthorizationStatus) -> PermissionState {
        switch status {
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .unavailable
        }
    }

    private func map(_ permission: AVAudioSession.RecordPermission) -> PermissionState {
        switch permission {
        case .granted: return .granted
        case .denied: return .denied
        case .undetermined: return .notDetermined
        @unknown default: return .unavailable
        }
    }

    private func map(_ status: EKAuthorizationStatus) -> PermissionState {
        switch status {
        case .authorized, .fullAccess, .writeOnly: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .unavailable
        }
    }
}

extension PermissionCenter: NetServiceDelegate {
    func netServiceDidPublish(_ sender: NetService) {
        guard localNetworkCompletion != nil else { return }
        localNetworkServicePublished = true
        completeLocalNetworkProbeIfReady()
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        // Policy denial normally arrives through NWBrowser. Other publication failures mean the
        // probe could not establish the permission state, so they must never be shown as granted.
        guard localNetworkCompletion != nil else { return }
        finishLocalNetworkRequest(.denied)
    }
}

extension PermissionCenter: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard let completion = bluetoothCompletion else { return }
        bluetoothCompletion = nil
        completion(status(for: .bluetooth))
        bluetoothManager = nil
    }
}

extension PermissionCenter: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard let completion = locationCompletion else { return }
        locationCompletion = nil
        completion(status(for: .location))
    }

    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        guard #unavailable(iOS 14.0), let completion = locationCompletion else { return }
        locationCompletion = nil
        completion(self.status(for: .location))
    }
}

