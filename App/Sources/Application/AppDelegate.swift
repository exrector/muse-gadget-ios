import UIKit
import WidgetKit
#if DEBUG
import Speech
import AVFoundation
#if PAL_TINYASR_PROBE
import CoreML
import Vision
import CoreVideo
import SoundAnalysis
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(Translation)
import Translation
#endif
#endif

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    #if DEBUG && PAL_TINYASR_PROBE
    private(set) lazy var environment = AppEnvironment()
    #else
    private(set) var environment = AppEnvironment()
    #endif

    #if DEBUG
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if ProcessInfo.processInfo.arguments.contains("--pal-offline-capability-probe") {
            Task { @MainActor in await Self.offlineCapabilityProbe() }
        }
        #if PAL_TINYASR_PROBE
        if ProcessInfo.processInfo.arguments.contains("--pal-neural-probe") {
            if #available(iOS 17.4, *) {
                Task.detached(priority:.userInitiated) { await Self.neuralEngineProbe() }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--pal-tinyasr-fixtures") {
            Task.detached(priority: .userInitiated) { Self.tinyASRFixtureProbe() }
        }
        #endif
        return true
    }

    #if PAL_TINYASR_PROBE
    nonisolated private static func tinyASRFixtureProbe() {
        guard let cache = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor:nil, create:true) else { return }
        let root = cache.appendingPathComponent("PalTinyASRFixtures")
        let rootResult = cache.appendingPathComponent("PalTinyASRProbe.json")
        var result: [String: Any] = ["complete":false]
        func save() {
            if let data = try? JSONSerialization.data(withJSONObject: result, options:[.prettyPrinted,.sortedKeys]) {
                try? data.write(to:rootResult,options:.atomic)
            }
        }
        save()
        var errors = [CChar](repeating:0, count:1024)
        let start = ProcessInfo.processInfo.systemUptime
        let model = root.appendingPathComponent("en-ru-uk.tzf").path.withCString { m in
            root.appendingPathComponent("silero_vad.onnx").path.withCString { v in
                tinyasr_load_file(m,v,&errors,errors.count)
            }
        }
        guard let model else { result["error"] = String(cString:errors); result["complete"] = true; save(); return }
        defer { tinyasr_free(model) }
        result["load_ms"] = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
        result["version"] = tinyasr_version()
        result["languages"] = (0..<tinyasr_lang_count(model)).compactMap { tinyasr_lang(model,$0).map { String(cString:$0) } }
        tinyasr_set_threads(model,1)
        let fixtureScript = Data("{\"command\":\"diagnostic.noop\"}".utf8)
        let entries = [
            PalBehaviorEntry(id:"hello",title:"Приветствие",description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript),
            PalBehaviorEntry(id:"agree",title:"Полное согласие",description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript),
            PalBehaviorEntry(id:"turn",title:"Поворачивайся",description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript),
            PalBehaviorEntry(id:"greeting",title:"Greeting",description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript),
            PalBehaviorEntry(id:"agreement",title:"Complete agreement",description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript),
            PalBehaviorEntry(id:"turn_en",title:"Turn",description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript)
        ]
        func routeFor(_ text:String) -> String {
            switch PalLocalTriggerRouter.phrase(text,entries:entries) {
            case .matched(let ref):return ref.id
            case .noMatch:return "noMatch"
            case .ambiguous:return "ambiguous"
            case .staleRevision:return "staleRevision"
            }
        }
        var trials:[[String:Any]] = []
        for l in ["ru","en"] {
            for i in 1...3 {
                for pad in ["","-pad"] {
                    let name = "\(l)-\(i)\(pad)"
                    do {
                        let data = try Data(contentsOf:root.appendingPathComponent(name+".pcm"))
                        let values = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
                        guard let f = l.withCString({ tinyasr_file_new(model,$0,4,&errors,errors.count) }) else {
                            trials.append(["name":name,"error":String(cString:errors)]); continue
                        }
                        defer { tinyasr_file_free(f) }
                        let t = ProcessInfo.processInfo.systemUptime
                        var words:[String] = []
                        func drain() {
                            while let ptr = tinyasr_file_next(f) {
                                let d = Data(String(cString:ptr).utf8)
                                if let a = (try? JSONSerialization.jsonObject(with:d)) as? [[String:Any]] {
                                    words.append(contentsOf:a.compactMap { $0["text"] as? String })
                                }
                            }
                        }
                        values.withUnsafeBufferPointer { buffer in
                            var off=0
                            while off<buffer.count {
                                let n=min(1600,buffer.count-off)
                                tinyasr_file_push(f,buffer.baseAddress!.advanced(by:off),n)
                                drain(); off+=n
                            }
                        }
                        tinyasr_file_finish(f); drain()
                        let text=words.joined(separator:" ")
                        let route:String
                        switch PalLocalTriggerRouter.phrase(text,entries:entries) {
                        case .matched(let ref):route=ref.id
                        case .noMatch:route="noMatch"
                        case .ambiguous:route="ambiguous"
                        case .staleRevision:route="staleRevision"
                        }
                        var trial:[String:Any] = ["name":name,"text":text,"route":route,"audio_ms":values.count/16,"elapsed_ms":Int((ProcessInfo.processInfo.systemUptime-t)*1000)]
                        if let stream = l.withCString({ tinyasr_session_new(model,$0,nil,4,0,&errors,errors.count) }) {
                            defer { tinyasr_session_free(stream) }
                            var committed:[String] = []
                            var partialCount=0
                            var eouCount=0
                            func consume(_ ptr:UnsafePointer<CChar>?) {
                                guard let ptr,
                                      let list = (try? JSONSerialization.jsonObject(with:Data(String(cString:ptr).utf8))) as? [[String:Any]] else {return}
                                for event in list {
                                    let kind=event["type"] as? String
                                    if kind == "partial" {partialCount+=1}
                                    else if kind == "eou" {eouCount+=1}
                                    else if kind == "commit" || kind == "replace" {
                                        let words=(event["words"] as? [[String:Any]] ?? []).compactMap{$0["text"] as? String}
                                        if kind == "replace" { committed=words } else { committed+=words }
                                    }
                                }
                            }
                            let t0=ProcessInfo.processInfo.systemUptime
                            values.withUnsafeBufferPointer { buffer in
                                var off=0
                                while off<buffer.count {
                                    let n=min(1600,buffer.count-off)
                                    consume(tinyasr_session_push(stream,buffer.baseAddress!.advanced(by:off),n))
                                    off+=n
                                }
                            }
                            consume(tinyasr_session_finish(stream))
                            let final=committed.joined(separator:" ")
                            trial["stream_text"]=final;trial["stream_route"]=routeFor(final)
                            trial["stream_ms"]=Int((ProcessInfo.processInfo.systemUptime-t0)*1000)
                            trial["stream_partial_count"]=partialCount;trial["stream_eou_count"]=eouCount
                        }
                        trials.append(trial)
                    } catch { trials.append(["name":name,"error":String(describing:error)]) }
                }
            }
        }
        result["trials"]=trials
        result["complete"]=true; save()
    }
    #endif

    @MainActor private static func offlineCapabilityProbe() async {
        var result: [String:Any] = [
            "schema":1, "os":ProcessInfo.processInfo.operatingSystemVersionString,
            "preferred_languages":Locale.preferredLanguages,
            "current_locale":Locale.current.identifier,
            "speech_authorization":String(describing:SFSpeechRecognizer.authorizationStatus())
        ]
        let ru = Locale(identifier:"ru-RU"), en = Locale(identifier:"en-US")
        for (name,locale) in [("ru",ru),("en",en)] {
            let recognizer = SFSpeechRecognizer(locale:locale)
            result["speech_legacy_"+name] = [
                "supported":recognizer != nil,
                "on_device":recognizer?.supportsOnDeviceRecognition ?? false,
                "available":recognizer?.isAvailable ?? false
            ]
        }
        func save() {
            guard let dir = try? FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true),
                  let data = try? JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]) else { return }
            try? data.write(to:dir.appendingPathComponent("PalOfflineCapabilityProbe.json"),options:.atomic)
        }
        save()
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            result["foundation_model"] = [
                "availability":String(describing:model.availability),
                "available":model.isAvailable,
                "supports_ru":model.supportsLocale(ru),
                "supports_en":model.supportsLocale(en),
                "languages":model.supportedLanguages.map { String(describing:$0) }.sorted()
            ]
            save()
        }
        #endif
        // Runtime availability alone cannot hide SDK types from Xcode 16.x.
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let speechSupported = await SpeechTranscriber.supportedLocales
            let speechInstalled = await SpeechTranscriber.installedLocales
            let dictationSupported = await DictationTranscriber.supportedLocales
            let dictationInstalled = await DictationTranscriber.installedLocales
            let speechRu = await SpeechTranscriber.supportedLocale(equivalentTo:ru)
            let dictationRu = await DictationTranscriber.supportedLocale(equivalentTo:ru)
            result["speech_transcriber"] = [
                "available":SpeechTranscriber.isAvailable,
                "ru_equivalent":speechRu?.identifier as Any? ?? NSNull(),
                "supported":speechSupported.map(\.identifier).sorted(),
                "installed":speechInstalled.map(\.identifier).sorted()
            ]
            result["dictation_transcriber"] = [
                "ru_equivalent":dictationRu?.identifier as Any? ?? NSNull(),
                "supported":dictationSupported.map(\.identifier).sorted(),
                "installed":dictationInstalled.map(\.identifier).sorted()
            ]
            save()
        }
        #else
        result["speech_transcriber"] = ["available":false,"reason":"sdk_unavailable"]
        result["dictation_transcriber"] = ["available":false,"reason":"sdk_unavailable"]
        save()
        #endif
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            let availability = LanguageAvailability()
            result["translation_ru_en"] = String(describing:await availability.status(from:.init(identifier:"ru"),to:.init(identifier:"en")))
            result["translation_en_ru"] = String(describing:await availability.status(from:.init(identifier:"en"),to:.init(identifier:"ru")))
            save()
        }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            if model.isAvailable {
                for (key,locale,prompt) in [
                    ("en",en,"Respond with the single English word READY."),
                    ("ru",ru,"Ответь одним русским словом: ГОТОВО.")
                ] where model.supportsLocale(locale) {
                    let start = ProcessInfo.processInfo.systemUptime
                    do {
                        let response = try await LanguageModelSession(model:model).respond(to:prompt)
                        result["foundation_test_"+key] = ["ok":true,"response":response.content,
                            "elapsed_ms":Int((ProcessInfo.processInfo.systemUptime-start)*1000)]
                    } catch {
                        result["foundation_test_"+key] = ["ok":false,"error":String(describing:error)]
                    }
                    save()
                }
            }
        }
        #endif
        #if compiler(>=6.2)
        if #available(iOS 26.0, *),
           ProcessInfo.processInfo.arguments.contains("--pal-offline-asr-fixture"),
           let dir = try? FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true) {
            let expected = ["Приветствие","Полное согласие","Не поворачивайся"]
            // Diagnostic data only. Resolve the route; never execute a movement.
            let fixtureScript = Data("{\"command\":\"diagnostic.noop\"}".utf8)
            let entries = [
                PalBehaviorEntry(id:"hello",title:expected[0],description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript),
                PalBehaviorEntry(id:"agree",title:expected[1],description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript),
                PalBehaviorEntry(id:"turn",title:"Поворачивайся",description:"fixture",revision:"1",modifiedMS:0,deleted:false,script:fixtureScript)
            ]
            let presets: [(String,DictationTranscriber.Preset)] = [
                ("phrase",.phrase),("shortDictation",.shortDictation),
                ("longDictation",.longDictation),("progressiveShortDictation",.progressiveShortDictation)
            ]
            var assetMatrix:[String:String] = [:]
            for (label,preset) in presets {
                let module = DictationTranscriber(locale:ru,preset:preset)
                assetMatrix[label] = String(describing:await AssetInventory.status(forModules:[module]))
            }
            result["dictation_ru_asset_matrix"] = assetMatrix
            var trials: [[String:Any]] = []
            for (index,phrase) in expected.enumerated() {
                let module = DictationTranscriber(locale:ru,preset:.phrase)
                let status = await AssetInventory.status(forModules:[module])
                var trial:[String:Any] = ["expected":phrase,"asset":String(describing:status)]
                let start = ProcessInfo.processInfo.systemUptime
                if status == .installed {
                    do {
                        let file = try AVAudioFile(forReading:dir.appendingPathComponent("pal-asr-fixture-\(index+1).wav"))
                        let analyzer = SpeechAnalyzer(modules:[module])
                        let collector = Task { () throws -> [String] in
                            var finals:[String] = []
                            for try await update in module.results where update.isFinal {
                                finals.append(String(update.text.characters))
                            }
                            return finals
                        }
                        do {
                            try await analyzer.start(inputAudioFile:file,finishAfterFile:true)
                            let text = try await collector.value.joined(separator:" ")
                            trial["text"] = text
                            switch PalLocalTriggerRouter.phrase(text,entries:entries) {
                            case .matched(let ref): trial["route"] = ref.id
                            case .noMatch: trial["route"] = "noMatch"
                            case .ambiguous: trial["route"] = "ambiguous"
                            case .staleRevision: trial["route"] = "staleRevision"
                            }
                        } catch {
                            collector.cancel()
                            await analyzer.cancelAndFinishNow()
                            throw error
                        }
                    } catch { trial["error"] = String(describing:error) }
                }
                trial["elapsed_ms"] = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                if status != .installed,
                   let recognizer = SFSpeechRecognizer(locale:ru),
                   recognizer.supportsOnDeviceRecognition,
                   SFSpeechRecognizer.authorizationStatus() == .authorized {
                    let legacyStart = ProcessInfo.processInfo.systemUptime
                    let request = SFSpeechURLRecognitionRequest(url:dir.appendingPathComponent("pal-asr-fixture-\(index+1).wav"))
                    request.requiresOnDeviceRecognition = true
                    request.shouldReportPartialResults = false
                    let recognition:[String:Any] = await withCheckedContinuation { continuation in
                        var completed = false
                        let task = recognizer.recognitionTask(with:request) { response,error in
                            Task { @MainActor in
                                guard !completed else { return }
                                if let response, response.isFinal {
                                    completed = true
                                    continuation.resume(returning:["text":response.bestTranscription.formattedString,"on_device_required":true])
                                } else if let error {
                                    completed = true
                                    continuation.resume(returning:["error":String(describing:error),"on_device_required":true])
                                }
                            }
                        }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds:12_000_000_000)
                            guard !completed else { return }
                            completed = true
                            task.cancel()
                            continuation.resume(returning:["error":"timeout","on_device_required":true])
                        }
                    }
                    trial["legacy"] = recognition
                    if let text = recognition["text"] as? String {
                        switch PalLocalTriggerRouter.phrase(text,entries:entries) {
                        case .matched(let ref):trial["route"] = ref.id
                        case .noMatch:trial["route"] = "noMatch"
                        case .ambiguous:trial["route"] = "ambiguous"
                        case .staleRevision:trial["route"] = "staleRevision"
                        }
                    }
                    trial["legacy_ms"] = Int((ProcessInfo.processInfo.systemUptime-legacyStart)*1000)
                }
                trials.append(trial)
                result["asr_fixture_trials"] = trials
                save()
            }
        }
        #else
        if ProcessInfo.processInfo.arguments.contains("--pal-offline-asr-fixture") {
            result["asr_fixture_error"] = "sdk_unavailable"
        }
        #endif
        result["complete"] = true
        save()
    }
    #endif

    /// Returns the app to the state of a first launch and shows the first setup step.
    func resetToFirstLaunch() {
        environment.shutdown()
        AppEnvironment.eraseStoredData()
        environment = AppEnvironment()
        UIApplication.shared.isIdleTimerDisabled = false
        WidgetCenter.shared.reloadAllTimelines()
        for scene in UIApplication.shared.connectedScenes {
            (scene.delegate as? SceneDelegate)?.showRoot(environment: environment)
        }
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}


#if DEBUG && PAL_TINYASR_PROBE
@available(iOS 17.4, *)
private extension AppDelegate {
    nonisolated static func neuralEngineProbe() async {
        let dir=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
        let file=dir.appendingPathComponent("PalNeuralEngineProbe.json")
        var result:[String:Any]=["complete":false,"schema":1,"os":ProcessInfo.processInfo.operatingSystemVersionString]
        func save(){if let data=try? JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]){try? data.write(to:file,options:.atomic)}}
        func kind(_ device:MLComputeDevice)->String{
            switch device{case .cpu:return "CPU";case .gpu:return "GPU";case .neuralEngine:return "ANE";@unknown default:return "unknown"}
        }
        let devices=MLComputeDevice.allComputeDevices
        result["devices"]=devices.map{ device->[String:Any] in
            var d:[String:Any]=["type":kind(device)]
            if case let .neuralEngine(ane)=device{d["cores"]=ane.totalCoreCount}
            return d
        }
        result["thermal_start"]=ProcessInfo.processInfo.thermalState.rawValue
        save()
        func pixel(_ w:Int,_ h:Int)throws->CVPixelBuffer{
            var pb:CVPixelBuffer?
            let attrs=[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary
            guard CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_32BGRA,attrs,&pb)==kCVReturnSuccess,let pb else{throw NSError(domain:"pixel",code:1)}
            CVPixelBufferLockBaseAddress(pb,[])
            let pitch=CVPixelBufferGetBytesPerRow(pb)
            if let ptr=CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to:UInt8.self){
                for y in 0..<h{for x in 0..<w{let i=y*pitch+x*4;ptr[i]=UInt8((x+y)%256);ptr[i+1]=UInt8((x*2)%256);ptr[i+2]=UInt8((y*2)%256);ptr[i+3]=255}}
            }
            CVPixelBufferUnlockBaseAddress(pb,[])
            return pb
        }
        let requests:[(String,VNRequest)] = [
            ("face_rectangles",VNDetectFaceRectanglesRequest()),("face_landmarks",VNDetectFaceLandmarksRequest()),
            ("human_rectangles",VNDetectHumanRectanglesRequest()),("body_pose",VNDetectHumanBodyPoseRequest()),
            ("hand_pose",VNDetectHumanHandPoseRequest()),("person_segmentation",VNGeneratePersonSegmentationRequest()),
            ("foreground_mask",VNGenerateForegroundInstanceMaskRequest()),("classify_image",VNClassifyImageRequest()),
            ("recognize_animals",VNRecognizeAnimalsRequest()),("text",VNRecognizeTextRequest()),
            ("barcodes",VNDetectBarcodesRequest())
        ]
        var vision:[[String:Any]]=[]
        for (name,request) in requests{
            var row:[String:Any]=["name":name]
            do{
                let supported=try request.supportedComputeStageDevices
                var stages:[[String:Any]]=[]
                for (stage,ds) in supported{
                    let ane=ds.first{kind($0)=="ANE"}
                    if let ane{request.setComputeDevice(ane,for:stage)}
                    stages.append(["stage":stage.rawValue,"supported":ds.map{kind($0)},"requested":request.computeDevice(for:stage).map{kind($0)} as Any? ?? NSNull()])
                }
                row["stages"]=stages
                let img=try pixel(640,480);let t=ProcessInfo.processInfo.systemUptime
                // An artificial gradient checks the execution path, not detection accuracy.
                try VNImageRequestHandler(cvPixelBuffer:img,orientation:.up,options:[:]).perform([request])
                row["execution_ms"]=(ProcessInfo.processInfo.systemUptime-t)*1000
                row["observations"]=request.results?.count ?? 0
            }catch{row["error"]=String(describing:error)}
            vision.append(row);result["vision"]=vision;save()
        }
        do{
            let sound=try SNClassifySoundRequest(classifierIdentifier:.version1)
            result["sound_class_count"]=sound.knownClassifications.count
            result["sound_classes_sample"]=sound.knownClassifications.filter{["dog","bark","doorbell","knock","speech","music","alarm"].contains($0)}
        }catch{result["sound_error"]=String(describing:error)}
        var models:[[String:Any]]=[]
        for name in ["MobileNetV2FP16","DeepLabV3FP16"]{
            var row:[String:Any]=["name":name]
            let input=dir.appendingPathComponent(name+".mlmodel")
            do{
                let start=ProcessInfo.processInfo.systemUptime
                let compiled=try await MLModel.compileModel(at:input)
                row["compile_ms"]=(ProcessInfo.processInfo.systemUptime-start)*1000
                var configs:[[String:Any]]=[]
                for (label,units) in [("cpuOnly",MLComputeUnits.cpuOnly),("cpuAndANE",.cpuAndNeuralEngine),("all",.all)]{
                    var c:[String:Any]=["configuration":label]
                    do{
                        let config=MLModelConfiguration();config.computeUnits=units
                        let plan=try await MLComputePlan.load(contentsOf:compiled,configuration:config)
                        var counts:[String:Int]=[:],canUseANE=0,noUsage=0,weighted:[String:Double]=[:]
                        func collect(_ structure:MLModelStructure){
                            switch structure{
                            case .neuralNetwork(let nn):
                                for layer in nn.layers{
                                    guard let u=plan.deviceUsage(for:layer) else{noUsage+=1;continue}
                                    counts[kind(u.preferred),default:0]+=1
                                    if u.supported.contains(where:{kind($0)=="ANE"}){canUseANE+=1}
                                }
                            case .program(let pg):
                                func block(_ b:MLModelStructure.Program.Block){
                                    for op in b.operations{
                                        if let u=plan.deviceUsage(for:op){
                                            let k=kind(u.preferred);counts[k,default:0]+=1
                                            if u.supported.contains(where:{kind($0)=="ANE"}){canUseANE+=1}
                                            if let cost=plan.estimatedCost(of:op){weighted[k,default:0]+=cost.weight}
                                        }else{noUsage+=1}
                                        op.blocks.forEach(block)
                                    }
                                }
                                pg.functions.values.forEach{block($0.block)}
                            case .pipeline(let p):p.subModels.forEach(collect)
                            default:break
                            }
                        }
                        collect(plan.modelStructure)
                        c["preferred_counts"]=counts;c["supported_ane_count"]=canUseANE;c["no_usage_count"]=noUsage;c["cost_weights"]=weighted
                        let t0=ProcessInfo.processInfo.systemUptime
                        let model=try await MLModel.load(contentsOf:compiled,configuration:config)
                        c["load_ms"]=(ProcessInfo.processInfo.systemUptime-t0)*1000
                        guard let entry=model.modelDescription.inputDescriptionsByName.first(where:{$0.value.type == .image}),let image=entry.value.imageConstraint else{throw NSError(domain:"model_image",code:2)}
                        let img=try pixel(image.pixelsWide,image.pixelsHigh)
                        let features=try MLDictionaryFeatureProvider(dictionary:[entry.key:MLFeatureValue(pixelBuffer:img)])
                        c["input_size"]=[image.pixelsWide,image.pixelsHigh]
                        var times:[Double]=[]
                        for i in 0..<13{
                            let t=ProcessInfo.processInfo.systemUptime
                            let output=try await model.prediction(from:features)
                            if i==0{c["cold_ms"]=(ProcessInfo.processInfo.systemUptime-t)*1000;c["output_names"]=output.featureNames.sorted()}
                            else{times.append((ProcessInfo.processInfo.systemUptime-t)*1000)}
                        }
                        let s=times.sorted();c["median_ms"]=s[s.count/2];c["min_ms"]=s.first;c["max_ms"]=s.last;c["runs"]=times.count
                    }catch{c["error"]=String(describing:error)}
                    configs.append(c);row["configs"]=configs
                }
                row["configs"]=configs
            }catch{row["error"]=String(describing:error)}
            models.append(row);result["models"]=models;save()
        }
        result["thermal_end"]=ProcessInfo.processInfo.thermalState.rawValue
        result["complete"]=true;save()
    }
}
#endif
