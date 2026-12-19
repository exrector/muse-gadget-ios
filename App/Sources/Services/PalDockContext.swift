import AVFoundation
import CoreMotion
import CoreLocation
import UIKit
import SwiftUI

// All text used by device.commands, the in-app reference and the model's tool descriptions.
enum PalCommandBook {
    struct Entry: Identifiable {
        let id: String
        let first: String
        let second: String
        let purpose: String
        var search: String { [id, first, second, purpose].joined(separator: " ").lowercased() }
    }

    static let entries: [Entry] = """
device.guide|Что ты умеешь?|Покажи возможности гаджета|Объясняет модели доступные функции и ограничения.
device.health|Как себя чувствует телефон?|Проверь заряд и нагрев|Показывает батарею, память, доступы, сеть и статус звонка.
dock.distance|Как далеко предмет перед тобой?|Измерь расстояние по центру|Однократное измерение глубины по центру через TrueDepth спереди или LiDAR сзади. Фото не создаётся.
device.sensors|Какие датчики доступны?|Проверь сенсоры и систему|Показывает возможности этого iPhone и состояние системы без запроса новых разрешений.
device.commands|Как попросить тебя повернуться?|Найди команду по слову|Ищет по русским примерам, названиям и назначению доступных команд.
dock.status|Куда ты смотришь?|Сколько лиц видно и светло ли там?|Считывает режим, реальные углы, события и доступные наблюдения. Людей по имени не узнаёт.
dock.watch|Сообщи, если кто-то появится|Подожди, изменилось ли что-нибудь|Ждёт изменения до 12 секунд. Для непрерывного наблюдения нужен новый запрос после ответа.
dock.look|Посмотри вправо|Поверни голову налево|Поворачивает без фотографии и удерживает положение. Вверх, вниз, замри и следи за мной управляют этой же командой.
dock.inspect|Что справа от меня?|Посмотри влево, сфотографируй и вернись|Делает один кадр при явной просьбе, возвращает его Muse и восстанавливает прежний режим.
dock.gesture|Кивни мне|Покачай головой|Выполняет один жест подставки. Доступны да, нет, проснись и удивись.
dock.place|Запомни, где дверь|Посмотри на дверь|Запоминает текущее направление под именем, показывает список, возвращается или забывает. Метки действуют до отключения.
dock.find|Найди меня|Оглянись, кто рядом|Ищет видимое лицо в ограниченном секторе, отдаёт результат и углы без снимка. Не определяет личность.
dock.focus|Следи за говорящим|Переведи взгляд на человека слева|Выбирает наблюдаемого человека по положению или признаку речи Apple, когда он доступен.
display.set_caption|Покажи подпись|Выведи текст на экран|Помещает короткую надпись на экране.
display.set_brightness|Приглуши экран|Сделай дисплей ярче|Меняет яркость дисплея. Освещённость комнаты измеряется отдельно.
display.show_card|Покажи карточку|Выведи таймер|Отображает структурированную карточку или таймер.
display.clear_card|Убери карточку|Спрячь надпись|Снимает карточку или подпись.
display.set_avatar|Установи аватар|Добавь движение из файла|Регистрирует картинку или состояние персонажа из рабочего пространства Muse.
display.set_name|Поменяй имя аватара|Назовись по-другому|Меняет отображаемое имя.
display.play_avatar|Проследи за мухой|Покажи анимацию look_up|Проигрывает сохранённое движение один раз. Штатные состояния выбираются автоматически.
display.clear_avatar|Удали аватар|Верни стандартный значок|Сбрасывает пользовательское оформление аватара.
display.draw_file|Покажи картинку из файла|Выведи схему на дисплей|Показывает изображение из рабочего пространства.
display.clear_image|Спрячь картинку|Убери изображение|Снимает показанное изображение.
audio.speak|Прочитай вслух|Озвучь этот текст|Использует локальный синтез речи.
voice.configure|Настрой громкость речи|Сделай озвучку тише|Регулирует громкость синтеза речи.
voice.record|Запиши голосовую заметку|Запиши короткий звук|Возвращает короткую аудиозапись при разрешённом микрофоне.
call.start|Позвони мне|Начни разговор|Запускает живой вызов с текущими настройками.
call.hangup|Положи трубку|Заверши разговор|Заканчивает активный вызов.
call.status|Мы сейчас на связи?|Какой режим звонка?|Показывает фазу разговора, звук и состояние подставки.
call.mute|Выключи микрофон|Отключи мой звук|Заглушает микрофон звонка, сохраняя выбор Hey Muse.
call.unmute|Включи микрофон|Верни мой голос|Возвращает передачу звука микрофона в звонке.
camera.capture|Сделай снимок|Сфотографируй на фронтальную камеру|Снимает один кадр без поворота и возвращает его Muse.
torch.set|Включи фонарик|Погаси вспышку|Управляет фонариком при наличии вспышки.
haptics.impact|Дай вибросигнал|Тихонько вибрируй|Короткий тактильный отклик.
haptics.play|Сыграй ритм вибрацией|Дай серию импульсов|Воспроизводит заданный тактильный рисунок.
motion.environment|Какие показания инерциальных датчиков?|Проверь движение, магнитное поле и высоту|За две секунды запрашивает акселерометр, гироскоп, магнитометр, тип движения и доступную абсолютную высоту.
motion.snapshot|Как наклонён телефон?|Измерь движение сейчас|Возвращает ориентацию, ускорения, гравитацию и вращение телефона.
motion.sample|Запиши колебания|Измерь вибрацию за секунду|Измеряет короткую серию движений.
motion.steps|Посчитай шаги|Измерь пройденные шаги|Получает шаги за интервал с разрешения владельца.
motion.barometer|Какое давление воздуха?|Проверь барометр|Получает давление и относительную высоту при поддержке устройства.
location.current|Где я нахожусь?|Узнай координаты телефона|Читает геопозицию с разрешения владельца. Это не координаты в комнате.
clipboard.set|Скопируй в буфер|Положи туда этот текст|Записывает текст в буфер обмена.
shortcuts.list|Какие быстрые команды разрешены?|Покажи доступные сценарии|Выводит одобренные команды Apple.
shortcuts.run|Запусти быструю команду|Выполни мой сценарий|Запускает выбранную команду после требуемого одобрения.
lan.discover|Что видно в локальной сети?|Найди сетевые устройства|Ищет объявленные сервисы в локальной сети.
lan.request|Запроси данные у домашнего сервера|Обратись к локальному устройству|Выполняет разрешённый запрос к локальному адресу.
calendar.list|Что в календаре?|Какие встречи сегодня?|Читает события за выбранный период.
calendar.create|Добавь встречу|Запиши событие в календарь|Создаёт событие.
reminder.list|Какие дела запланированы?|Покажи напоминания|Читает список напоминаний.
reminder.create|Напомни мне|Создай задачу|Добавляет напоминание.
reminder.complete|Отметь дело выполненным|Закрой задачу|Помечает выбранное напоминание выполненным.
reminder.delete|Удали напоминание|Убери эту задачу из списка|Удаляет указанное напоминание.
notification.list|Какие уведомления запланированы?|Покажи ожидающие уведомления|Перечисляет локальные уведомления приложения.
notification.schedule|Пришли уведомление через час|Запланируй оповещение|Создаёт локальное уведомление.
notification.cancel|Отмени уведомление|Сними оповещение|Отменяет выбранное локальное уведомление.
home.inventory|Что есть в умном доме?|Перечисли комнаты и устройства|Показывает доступные объекты Apple Home.
home.read|Горит ли свет на кухне?|Проверь состояние домашнего устройства|Читает выбранное свойство HomeKit.
home.control|Включи свет в комнате|Измени состояние устройства дома|Меняет разрешённое свойство HomeKit.
home.scene|Запусти сцену дома|Активируй сценарий освещения|Выполняет выбранную сцену Apple Home.
home.automation|Покажи автоматизации дома|Настрой автоматизацию HomeKit|Управляет поддерживаемыми правилами Apple Home в рамках разрешений.
health.summary|Покажи сводку здоровья|Собери показатели за день|Возвращает сводку доступных данных Apple Health.
health.activity|Какова моя активность?|Сколько я двигался?|Читает показатели движения и активности.
health.sleep|Как я спал?|Сколько длился сон?|Читает записи о сне.
health.heart_rate|Какой пульс записан?|Проверь историю сердцебиения|Читает доступные измерения пульса.
health.body|Какие у меня замеры тела?|Покажи динамику веса|Читает массу тела и доступные замеры.
health.vitals|Покажи жизненные показатели|Какие измерения есть в Здоровье?|Читает доступные измерения из Apple Health.
health.workouts|Покажи тренировки|Когда я тренировался?|Получает записи тренировок.
health.profile|Покажи профиль здоровья|Какие данные профиля доступны?|Читает разрешённые поля профиля.
health.log|Запиши показатель здоровья|Добавь измерение в Здоровье|Сохраняет заданное значение поддерживаемого типа.
health.log_blood_pressure|Запиши давление|Добавь замер артериального давления|Сохраняет пару значений давления.
health.log_workout|Запиши тренировку|Добавь занятие спортом|Создаёт запись тренировки.
health.log_sleep|Запиши сон|Отметь время сна|Сохраняет указанный интервал сна.
health.delete|Удали мою запись из Pal Again|Отмени добавленный замер|Удаляет только записи, созданные этим приложением.
""".split(separator: "\n").map { line in
        let parts = line.components(separatedBy: "|")
        return Entry(id: parts[0], first: parts[1], second: parts[2], purpose: parts[3])
    }

    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static func matching(_ text: String, names: Set<String>) -> [Entry] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.filter { names.contains($0.id) && (query.isEmpty || $0.search.contains(query)) }
    }
}

struct PalCommandBrowser: View {
    let registry: IOSCommandRegistry
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            List(PalCommandBook.matching(text, names: Set(registry.names))) { entry in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.purpose)
                        Text("«\(entry.second)»").foregroundColor(.secondary)
                        Text(entry.id).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        if let definition = registry.commandSpecs[entry.id] as? [String: Any] {
                            ForEach(["required", "optional"], id: \.self) { key in
                                if let fields = definition[key] as? [String: [String: String]], !fields.isEmpty {
                                    Text((key == "required" ? "Параметры · " : "По желанию · ") + fields.keys.sorted().joined(separator: ", "))
                                        .font(.caption)
                                }
                            }
                        }
                    }.padding(.vertical, 6)
                } label: { Text(entry.first) }
            }
            .navigationTitle("Команды Muse")
            .searchable(text: $text, prompt: "Поворот, датчики, здоровье…")
            .toolbar { Button("Готово") { dismiss() } }
        }.navigationViewStyle(.stack)
    }
}

extension MuseDockDirection {
    static func parse(_ input: String) -> Self? {
        let key = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if let value = Self(rawValue: key) { return value }
        switch key {
        case "направо", "вправо", "справа", "посмотри вправо", "повернись направо": return .right
        case "налево", "влево", "слева", "посмотри влево", "повернись налево": return .left
        case "вверх", "выше", "подними голову", "наверх": return .up
        case "вниз", "ниже", "опусти голову": return .down
        case "замри", "стой", "стоп", "зафиксируйся": return .hold
        case "следи за мной", "смотри на меня", "следуй за мной", "вернись ко мне": return .follow
        default: return nil
        }
    }
}

struct PalScene {
    private(set) var faces: Int?
    private var candidate: Int?
    private var since = 0.0
    private(set) var light: String?
    private var lightCandidate: String?
    private var lightSince = 0.0
    private var sample = -Double.infinity
    private(set) var version = 0
    private var history: [[String: Any]] = []
    private let session = UUID().uuidString
    var cursor: String { "\(session)-\(version)" }
    func watchBaseline(_ suppliedCursor: String?) -> String { suppliedCursor ?? cursor }
    func changed(since baseline: String) -> Bool { cursor != baseline }

    static func lightBand(ev: Double) -> String {
        ev < 3 ? "dim" : ev < 8 ? "indoor" : "bright"
    }

    mutating func note(_ event: String, at now: Double) {
        version += 1
        history.append(["event": event, "index": version, "uptime_s": now])
        history = Array(history.suffix(12))
    }

    mutating func suspend() {
        faces = nil
        candidate = nil
        light = nil
        lightCandidate = nil
        sample = -.infinity
    }

    mutating func observe(count: Int, ev: Double?, now: Double) {
        if now - sample > 2 { suspend() }
        sample = now
        if candidate != count { candidate = count; since = now }
        if faces != count && now - since >= (count == 0 ? 3 : 0.8) {
            let old = faces
            faces = count
            let event = old == nil ? "initial" : count == 0 ? "left_view" : old == 0 ? "entered_view" : "count_changed"
            note("\(event):\(count)", at: now)
        }
        if let ev, ev.isFinite {
            let band = Self.lightBand(ev: ev)
            if band != lightCandidate { lightCandidate = band; lightSince = now }
            if light != band && now - lightSince >= 1.5 {
                light = band
                note("light:\(band)", at: now)
            }
        }
    }

    func read(at now: Double) -> [String: Any] {
        var value: [String: Any] = ["cursor": cursor, "events": history, "uptime_s": now,
                                    "visibility": "unknown", "light_estimate": "unknown"]
        guard now - sample < 2 else { return value }
        if let faces {
            value["faces_in_view"] = faces
            value["visibility"] = faces == 0 ? "none_in_view" : faces == 1 ? "one_in_view" : "multiple_in_view"
        }
        if let light { value["light_estimate"] = light }
        return value
    }
}

enum PalPhoneSensors {
    static func describe() -> [String: Any] {
        let m = CMMotionManager()
        let audio = AVAudioSession.sharedInstance()
        let device = UIDevice.current
        let screen = UIScreen.main
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInTelephotoCamera,
            .builtInUltraWideCamera, .builtInTrueDepthCamera, .builtInTripleCamera]
        if #available(iOS 15.4, *) { types.append(.builtInLiDARDepthCamera) }
        let cameras = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        let optics: [[String: Any]] = cameras.map { camera in
            ["type": camera.deviceType.rawValue, "front": camera.position == .front,
             "depth_formats": camera.formats.contains { !$0.supportedDepthDataFormats.isEmpty },
             "torch": camera.hasTorch, "flash": camera.hasFlash,
             "fov_degrees": camera.activeFormat.videoFieldOfView]
        }
        var value: [String: Any] = [
            "accelerometer": m.isAccelerometerAvailable, "gyro": m.isGyroAvailable,
            "magnetometer": m.isMagnetometerAvailable, "device_motion": m.isDeviceMotionAvailable,
            "activity": CMMotionActivityManager.isActivityAvailable(), "steps": CMPedometer.isStepCountingAvailable(),
            "floors": CMPedometer.isFloorCountingAvailable(), "distance": CMPedometer.isDistanceAvailable(),
            "pace": CMPedometer.isPaceAvailable(), "cadence": CMPedometer.isCadenceAvailable(),
            "barometer": CMAltimeter.isRelativeAltitudeAvailable(), "absolute_altitude": CMAltimeter.isAbsoluteAltitudeAvailable(),
            "heading": CLLocationManager.headingAvailable(), "significant_location_changes_supported": CLLocationManager.significantLocationChangeMonitoringAvailable(),
            "cameras": optics, "proximity_enabled": device.isProximityMonitoringEnabled,
            "orientation": device.orientation.rawValue, "screen_hz_max": screen.maximumFramesPerSecond,
            "audio_input_available": audio.isInputAvailable, "audio_rate_hz": audio.sampleRate,
            "audio_inputs": audio.currentRoute.inputs.map { $0.portType.rawValue },
            "audio_outputs": audio.currentRoute.outputs.map { $0.portType.rawValue },
            "output_volume": audio.outputVolume, "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
            "reduce_motion": UIAccessibility.isReduceMotionEnabled, "ios": device.systemVersion,
            "live_readings": ["device.health","motion.environment","motion.snapshot","motion.sample","motion.steps","motion.barometer","location.current","dock.status"]
        ]
        if device.isProximityMonitoringEnabled { value["near"] = device.proximityState }
        return value
    }
}

extension MuseDockPose {
    var bounded: Self {
        let pitchStep = 8 * Double.pi / 180
        let yawStep = 18 * Double.pi / 180
        return Self(pitch: min(pitchStep, max(-pitchStep, pitch)), yaw: min(yawStep, max(-yawStep, yaw)))
    }
}

enum PalSearch {
    static func sector(origin: MuseDockPose, hint: MuseDockPose?) -> [MuseDockPose] {
        let center = hint ?? origin
        let reach = 36 * Double.pi / 180
        return [center, MuseDockPose(pitch: center.pitch, yaw: center.yaw + reach),
                MuseDockPose(pitch: center.pitch, yaw: center.yaw - reach), center]
    }
}

// One depth sample. Never create a photo or return a depth map. Work is serial on the capture queue.
final class PalDepthReader: NSObject, AVCaptureDepthDataOutputDelegate {
    private let queue = DispatchQueue(label: "PalAgain.depth")
    private let session = AVCaptureSession()
    private let output = AVCaptureDepthDataOutput()
    private var reply: ((CommandResult) -> Void)?
    private var frames = 0
    private var cancelled = false

    func cancel() {
        queue.async {
            self.cancelled = true
            self.finish(CommandResult(success: false, value: ["error":"interrupted"]))
        }
    }

    func sample(front: Bool, completion: @escaping (CommandResult) -> Void) {
        queue.async {
            self.reply = completion
            guard !self.cancelled, #available(iOS 15.4, *),
                  let camera = AVCaptureDevice.default(front ? .builtInTrueDepthCamera : .builtInLiDARDepthCamera,
                                                       for: .video, position: front ? .front : .back),
                  let input = try? AVCaptureDeviceInput(device: camera),
                  self.session.canAddInput(input) else { self.fail(); return }
            self.session.addInput(input)
            guard self.session.canAddOutput(self.output) else { self.fail(); return }
            self.session.addOutput(self.output)
            let pairs: [(AVCaptureDevice.Format, AVCaptureDevice.Format)] = camera.formats.flatMap { video in
                video.supportedDepthDataFormats.filter { depth in
                    let type = CMFormatDescriptionGetMediaSubType(depth.formatDescription)
                    return type == kCVPixelFormatType_DepthFloat16 || type == kCVPixelFormatType_DepthFloat32
                }.map { (video, $0) }
            }
            guard let (video, depth) = pairs.first(where: {
                CMVideoFormatDescriptionGetDimensions($0.1.formatDescription).width >= 160
            }) ?? pairs.first else { self.fail(); return }
            do {
                try camera.lockForConfiguration()
                defer { camera.unlockForConfiguration() }
                camera.activeFormat = video
                camera.activeDepthDataFormat = depth
            } catch { self.fail(); return }
            self.output.setDelegate(self, callbackQueue: self.queue)
            self.session.startRunning()
            self.queue.asyncAfter(deadline: .now() + 4) { self.fail() }
        }
    }

    func depthDataOutput(_ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData,
                         timestamp: CMTime, connection: AVCaptureConnection) {
        guard reply != nil else { return }
        frames += 1
        guard frames > 3, depthData.depthDataAccuracy == .absolute else { return }
        let depth = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let map = depth.depthDataMap
        guard CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard let raw = CVPixelBufferGetBaseAddress(map), min(w,h) > 16 else { return }
        var values = [Float]()
        for row in h/2-5...h/2+5 {
            let line = raw.advanced(by: row * CVPixelBufferGetBytesPerRow(map)).assumingMemoryBound(to: Float.self)
            for x in w/2-5...w/2+5 where line[x].isFinite && line[x] > 0 { values.append(line[x]) }
        }
        guard values.count >= 60 else { return }
        let distance = values.sorted()[values.count/2]
        queue.async { self.finish(CommandResult(success: true, value: ["center_m":distance,"samples":values.count])) }
    }

    private func fail() { finish(CommandResult(success: false, value: ["error":"depth_unavailable"])) }
    private func finish(_ result: CommandResult) {
        guard let done = reply else { return }
        reply = nil
        output.setDelegate(nil, callbackQueue: nil)
        if session.isRunning { session.stopRunning() }
        DispatchQueue.main.async { done(result) }
    }
}

// Single, short sample with no recording or historical activity query.
final class PalMotionEnvironment {
    private let motion = CMMotionManager()
    private let activity = CMMotionActivityManager()
    private let altitude = CMAltimeter()
    private var active = false
    func read(_ done: @escaping (CommandResult) -> Void) {
        guard !active else { done(CommandResult(success: false, value: ["error":"busy"])); return }
        active = true
        var values: [String:Any] = [:]
        if motion.isAccelerometerAvailable { motion.startAccelerometerUpdates() }
        if motion.isGyroAvailable { motion.startGyroUpdates() }
        if motion.isMagnetometerAvailable { motion.startMagnetometerUpdates() }
        if CMMotionActivityManager.isActivityAvailable() {
            activity.startActivityUpdates(to: .main) { sample in
                guard let sample else { return }
                values["activity"] = ["stationary": sample.stationary, "walking": sample.walking,
                    "running": sample.running, "cycling": sample.cycling, "vehicle": sample.automotive, "unknown":sample.unknown]
                values["confidence"] = sample.confidence.rawValue
            }
        }
        if CMAltimeter.isAbsoluteAltitudeAvailable() {
            altitude.startAbsoluteAltitudeUpdates(to: .main) { sample, _ in
                guard let sample, sample.accuracy >= 0, sample.altitude.isFinite else { return }
                values["altitude_m"] = sample.altitude
                values["accuracy_m"] = sample.accuracy
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            if let a = motion.accelerometerData?.acceleration { values["accel_g"] = [a.x,a.y,a.z] }
            if let g = motion.gyroData?.rotationRate { values["gyro_rad_s"] = [g.x,g.y,g.z] }
            if let m = motion.magnetometerData?.magneticField { values["magnetic_uT"] = [m.x,m.y,m.z] }
            motion.stopAccelerometerUpdates()
            motion.stopGyroUpdates()
            motion.stopMagnetometerUpdates()
            activity.stopActivityUpdates()
            altitude.stopAbsoluteAltitudeUpdates()
            active = false
            guard UIApplication.shared.applicationState == .active, !values.isEmpty,
                  JSONSerialization.isValidJSONObject(values) else {
                done(CommandResult(success:false, value:["error":"unavailable"])); return
            }
            done(CommandResult(success:true, value:values))
        }
    }
}
