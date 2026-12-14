# Аудит Pal Again: iOS, iPadOS, macOS, SDK и приватные репозитории

> Дата аудита: 2026-12-15  
> Источники: `muse-gadget-ios` (`main` @ `035bdfc`), `Docs/MUSE-PARITY-DELIVERY-PLAN.md`, `Docs/COMMANDS.md`, `Vendor/muse-gadget-sdk`, приватные репозитории `exrector/museSDK` и `exrector/muse-bridge`.

---

## 1. Главный вопрос: знает ли ассистент о состоянии микрофона / динамика / звонка?

**Короткий ответ: НЕТ — пока не реализовано ни на iOS/iPadOS, ни на macOS.**

- В [MuseVoiceCall.swift](file:///Users/exrector/Documents/PROJECTS/muse-gadget-ios/App/Sources/Services/MuseVoiceCall.swift) флаги `isMuted`, `isSpeakerMuted`, `isVideoHidden` и `phase` живут **только локально**:
  - `isMuted = true` подменяет микрофонный поток тишиной (сервер просто не слышит пользователя, но **не знает**, нажата ли кнопка Mute).
  - `isSpeakerMuted = true` глушит локальный `ringBuffer` (сервер продолжает говорить и **не знает**, что пользователь его не слышит).
  - `isVideoHidden = true` скрывает локальный рендерер видео.
- В `device.health` на **iOS** ([NativeCommandServices.swift](file:///Users/exrector/Documents/PROJECTS/muse-gadget-ios/App/Sources/Commands/NativeCommandServices.swift)) передаются батарея, термостатус, диск, яркость, `foreground`, `permissions`, `connectivity_events` — **но нет блока `call` / `audio` (`in_call`, `mic_muted`, `speaker_muted`, `video_hidden`, `wake_word_enabled`)**.
- В `device.health` на **macOS** ([PalMacAgainApp.swift](file:///Users/exrector/Documents/PROJECTS/muse-gadget-ios/MacApp/Sources/PalMacAgainApp.swift)) сейчас вообще заглушка `["status": "ok", "platform": "macos"]`.

### Как реализовать обратную связь правильно (для всех 3 платформ)
1. **Единый снимок состояния в `device.health` + новая команда `call.status`** (работает сразу, без изменений на сервере Muse):
   - Возвращать `in_call`, `call_phase`, `is_video_call`, `mic_muted`, `speaker_muted`, `video_hidden`, `wake_word_enabled`, `mic_permission`, `minimized` (macOS), `frontmost_app` (macOS).
2. **Расширенный `device.health` на macOS:** довести до паритета с iOS (батарея, зарядка, `permissions` по всем пунктам, версия/билд, `call` блок, события сети).
3. **Push-уведомления о смене состояния (где позволяет протокол):** официальный SDK пока не имеет отдельного wire-события `gadget.state_changed`, поэтому на уровне протокола Meta это ограничено, но на уровне команд (`call.status` + `device.health`) Muse сможет мгновенно проверять статус микрофона/динамика.

---

## 2. Сравнительная матрица: iOS vs iPadOS vs macOS vs Приватные репо

| Область / Функция | iOS (`Pal Again 2.2`) | iPadOS (`Pal Again 2.2`) | macOS App Store (`1.0 Pre-Alpha`, Sandbox) | macOS Direct (DMG, без Sandbox) | `museSDK` / `muse-bridge` (приватные репо) |
|---|---|---|---|---|---|
| **Всего команд Muse** | **57** | **57** | **23** | **27+** (можно расширить до shell) | Python SDK + `system.run` |
| **Звонки (аудио + видео + Full-Duplex)** | Да (+ CallKit) | Да (+ CallKit + нативный PiP) | Да (фоновые при сворачивании) | Да | Эксперимент PTT (`muse-bridge`) |
| **Локальный «Hey Muse»** | Да | Да | Да | Да | Нет |
| **Скины / UI** | Чат + виджеты | Split-UI + PiP + виджеты | **18 скинов + Маркер экрана** | **18 скинов + Маркер экрана** | CLI / терминал |
| **Файлы (Drag & Drop / Downloads)** | Чат + QuickLook + Share | Чат + QuickLook + Share | **Drag & Drop (2 МБ) + автосохранение в `~/Downloads`** | То же | Файлы через CLI |
| **Обратная связь (mic/speaker/call status)** | ❌ Нет | ❌ Нет | ❌ Нет | ❌ Нет | ❌ Нет |
| **Apple Health (`health.*`, 13 команд)** | Да (iOS 15+) | Да (iPadOS 17+) | Недоступно в macOS SDK | Недоступно в macOS SDK | Нет |
| **Apple Home (`home.*`)** | Да (iOS 16.2+) | Да (iPadOS 16.2+) | Нет (только Catalyst) | Нет (только Catalyst) | Нет |
| **Календарь / Напоминания** | List + Create (+ Complete/Delete для Reminders) | То же | List + Create (нет Complete/Delete) | То же | Нет |
| **Контакты (`contacts.search`)** | ❌ Нет | ❌ Нет | ✅ Да | ✅ Да | Нет |
| **Уведомления / Таймеры** | Schedule + List + Cancel | То же | Только `notify.send` (мгновенное) | То же | Нет |
| **Камера (`camera.capture`)** | ✅ Да | ✅ Да | ❌ Нет (entitlement уже есть!) | ❌ Нет | Нет |
| **Захват экрана (`screen.capture`)** | ❌ Неприменимо | ❌ Неприменимо | ✅ Да (ScreenCaptureKit) | ✅ Да | Через CLI |
| **LAN Discovery & HTTP (`lan.*`)** | ✅ Да (с одобрением) | ✅ Да (с одобрением) | ❌ Нет (можно перенести!) | ❌ Нет (можно перенести!) | Да |
| **Буфер обмена (`clipboard.*`)** | Только `set` | Только `set` | ✅ `get` + `set` | ✅ `get` + `set` | Да |
| **Открытие URL (`url.open`)** | ❌ Нет | ❌ Нет | ✅ Да | ✅ Да | Да |
| **Громкость / Медиа-клавиши / Shortcuts** | Shortcuts (очередь) | Shortcuts (очередь) | ❌ Заблокировано App Sandbox | ✅ Уже написаны в коде! | Да |
| **Терминал / Shell (`system.run`)** | Невозможно (iOS) | Невозможно (iPadOS) | ❌ Запрещено Mac App Store | 🟡 **Легко добавить!** | ✅ Основа `museSDK/macos` |

---

## 3. Про терминал и «полную власть» на macOS

> [!IMPORTANT]
> **Главное ограничение Apple:** в **Mac App Store / TestFlight** действует жёсткий **App Sandbox**. Он блокирует `system.run` (`/bin/zsh`), `osascript` (AppleScript), `/usr/bin/shortcuts` и `CGEvent.post` (медиа-клавиши). Попытка обойти это приведёт к отклонению на ревью.

### Правильная стратегия: 2 редакции из одной кодовой базы

1. **App Store / TestFlight Edition (`App Sandbox = ON`):**
   - Безопасный, массовый, красивый клиент с 18 скинами и ~30 нативными командами macOS (ScreenCaptureKit, Calendar, Reminders, Contacts, Notifications, Camera, LAN, Clipboard, Downloads, URL).
2. **Power / Direct Edition (GitHub Releases `.dmg`, Notarized, `App Sandbox = OFF`):**
   - Собирается из **того же самого кода**, но с `PalMacAgain.Direct.entitlements` (`app-sandbox = false`).
   - Автоматически разблокирует уже написанные `shortcuts.list`, `shortcuts.run`, `audio.volume`, `media.control`.
   - Добавляет **`system.run`** (выполнение команд терминала на Mac) + **AppleScript / Accessibility** — обязательно через **модуль подтверждений** (как `MuseApprovals` на iOS):
     - Безопасный allowlist read-only команд (или режим «спрашивать подтверждение на экране» с показом точной команды, таймаутом и кнопками **Разрешить один раз / Всегда для префикса / Отклонить**).
     - Так ассистент действительно сможет управлять всем Mac (файлами, git, Docker, приложениями, автоматизацией), но без риска случайно удалить данные.

---

## 4. Единый Roadmap — что предстоит сделать

### Приоритет 1 — Общее ядро и обратная связь (все 3 платформы)
- [ ] **Обратная связь ассистенту:** добавить `call.status` и блок `call`/`audio` (`in_call`, `phase`, `mic_muted`, `speaker_muted`, `video_hidden`, `wake_word_enabled`) в `device.health` на iOS, iPadOS и macOS.
- [ ] **Полноценный `device.health` на macOS:** батарея, зарядка, все статусы разрешений, версия/билд, активное окно, сетевые события.
- [ ] **Видимость ошибок звонка на macOS:** показывать текст ошибки (`HTTP 400/500`, нет микрофона и т.д.) под аватаром на 5 секунд без необходимости наводить курсор.

### Приоритет 2 — Догнать паритет macOS (работает даже в App Sandbox / App Store!)
- [ ] **`camera.capture` на macOS:** снимок с веб-камеры (entitlement `device.camera` уже включён).
- [ ] **`reminder.complete` / `reminder.delete`** и **`notification.schedule` / `list` / `cancel`** (таймеры и отложенные напоминания).
- [ ] **`lan.discover` / `lan.request`** (управление умными устройствами в локальной сети прямо с Mac, переиспользовав `MuseLANServices.swift` из iOS!).
- [ ] **`display.show_card` / `display.clear_card`** (всплывающая компактная карточка рядом с орбом).
- [ ] **Подготовка macOS 1.0 к выходу из Pre-Alpha в Mac App Store:** метаданные на 5 языках, дополнительные скриншоты скинов, тест на чистом Mac через TestFlight.

### Приоритет 3 — macOS Power Edition (Direct `.dmg` вне App Store)
- [ ] Добавить схему `PalMacAgain-Direct` (без App Sandbox, с Developer ID + Notarization).
- [ ] Реализовать **`system.run`** (терминал) с UI-подтверждением и allowlist безопасных команд.
- [ ] Разблокировать `shortcuts.*`, `audio.volume`, `media.control` и добавить AppleScript-управление окнами/приложениями.

### Приоритет 4 — Незакрытые пункты iOS / iPadOS (из `Docs/MUSE-PARITY-DELIVERY-PLAN.md`)
- [ ] **`contacts.search`** перенести с macOS на iOS/iPadOS.
- [ ] **Live Activities & Dynamic Island** (iOS 16.1+ / 17+, п. 24 плана).
- [ ] **Единый `AudioSessionCoordinator` + MediaServices recovery** (п. 11–12).
- [ ] **Надёжное завершение звонка + Server input hold** (`hatch.voice.switch_input_hold`, п. 4–5).
- [ ] **Calendar update/delete, PhotoKit, Share Extension, PA-030 LAN music, PA-032 custom wake word**.
