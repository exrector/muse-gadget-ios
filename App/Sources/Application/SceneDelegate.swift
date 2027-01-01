import SwiftUI
import UIKit

import CoreMotion

enum PalScreenMode: String, CaseIterable {
    case system, dock, landscape, portrait
    static let key = "PalScreenMode"
    static let lockKey = "PalLockedInterfaceOrientation"
    static let toggleLock = Notification.Name("PalToggleOrientationLock")

    static func lockedMask(_ raw: Int) -> UIInterfaceOrientationMask? {
        switch UIInterfaceOrientation(rawValue: raw) {
        case .portrait: return .portrait
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return nil
        }
    }
    static var pinned: UIInterfaceOrientationMask? {
        lockedMask(UserDefaults.standard.integer(forKey: lockKey))
    }
    static let update = Notification.Name("PalScreenModeChanged")
    static let connection = Notification.Name("PalStandConnected")
    static var current: Self { Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .dock }

    func mask(docked: Bool, physical: PalPhysicalOrientation?, previous: UIInterfaceOrientationMask) -> UIInterfaceOrientationMask {
        let normal = UIInterfaceOrientationMask.allButUpsideDown
        if self == .system || (self == .dock && !docked) { return normal }
        if self == .portrait { return .portrait }
        switch physical {
        case .left: return .landscapeRight
        case .right: return .landscapeLeft
        case .portrait, .upsideDown: if self == .dock { return .portrait }
        case nil: break
        }
        if self == .landscape && !previous.isSubset(of: .landscape) { return .landscape }
        return previous
    }
}

private final class MuseHostingController<Content: View>: UIHostingController<Content> {
    private var mask: UIInterfaceOrientationMask = .allButUpsideDown
    private var docked = false
    private var unlock: Task<Void, Never>?
    private let sensor = CMMotionManager()
    private var candidate: PalPhysicalOrientation?
    private var since = 0.0
    private var physical: PalPhysicalOrientation?

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .phone ? mask : .all
    }

    // The runtime availability check is not enough when compiling against the
    // iOS 18 SDK (Xcode 16): UIKit does not declare this override there.
    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    override var prefersInterfaceOrientationLocked: Bool {
        guard let scene = viewIfLoaded?.window?.windowScene,
              let pinned = PalScreenMode.pinned else { return false }
        return pinned == PalScreenMode.lockedMask(scene.interfaceOrientation.rawValue)
    }
    #endif

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if UIDevice.current.userInterfaceIdiom == .phone { refresh() }
    }

    @objc private func toggleOrientationLock() {
        guard let scene = viewIfLoaded?.window?.windowScene, scene.activationState == .foregroundActive else { return }
        let raw = scene.interfaceOrientation.rawValue
        if PalScreenMode.pinned != nil {
            UserDefaults.standard.removeObject(forKey: PalScreenMode.lockKey)
            mask = .allButUpsideDown
        } else if PalScreenMode.lockedMask(raw) != nil {
            UserDefaults.standard.set(raw, forKey: PalScreenMode.lockKey)
        }
        refresh()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(toggleOrientationLock), name: PalScreenMode.toggleLock, object: nil)
        center.addObserver(self, selector: #selector(stand(_:)), name: PalScreenMode.connection, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: PalScreenMode.update, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(suspendSensor), name: UIApplication.didEnterBackgroundNotification, object: nil)
        refresh()
    }

    @objc private func stand(_ event: Notification) {
        unlock?.cancel()
        if event.object as? Bool == true {
            docked = true
            refresh()
        } else {
            // The vendor BLE connection briefly removes the accessory from DockKit.
            unlock = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
                self?.docked = false
                self?.refresh()
            }
        }
    }

    @objc private func suspendSensor() {
        sensor.stopDeviceMotionUpdates()
        candidate = nil
    }

    @objc private func refresh() {
        let mode = PalScreenMode.current
        if PalScreenMode.pinned == nil && (mode == .landscape || (mode == .dock && docked)) {
            if !sensor.isDeviceMotionActive, sensor.isDeviceMotionAvailable {
                sensor.deviceMotionUpdateInterval = 0.15
                sensor.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
                    guard let self, let sample else { return }
                    let g = sample.gravity
                    let next = PalPhysicalOrientation.resolve(x: g.x, y: g.y)
                    if next != self.candidate { self.candidate = next; self.since = sample.timestamp }
                    guard let next, sample.timestamp - self.since > 0.45, self.physical != next else { return }
                    self.physical = next
                    self.applyMask()
                }
            }
        } else { suspendSensor(); physical = nil }
        applyMask()
    }

    private func applyMask() {
        let next = PalScreenMode.pinned ?? PalScreenMode.current.mask(docked: docked, physical: physical, previous: mask)
        mask = next
        if #available(iOS 16, *) {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) { setNeedsUpdateOfPrefersInterfaceOrientationLocked() }
            #endif
            setNeedsUpdateOfSupportedInterfaceOrientations()
            guard let scene = viewIfLoaded?.window?.windowScene else { return }
            if next != .allButUpsideDown {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: next)) { error in
                    #if DEBUG
                    MuseDockLog.write("screen lock error " + error.localizedDescription)
                    #endif
                }
            }
            #if DEBUG
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak scene] in
                MuseDockLog.write("screen mask=\(next.rawValue) interface=\(scene?.interfaceOrientation.rawValue ?? 0)")
            }
            #endif
        } else { UIViewController.attemptRotationToDeviceOrientation() }
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene,
              let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }

        let window = UIWindow(windowScene: windowScene)
        // iOS 15's TextEditor has no other way to drop its white background.
        UITextView.appearance().backgroundColor = .clear
        // Solid on purpose, like the app's other bars: older devices struggle with blur.
        let tabBar = UITabBarAppearance()
        tabBar.configureWithOpaqueBackground()
        UITabBar.appearance().standardAppearance = tabBar
        UITabBar.appearance().scrollEdgeAppearance = tabBar
        self.window = window
        showRoot(environment: appDelegate.environment)
        window.makeKeyAndVisible()
    }

    func showRoot(environment: AppEnvironment) {
        window?.rootViewController = MuseHostingController(rootView: MuseAppView(environment: environment))
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
        for context in URLContexts { appDelegate.environment.shortcuts.handleCallback(context.url) }
    }
}

