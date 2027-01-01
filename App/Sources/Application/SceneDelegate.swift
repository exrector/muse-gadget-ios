import SwiftUI
import UIKit

import CoreMotion
#if DEBUG && PAL_TINYASR_PROBE
import AVFoundation
import Vision
import CoreML
import ImageIO
#if canImport(DockKit)
import DockKit
#endif
#endif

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
        #if DEBUG && PAL_TINYASR_PROBE
        if ProcessInfo.processInfo.arguments.contains("--pal-rgbd-lab"), #available(iOS 17.0, *) {
            window.rootViewController = UIHostingController(rootView: PalRGBDLab(exit:{ [weak self] in
                self?.showRoot(environment:appDelegate.environment)
            }))
            window.makeKeyAndVisible()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--pal-neural-probe") {
            window.rootViewController = UIHostingController(rootView: VStack(spacing:12) {
                Text("Neural Engine • тест").font(.title.bold())
                Text("Локальный тест Vision и Core ML на искусственных изображениях. Камера и моторы не используются.")
                    .multilineTextAlignment(.center)
                Button("Вернуться в Pal Again") { [weak self] in self?.showRoot(environment:appDelegate.environment) }
            }.padding())
            window.makeKeyAndVisible()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--pal-tinyasr-live") {
            window.rootViewController = UIHostingController(rootView: PalTinyLiveLab(exit: { [weak self] in
                self?.showRoot(environment: appDelegate.environment)
            }))
            window.makeKeyAndVisible()
            return
        }
        #endif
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


#if DEBUG && PAL_TINYASR_PROBE
private let tinyLiveText = "Сегодня первое января. Я проверяю, как робот слышит обычную русскую речь. На столе лежат книга, ключи и чашка. Не поворачивайся. Полное согласие."
private final class PalTinyLiveWorker {
    let queue = DispatchQueue(label:"pal.tinyasr.live", qos:.userInitiated)
    private var model:OpaquePointer?
    private var decoder:OpaquePointer?
    private var words:[String]=[]
    private var partials=0, eous=0, audioFrames=0, dropped=0
    private var calls=0, maxComputeMS:Double=0, sumComputeMS:Double=0
    private var lastCommitAt:Double?
    private var firstCommitAt:Double?
    private var captureStart=0.0, modelLoadMS=0.0
    private let id=UUID().uuidString
    private let cache:URL
    private var status="waiting"
    private var inputRate=0.0, inputChannels=0
    private var inputPort=""
    init() {
        cache=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
    }
    private func write(_ error:String?=nil) {
        var data:[String:Any]=["session":id,"status":status,"expected":tinyLiveText,
            "text":words.joined(separator:" "),"final_words":words.count,
            "partial_events":partials,"eou_events":eous,"audio_ms":audioFrames/16,
            "dropped_buffers":dropped,"model_load_ms":Int(modelLoadMS),
            "compute_calls":calls,"compute_ms":sumComputeMS,"max_call_ms":maxComputeMS,
            "first_commit_ms":firstCommitAt.map{Int($0*1000)} as Any? ?? NSNull(),
            "last_commit_ms":lastCommitAt.map{Int($0*1000)} as Any? ?? NSNull(),
            "raw_audio_saved":false,"test_only":true,"input_rate":inputRate,"input_channels":inputChannels,"input_port":inputPort]
        if let error { data["error"]=error }
        if let b=try? JSONSerialization.data(withJSONObject:data,options:[.prettyPrinted,.sortedKeys]) {
            try? b.write(to:cache.appendingPathComponent("PalTinyASRLive.json"),options:.atomic)
        }
    }
    func prepare(_ done:@escaping (String?)->Void) {
        queue.async {
            self.status="loading"; self.write()
            var e=[CChar](repeating:0,count:1024)
            let root=self.cache.appendingPathComponent("PalTinyASRFixtures")
            let t=ProcessInfo.processInfo.systemUptime
            self.model=root.appendingPathComponent("en-ru-uk.tzf").path.withCString { m in
                root.appendingPathComponent("silero_vad.onnx").path.withCString { v in
                    tinyasr_load_file(m,v,&e,e.count)
                }
            }
            self.modelLoadMS=(ProcessInfo.processInfo.systemUptime-t)*1000
            guard let m=self.model else { self.fail(String(cString:e)); done(String(cString:e));return }
            tinyasr_set_threads(m,1)
            self.decoder="ru".withCString {tinyasr_session_new(m,$0,nil,4,0,&e,e.count)}
            guard self.decoder != nil else {self.fail(String(cString:e));done(String(cString:e));return}
            self.status="ready";self.write();done(nil)
        }
    }
    func began(rate:Double,channels:Int,port:String) {
        queue.async {
            self.inputRate=rate;self.inputChannels=channels;self.inputPort=port
            self.captureStart=ProcessInfo.processInfo.systemUptime
            self.status="recording";self.write()
            self.process([Float](repeating:0,count:3200),actual:false)
        }
    }
    func enqueue(_ samples:[Float]) {
        queue.async { if self.status=="recording" { self.process(samples,actual:true) } }
    }
    func droppedBuffer() {queue.async {self.dropped+=1}}
    private func process(_ samples:[Float],actual:Bool) {
        guard let decoder else{return}
        if actual{audioFrames+=samples.count}
        let t=ProcessInfo.processInfo.systemUptime
        samples.withUnsafeBufferPointer { p in consume(tinyasr_session_push(decoder,p.baseAddress,p.count)) }
        let ms=(ProcessInfo.processInfo.systemUptime-t)*1000
        calls+=1;sumComputeMS+=ms;maxComputeMS=max(maxComputeMS,ms)
    }
    private func consume(_ ptr:UnsafePointer<CChar>?) {
        guard let ptr, let events=(try? JSONSerialization.jsonObject(with:Data(String(cString:ptr).utf8))) as? [[String:Any]] else{return}
        var changed=false
        for e in events {
            switch e["type"] as? String {
            case "partial":partials+=1
            case "eou":eous+=1
            case "commit","replace":
                let w=(e["words"] as? [[String:Any]] ?? []).compactMap{$0["text"] as? String}
                if e["type"] as? String == "replace"{words=w}else{words+=w}
                if !w.isEmpty{
                    let t=ProcessInfo.processInfo.systemUptime-captureStart
                    if firstCommitAt==nil{firstCommitAt=t}
                    lastCommitAt=t;changed=true
                }
            default:break
            }
        }
        if changed{write()}
    }
    func stop(_ reason:String, done:@escaping(String)->Void) {
        queue.async {
            guard self.status=="recording" else { self.release(); done(self.words.joined(separator:" "));return }
            self.process([Float](repeating:0,count:9600),actual:false)
            if let d=self.decoder{self.consume(tinyasr_session_finish(d))}
            self.status="complete:"+reason;self.write()
            self.release();done(self.words.joined(separator:" "))
        }
    }
    func cancel(_ error:String) {queue.async{self.fail(error)}}
    private func fail(_ error:String){status="error";write(error);release()}
    private func release(){if let d=decoder{tinyasr_session_free(d)};decoder=nil;if let m=model{tinyasr_free(m)};model=nil}
}
@MainActor private final class PalTinyLiveController:ObservableObject {
    @Published var state="Готов к тесту"
    @Published var text=""
    @Published var active=false
    @Published var busy=false
    @Published var remaining=25
    private var engine:AVAudioEngine?
    private var worker:PalTinyLiveWorker?
    private var timer:Timer?
    private var tapped=false
    private var generation=UUID()
    func start(){
        guard !active && !busy else{return}
        let g=UUID();generation=g;busy=true;text="";state="Загрузка модели…";remaining=25
        let w=PalTinyLiveWorker();worker=w
        AVAudioSession.sharedInstance().requestRecordPermission{granted in
            DispatchQueue.main.async {
                guard self.generation==g else{return}
                guard granted else{self.busy=false;self.state="Нет разрешения на микрофон";w.cancel("microphone_denied");return}
                w.prepare{error in DispatchQueue.main.async {
                    guard self.generation==g else{w.cancel("cancelled");return}
                    if let error{self.busy=false;self.state=error;return}
                    self.beginAudio(w)
                }}
            }
        }
    }
    private func beginAudio(_ w:PalTinyLiveWorker){
        guard UIApplication.shared.applicationState == .active else { busy=false;state="Тест отменён: приложение не активно";w.cancel("inactive_before_start");return }
        let e=AVAudioEngine()
        do{
            let audio=AVAudioSession.sharedInstance()
            try audio.setCategory(.record,mode:.measurement,options:[])
            try audio.setActive(true)
            let input=e.inputNode
            let source=input.outputFormat(forBus:0)
            guard source.sampleRate>0,source.channelCount>0,
                  let dest=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:16000,channels:1,interleaved:false),
                  let converter=AVAudioConverter(from:source,to:dest) else{throw NSError(domain:"PalTinyLive",code:1)}
            w.began(rate:source.sampleRate,channels:Int(source.channelCount),port:audio.currentRoute.inputs.first?.portType.rawValue ?? "unknown")
            input.installTap(onBus:0,bufferSize:2048,format:source){buf,_ in
                let capacity=AVAudioFrameCount(ceil(Double(buf.frameLength)*16000/source.sampleRate))+64
                guard let out=AVAudioPCMBuffer(pcmFormat:dest,frameCapacity:capacity) else {w.droppedBuffer();return}
                var supplied=false
                var error:NSError?
                let s=converter.convert(to:out,error:&error){_,status in
                    if supplied{status.pointee = .noDataNow;return nil}
                    supplied=true;status.pointee = .haveData;return buf
                }
                if s == .error || error != nil{w.droppedBuffer();return}
                if let channel=out.floatChannelData?[0],out.frameLength>0{
                    w.enqueue(Array(UnsafeBufferPointer(start:channel,count:Int(out.frameLength))))
                }
            }
            tapped=true;engine=e;e.prepare();try e.start()
            active=true;busy=false;state="🔴 ГОВОРИТЕ — запись идёт"
            timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in
                DispatchQueue.main.async {
                    guard let self,self.active else{return}
                    self.remaining-=1
                    if self.remaining<=0{self.stop("timeout")}
                }
            }
        }catch{
            if tapped{e.inputNode.removeTap(onBus:0);tapped=false}
            e.stop();engine=nil;try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            busy=false;active=false;state="Ошибка микрофона: \(error.localizedDescription)";w.cancel("audio_start_failed")
        }
    }
    func stop(_ reason:String){
        guard active || busy else{return}
        if !active {
            generation=UUID();worker?.cancel("cancelled");busy=false;state="Отменено";return
        }
        timer?.invalidate();timer=nil
        if let e=engine{if tapped{e.inputNode.removeTap(onBus:0);tapped=false};e.stop()}
        engine=nil;try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        active=false;busy=true;state="Завершение распознавания…"
        worker?.stop(reason){out in DispatchQueue.main.async {self.text=out;self.busy=false;self.state="Готово. Запись завершена."}}
    }
}
private struct PalTinyLiveLab:View {
    let exit:()->Void
    @StateObject private var test=PalTinyLiveController()
    @Environment(\.scenePhase) private var scenePhase
    var body:some View{
        ScrollView{
            VStack(spacing:14){
                Text("TinyASR • живой тест").font(.title2.bold())
                Text("Читай текст в обычном темпе. Только локальное распознавание; робот не двигается.").font(.subheadline)
                Text(tinyLiveText).font(.title3).padding().frame(maxWidth: .infinity,alignment:.leading)
                    .background(Color.secondary.opacity(0.12)).cornerRadius(12)
                Text(test.state).font(.headline)
                if test.active {Text("Осталось: \(test.remaining) с").font(.title3.monospacedDigit())}
                HStack(spacing:20){
                    Button("Старт"){test.start()}.buttonStyle(.borderedProminent).disabled(test.active || test.busy)
                    Button("Стоп"){test.stop("button")}.buttonStyle(.bordered).disabled(!test.active)
                    Button("Закрыть"){exit()}.buttonStyle(.bordered).disabled(test.active || test.busy)
                }
                if !test.text.isEmpty {Text("Результат").font(.headline);Text(test.text).textSelection(.enabled)}
            }.padding()
        }.onChange(of:scenePhase){p in if p != .active && test.active{test.stop("inactive")}}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){_ in if test.active{test.stop("interruption")}}
    }
}
#endif

#if DEBUG && PAL_TINYASR_PROBE
@available(iOS 17.0,*)
private final class PalRGBDSession:NSObject,AVCaptureDataOutputSynchronizerDelegate {
    let queue=DispatchQueue(label:"pal.rgbd.perception.lab",qos:.userInitiated)
    private let session=AVCaptureSession()
    private let rgb=AVCaptureVideoDataOutput()
    private let depth=AVCaptureDepthDataOutput()
    private var synchronizer:AVCaptureDataOutputSynchronizer?
    private var rotation:AVCaptureDevice.RotationCoordinator?
    private var rows=[[String:Any]]()
    private var semantic=PalPerceptionPolicy()
    private var semanticEvents=[[String:Any]]()
    private var lastEventName=""
    private var started=0.0,lastSample=0.0,lastPose=0.0
    private var total=0,drops=0
    private var active=false
    private var config=[String:Any]()
    private let id=UUID().uuidString
    var onRow:((String,Int)->Void)?
    private var deadline:DispatchWorkItem?
    private let file=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("PalRGBDProbe.json")
    private func write(_ status:String,error:String?=nil){
        var result:[String:Any]=["session":id,"status":status,"frames":total,"dropped_pairs":drops,"samples":rows,"events":semanticEvents,"config":config,"raw_media_saved":false]
        if let error{result["error"]=error}
        if let b=try? JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]){try? b.write(to:file,options:.atomic)}
    }
    func start(done:@escaping(String?)->Void,finished:@escaping()->Void){
        queue.async{
            self.write("loading")
            guard let camera=AVCaptureDevice.default(.builtInTrueDepthCamera,for:.video,position:.front) else{self.write("error",error:"TrueDepth unavailable");done("TrueDepth недоступен");return}
            do{
                let input=try AVCaptureDeviceInput(device:camera)
                self.session.beginConfiguration()
                self.session.sessionPreset = .inputPriority
                guard self.session.canAddInput(input) else{
                    self.session.commitConfiguration();throw NSError(domain:"RGBD input",code:1)
                }
                self.session.addInput(input)
                // Choose a modest RGB size and the highest matching depth resolution with floating-point metres.
                let pairs:[(AVCaptureDevice.Format,AVCaptureDevice.Format)] = camera.formats.flatMap{v in
                    v.supportedDepthDataFormats.filter{f in
                        let t=CMFormatDescriptionGetMediaSubType(f.formatDescription)
                        return t==kCVPixelFormatType_DepthFloat16 || t==kCVPixelFormatType_DepthFloat32
                    }.map{(v,$0)}
                }
                let sorted=pairs.sorted{a,b in
                    func score(_ p:(AVCaptureDevice.Format,AVCaptureDevice.Format))->Int{
                        let v=CMVideoFormatDescriptionGetDimensions(p.0.formatDescription),d=CMVideoFormatDescriptionGetDimensions(p.1.formatDescription)
                        let w=Int(v.width),h=Int(v.height)
                        // Prefer 640×480 or 1280×720 with matched aspect, then depth resolution.
                        let aspectPenalty=Int(abs(Double(w)/Double(h)-Double(d.width)/Double(d.height))*10000)
                        return abs(w-640)*100 + aspectPenalty*10 - Int(d.width)/2
                    }
                    return score(a)<score(b)
                }
                guard let pair=sorted.first else{self.session.commitConfiguration();throw NSError(domain:"TrueDepth formats",code:2)}
                do{
                    try camera.lockForConfiguration();camera.activeFormat=pair.0;camera.activeDepthDataFormat=pair.1;camera.unlockForConfiguration()
                }catch{self.session.commitConfiguration();throw error}
                guard self.session.canAddOutput(self.rgb) else {self.session.commitConfiguration();throw NSError(domain:"RGB output",code:3)}
                self.session.addOutput(self.rgb)
                guard self.session.canAddOutput(self.depth) else {self.session.commitConfiguration();throw NSError(domain:"Depth output",code:4)}
                self.session.addOutput(self.depth)
                self.rgb.alwaysDiscardsLateVideoFrames=true
                self.rgb.videoSettings=[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
                self.depth.alwaysDiscardsLateDepthData=true
                self.depth.isFilteringEnabled=true
                for output in [self.rgb as AVCaptureOutput,self.depth as AVCaptureOutput]{
                    if let c=output.connection(with:.video){
                        if c.isVideoMirroringSupported{c.automaticallyAdjustsVideoMirroring=false;c.isVideoMirrored=false}
                        if c.isVideoRotationAngleSupported(0){c.videoRotationAngle=0}
                    }
                }
                self.rotation=AVCaptureDevice.RotationCoordinator(device:camera,previewLayer:nil)
                self.synchronizer=AVCaptureDataOutputSynchronizer(dataOutputs:[self.rgb,self.depth])
                self.synchronizer?.setDelegate(self,queue:self.queue)
                self.session.commitConfiguration()
                let v=CMVideoFormatDescriptionGetDimensions(pair.0.formatDescription),d=CMVideoFormatDescriptionGetDimensions(pair.1.formatDescription)
                self.config=["selected_rgb":[v.width,v.height],"selected_depth":[d.width,d.height],"camera":"front_true_depth","depth_filter":true,"motor_commands":false]
                self.started=ProcessInfo.processInfo.systemUptime;self.active=true
                self.session.startRunning()
                guard self.session.isRunning else{self.active=false;self.write("error",error:"capture_not_running");done("Камера не запустилась");return}
                self.write("recording");done(nil)
                let timeout=DispatchWorkItem{[weak self] in guard let self,self.active else{return};self.stopOnQueue("timeout");finished()}
                self.deadline=timeout;self.queue.asyncAfter(deadline:.now()+35,execute:timeout)
            }catch{
                self.active=false;self.write("error",error:String(describing:error));done(error.localizedDescription)
            }
        }
    }
    func stop(_ reason:String,done:@escaping()->Void){queue.async{self.stopOnQueue(reason);done()}}
    private func stopOnQueue(_ reason:String){
        guard active else{return};active=false;deadline?.cancel();deadline=nil
        synchronizer?.setDelegate(nil,queue:nil);synchronizer=nil
        if session.isRunning{session.stopRunning()}
        write("complete:"+reason)
    }
    private func preferANE(_ r:VNRequest)->Bool{
        guard let stage=try? r.supportedComputeStageDevices else{return false}
        var selected=false
        for (s,ds) in stage{
            if let ane=ds.first(where:{if case .neuralEngine=$0{return true};return false}){
                r.setComputeDevice(ane,for:s);selected=true
            }
        }
        return selected
    }
    private func measure(_ rect:CGRect,map:CVPixelBuffer)->[String:Any]{
        let w=CVPixelBufferGetWidth(map),h=CVPixelBufferGetHeight(map)
        guard w>0,h>0,CVPixelBufferLockBaseAddress(map,.readOnly)==kCVReturnSuccess else{return ["range":"unknown"]}
        defer{CVPixelBufferUnlockBaseAddress(map,.readOnly)}
        guard let base=CVPixelBufferGetBaseAddress(map) else{return ["range":"unknown"]}
        // Vision normalized upright lower-left coordinates -> upright depth map upper-left.
        // Sample central face only, not the whole frame; no assumed depth on missing pixels.
        let cx=Int(rect.midX*CGFloat(w)),cy=Int((1-rect.midY)*CGFloat(h))
        let rx=max(3,min(12,Int(rect.width*CGFloat(w)*0.20))),ry=max(3,min(12,Int(rect.height*CGFloat(h)*0.20)))
        let x0=max(0,cx-rx),x1=min(w-1,cx+rx),y0=max(0,cy-ry),y1=min(h-1,cy+ry)
        guard x0<=x1,y0<=y1 else{return ["range":"unknown"]}
        let total=(x1-x0+1)*(y1-y0+1)
        var vals=[Float]();vals.reserveCapacity(total)
        for y in y0...y1{
            let line=base.advanced(by:y*CVPixelBufferGetBytesPerRow(map)).assumingMemoryBound(to:Float.self)
            for x in x0...x1{let a=line[x];if a.isFinite && a>0{vals.append(a)}}
        }
        let valid=Double(vals.count)/Double(total)
        guard vals.count>=25,valid>=0.5 else{return ["range":"unknown","valid_fraction":valid,"valid_samples":vals.count]}
        vals.sort();return ["range":"measured","distance_m":Double(vals[vals.count/2]),"valid_fraction":valid,"valid_samples":vals.count,"iqr_m":Double(vals[vals.count*3/4]-vals[vals.count/4])]
    }
    func dataOutputSynchronizer(_ synchronizer:AVCaptureDataOutputSynchronizer,didOutput collection:AVCaptureSynchronizedDataCollection){
        guard active else{return};total+=1
        guard let v=collection.synchronizedData(for:rgb) as? AVCaptureSynchronizedSampleBufferData,
              let d=collection.synchronizedData(for:depth) as? AVCaptureSynchronizedDepthData,
              !v.sampleBufferWasDropped,!d.depthDataWasDropped,let image=CMSampleBufferGetImageBuffer(v.sampleBuffer) else{drops+=1;return}
        let now=ProcessInfo.processInfo.systemUptime
        guard now-lastSample>=0.50 else{return};lastSample=now
        let outputRotation=rgb.connection(with:.video)?.videoRotationAngle ?? 0
        let depthRotation=depth.connection(with:.video)?.videoRotationAngle ?? 0
        let vMirror=rgb.connection(with:.video)?.isVideoMirrored ?? false
        let dMirror=depth.connection(with:.video)?.isVideoMirrored ?? false
        let target=rotation?.videoRotationAngleForHorizonLevelCapture ?? 0
        let angle=Double(target-outputRotation)
        guard angle.isFinite else{return}
        let turns=(Int((angle.truncatingRemainder(dividingBy:360)/90).rounded())%4+4)%4
        let orientations:[CGImagePropertyOrientation]=vMirror ? [.upMirrored,.leftMirrored,.downMirrored,.rightMirrored] : [.up,.right,.down,.left]
        let ori=orientations[turns]
        let data=d.depthData.converting(toDepthDataType:kCVPixelFormatType_DepthFloat32)
        let oriented=data.applyingExifOrientation(ori)
        let map=oriented.depthDataMap
        let dw=CVPixelBufferGetWidth(map),dh=CVPixelBufferGetHeight(map)
        let rotated=turns%2 != 0
        let vw=rotated ? CVPixelBufferGetHeight(image):CVPixelBufferGetWidth(image)
        let vh=rotated ? CVPixelBufferGetWidth(image):CVPixelBufferGetHeight(image)
        let aspectOK=vw>0 && vh>0 && dw>0 && dh>0 && abs(Double(vw)/Double(vh)-Double(dw)/Double(dh))<0.05
        let aligned=aspectOK && abs(outputRotation-depthRotation)<1 && vMirror==dMirror
        let delta=abs(CMTimeGetSeconds(CMTimeSubtract(v.timestamp,d.timestamp)))*1000
        var row:[String:Any]=["t_s":now-started,"rgb_px":[vw,vh],"depth_px":[dw,dh],"orientation":ori.rawValue,"aligned":aligned,
            "accuracy":data.depthDataAccuracy == .absolute ? "absolute":"relative","rgb_depth_timestamp_delta_ms":delta.isFinite ? delta as Any:NSNull()]
        let t=ProcessInfo.processInfo.systemUptime
        let face=VNDetectFaceRectanglesRequest();row["face_ane_requested"]=preferANE(face)
        let handler=VNImageRequestHandler(cvPixelBuffer:image,orientation:ori,options:[:])
        do{
            try handler.perform([face])
            row["faces"]=face.results?.count ?? 0
            row["face_regions"]=(face.results ?? []).prefix(5).map{f->[String:Any] in
                let b=f.boundingBox
                var info:[String:Any]=["center_x":b.midX,"center_y":b.midY,"confidence":f.confidence]
                if aligned,data.depthDataAccuracy == .absolute {info.merge(measure(b,map:map)){_,n in n}}
                else{info["range"]="unknown"}
                return info
            }
        }catch{row["face_error"]=String(describing:error)}
        if now-lastPose>=1.0,ProcessInfo.processInfo.thermalState.rawValue<ProcessInfo.ThermalState.serious.rawValue{
            lastPose=now
            let hand=VNDetectHumanHandPoseRequest();hand.maximumHandCount=2;row["hand_ane_requested"]=preferANE(hand)
            do{try handler.perform([hand]);row["hands"]=hand.results?.count ?? 0}catch{row["hand_error"]=String(describing:error)}
            let body=VNDetectHumanBodyPoseRequest();row["body_ane_requested"]=preferANE(body)
            do{try handler.perform([body]);row["bodies"]=body.results?.count ?? 0}catch{row["body_error"]=String(describing:error)}
        }
        row["compute_ms"]=(ProcessInfo.processInfo.systemUptime-t)*1000
        let regions=row["face_regions"] as? [[String:Any]] ?? []
        let meters=regions.compactMap{$0["distance_m"] as? Double}.min()
        let validRange:Double? = (row["faces"] as? Int)==1 && delta.isFinite && delta<=80 && aligned && data.depthDataAccuracy == .absolute ? meters:nil
        let fresh = PalPerceptionObservation(uptime:now-started,faces:row["faces"] as? Int,bodies:row["bodies"] as? Int,hands:row["hands"] as? Int,faceDistanceMeters:validRange)
        let events=semantic.observe(fresh)
        for e in events{
            let route=PalLocalTriggerRouter.perceptionEvent(e.kind,entries:[],bindings:[])
            semanticEvents.append(["kind":e.kind.rawValue,"t_s":e.uptime,"distance_m":e.distanceMeters as Any? ?? NSNull(),"route":String(describing:route),"executed":false])
            lastEventName=e.kind.rawValue
        }
        row["person_visibility"]=semantic.personVisibility.rawValue;row["hand_visibility"]=semantic.handVisibility.rawValue
        rows.append(row);write("recording")
        let message="Лица: \(row["faces"] ?? 0) · Дистанция: "+(meters.map{String(format:"%.2f м",$0)} ?? "неизвестна")+(row["hands"].map{" · Руки: \($0)"} ?? "")
        onRow?(message+(lastEventName.isEmpty ? "" : "\nСобытие: "+lastEventName),rows.count)
    }
}
@available(iOS 17.0,*)
@MainActor private final class PalRGBDController:ObservableObject {
    @Published var state="Готов к локальному тесту"
    @Published var observation=""
    @Published var active=false
    @Published var busy=false
    @Published var remaining=35
    @Published var count=0
    private var worker:PalRGBDSession?
    private var timer:Timer?
    private var trackingWasEnabled=false
    private var trackingChanged=false
    func start(){
        guard !active && !busy else{return};busy=true;remaining=35;count=0;observation="";state="Подготовка камеры…"
        Task{ @MainActor in
            let permission:Bool
            switch AVCaptureDevice.authorizationStatus(for:.video){
            case .authorized:permission=true
            case .notDetermined:permission=await AVCaptureDevice.requestAccess(for:.video)
            default:permission=false
            }
            guard permission,UIApplication.shared.applicationState == .active else{busy=false;state="Нет разрешения или приложение не активно";return}
            #if canImport(DockKit)
            trackingWasEnabled=DockAccessoryManager.shared.isSystemTrackingEnabled
            if trackingWasEnabled {
                do{try await DockAccessoryManager.shared.setSystemTrackingEnabled(false);trackingChanged=true}
                catch{busy=false;state="Не удалось отключить системное слежение для теста";return}
            }
            #endif
            guard UIApplication.shared.applicationState == .active else{finish("inactive");return}
            let w=PalRGBDSession();worker=w
            w.onRow={[weak self] text,n in DispatchQueue.main.async{self?.observation=text;self?.count=n}}
            w.start(done:{[weak self] error in DispatchQueue.main.async{
                guard let self else{return}
                if let error{self.finish("Ошибка: "+error);return}
                if UIApplication.shared.applicationState != .active {self.finish("inactive");return}
                self.busy=false;self.active=true;self.state="🟢 Камера работает локально"
                self.timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in DispatchQueue.main.async{guard let self,self.active else{return};self.remaining-=1;if self.remaining<=0{self.finish("timeout")}}}
            }},finished:{[weak self] in DispatchQueue.main.async{self?.finish("timeout")}})
        }
    }
    func finish(_ reason:String){
        guard busy || active,state != "Останавливаю камеру…" else{return}
        timer?.invalidate();timer=nil;active=false;busy=true;state="Останавливаю камеру…"
        let done:()->Void = {[weak self] in DispatchQueue.main.async{
            guard let self else{return}
            Task{ @MainActor in
                #if canImport(DockKit)
                if self.trackingChanged {try? await DockAccessoryManager.shared.setSystemTrackingEnabled(self.trackingWasEnabled);self.trackingChanged=false}
                #endif
                self.busy=false;self.state=reason.hasPrefix("Ошибка") ? reason:"Тест завершён"
            }
        }}
        if let w=worker{w.stop(reason,done:done)}else{done()}
    }
}
@available(iOS 17.0,*)
private struct PalRGBDLab:View{
    let exit:()->Void
    @StateObject private var test=PalRGBDController()
    @Environment(\.scenePhase) private var phase
    var body:some View{
        ScrollView{
            VStack(spacing:14){
                Text("P0 • локальные события").font(.title2.bold())
                Text("Локальный тест 35 секунд. Видео и глубина анализируются на телефоне: в файл идёт только числовой результат. Системное слежение временно выключено.").font(.subheadline)
                Text(test.state).font(.headline)
                if test.active {Text("Осталось: \(max(0,test.remaining)) с").font(.title3.monospacedDigit())}
                Text("Сначала посмотри на экран. Затем медленно приблизься и отдались. Покажи открытые ладони и в конце выйди из кадра. Не двигай подставку.")
                    .padding().background(Color.secondary.opacity(0.12)).cornerRadius(12)
                Text(test.observation).font(.title3.monospaced()).multilineTextAlignment(.center)
                if test.count>0{Text("Измерений: \(test.count)")}
                HStack(spacing:16){
                    Button("Старт"){test.start()}.buttonStyle(.borderedProminent).disabled(test.active || test.busy)
                    Button("Стоп"){test.finish("button")}.buttonStyle(.bordered).disabled(!test.active)
                    Button("Закрыть"){exit()}.buttonStyle(.bordered).disabled(test.active || test.busy)
                }
            }.padding()
        }.onChange(of:phase){p in if p != .active && test.active{test.finish("inactive")}}
        .onReceive(NotificationCenter.default.publisher(for:AVCaptureSession.wasInterruptedNotification)){_ in if test.active{test.finish("interruption")}}
    }
}
#endif
