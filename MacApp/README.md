# Pal Mac Again (Pre-Alpha) — macOS Floating Gadget Client for Muse

> [!WARNING]
> **Статус: Pre-Alpha.** Это очень ранняя, сырая экспериментальная версия приложения. Возможны баги, нестабильность отдельных функций и изменения интерфейса между сборками.

<p align="center">
  <img src="../Docs/images/macos-pal-again.png" width="760" alt="Pal Again for macOS (Pre-Alpha)">
</p>

`Pal Mac Again` — нативный минималистичный macOS-клиент Muse в виде круглого плавающего окна (поверх всех окон, без лишнего UI и текстового чата на экране). Весь фокус — на живом аватаре, аудио/видеозвонках и мгновенном обмене файлами через Drag & Drop.

> Основная ветка: `main` (внутри общего Xcode-проекта `MuseGadgetLegacy.xcodeproj`, таргет `PalMacAgain`, 18 скинов, App Sandbox).
>
> 📖 **User Guide (English):** [USER-GUIDE.md](USER-GUIDE.md)

---

## 1. Архитектура и исходные файлы

### macOS-специфичные файлы (`MacApp/`)
- [PalMacAgainApp.swift](Sources/PalMacAgainApp.swift) — точка входа (`NSApplication`, `.accessory`), `PalMacState`, `MacCommandRegistry`, `FloatingCharmPanel`, `PalMacAppDelegate`, окно настроек `MacSettingsView`, честная проверка системных разрешений macOS, `MacHardwareCapabilities`.
- [PalMacSkins.swift](Sources/PalMacSkins.swift) — `PalMacLayout`, единая модель кнопок `PalMacDialAction`, перечисление всех 11 скинов `PalMacSkin`, хост `CharmSkinHostView` (контекстное меню, Drag & Drop, 3D Genie-анимация), `CharmAvatarCenter`, `MacVideoCallView` и первые 3 скина (`Transparent Edition`, `Liquid Glass`, `Apple Watch`).
- [PalMacExtraSkins.swift](Sources/PalMacExtraSkins.swift) — 6 дополнительных скинов (8 вариантов: `Ceramic`, `Eclipse`, `Unibody Silver / Space Black / Starlight`, `Petal`, `Aperture`, `Floating`).
- [MacAvatarPlayer.swift](Sources/MacAvatarPlayer.swift) — видеоплеер аватара (`idle`, `listening`, `thinking`, `speaking`, одноразовые движения) + `MacAvatarBackgroundRemover` (удаление фона в статике через Apple Vision + Metal GPU с кэшированием масок).
- [EdgeDockHandle.swift](Sources/EdgeDockHandle.swift) — «Маркер экрана»: компактная иконка у любого края экрана при сворачивании (перетаскивается вдоль краёв, раскрывается обратно с 3D-эффектом Genie).
- [MacWakeWordService.swift](Sources/MacWakeWordService.swift) — локальная голосовая активация **«Hey Muse»** на базе официальной модели `hey_muse.pte` и C-раннера `libMuseWakeWord.a` (ExecuTorch + ESP-NN, собираемого через `Tools/build-wakeword-ios.sh` с поддержкой `macosx`). При обнаружении разворачивает свёрнутый гаджет и сразу начинает звонок.
- [Info.plist](Info.plist) — описания разрешений (`NSBluetoothAlwaysUsageDescription`, `NSMicrophoneUsageDescription`, `NSCameraUsageDescription`, `NSLocalNetworkUsageDescription`).
- [PalMacAgain.entitlements](PalMacAgain.entitlements) — права процесса для App Sandbox (`com.apple.security.app-sandbox = true`, сеть, Bluetooth, микрофон, камера, `~/Downloads`, Security-Scoped Bookmarks для выбранных папок, Календарь, Контакты).
- [PalMacAgain.Direct.entitlements](PalMacAgain.Direct.entitlements) — права для **Direct / Power Edition** (`com.apple.security.app-sandbox = false`, без песочницы): разблокирует `system.run` (терминал `/bin/zsh` с окном подтверждения), `shortcuts.list` / `shortcuts.run` (CLI), `audio.volume` и `media.control`. Сборка `.dmg`: `./Tools/build-mac-direct-dmg.sh`.
- [Resources/Assets.xcassets](Resources/Assets.xcassets) — логотип `PalLogo` (собака — дефолтная заставка) и `cognitiveMark` (логотип Cognitive Labs — шапка настроек).

### Общие модули с iOS (`App/Sources/`)
`PalMacAgain` переиспользует проверенное ядро `Pal Again` без дублирования протокола:
- Протокол и сопряжение: `DeviceIdentity.swift`, `CredentialStore.swift`, `BLEFraming.swift`, `NoiseXX.swift`, `NoiseWire.swift`, `PairingCrypto.swift`, `MusePeripheral.swift`, `PairingCoordinator.swift`, `MuseRuntime.swift`, `MuseExtensionCore.swift`.
- Аудио/видеозвонки: `MuseVoiceCall.swift`, `MuseVoice.swift`, `MuseCallJoin.swift`, `MuseSTUN.swift`, `MuseSRTP.swift`, `MuseOpus.swift`, `MuseMediaSession.swift`, `MuseH264.swift`.
- Аватар и локализация: `MuseVMImages.swift`, `PalLocalization.swift`, `App/Resources/{en,ru,es,zh-Hans,ja}.lproj/Localizable.strings`.

---

## 2. Дизайн-система и скины (11 вариантов)

### Жёсткие геометрические инварианты
1. **Фиксированный диаметр аватара (`PalMacLayout.avatarDiameter = 156 pt`)** — одинаковый во всех 11 скинах; аватар никогда не меняет размер и не смещается при смене скина.
2. **Внешняя полоска статуса сети** — рисуется строго **снаружи** диаметра `156 pt` (`156 + 2.5 pt`), внутрь аватара ничего не залезает:
   - **Зелёный** — гаджет в сети (`isPaired && runtimeState == .registered`).
   - **Жёлтый** — нет связи / подключается / не спарен.
3. **Единый набор функциональных кнопок (`PalMacDialAction`)** — все скины строятся из одного списка действий (Настройки, Звонок, Микрофон, Динамик, Hey Muse, Чат, Субтитры).
4. **Расположение кнопок**:
   - Все скины с отдельными кнопками (в безеле или снаружи) концентрируют кнопки в секторе **с 11 до 16 часов** (`PalMacLayout.quadrantButtonAngle`).
   - Сегментные / лепестковые скины (`Liquid Glass`, `Petal`) распределяют элементы по полной окружности 360°.
5. **Прозрачное окно `296×306 pt`** — внешний диаметр любого скина ≤ `234 pt`, чтобы мягкие тени никогда не обрезались по квадратной границе окна.
6. **Без растровых картинок** — все корпуса, фаски, блики, стекло (`nativeLiquidGlass` с macOS 26 `.glassEffect` и fallback `.ultraThinMaterial`) и электроника рисуются программно средствами SwiftUI/AppKit и SF Symbols.

### Список скинов
| # | Скин | Ключ (`rawValue`) | Стиль и особенности |
|---|---|---|---|
| 1 | **Transparent Edition** | `circuit_glass` | Дымчатое стекло, реалистичная печатная плата (QFN-чипы, SMD, дорожки, винты), рифлёный край |
| 2 | **Liquid Glass** | `segmented_glass` | 4 скруглённых сегмента из матового стекла с нативным `.glassEffect` |
| 3 | **Apple Watch** | `stopwatch` | Полированный титан (`15 pt` безель с 60 гравированными насечками), заводная коронка на 12 ч и боковые пушеры в секторе 12–15 ч |
| 4 | **Ceramic** | `ceramic` | Молочно-белая керамика в стиле Apple Watch Edition, серебристая окантовка, утопленные кнопки |
| 5 | **Eclipse** | `eclipse` | Глянцевый чёрный монолит (Jet Black), бесшовный дисплей, скрытые кнопки, проявляющиеся при наведении |
| 6 | **Unibody · Silver** | `unibody_silver` | Матовый анодированный алюминий Silver с CNC-фаской и кнопками в стиле Touch ID |
| 7 | **Unibody · Space Black** | `unibody_space_black` | Матовый анодированный алюминий Space Black |
| 8 | **Unibody · Starlight** | `unibody_starlight` | Тёплый анодированный алюминий Starlight |
| 9 | **Petal** | `petal` | Отдельные изогнутые стеклянные лепестки (`Liquid Glass`), плавно раскрываются наружу при наведении |
| 10 | **Aperture** | `aperture` | Концентрические кольца объектива iPhone Pro, внутреннее кольцо диафрагмы расширяется при активности ассистента |
| 11 | **Floating** | `floating` | Пространственное стекло (Apple Vision Pro): тончайшая стеклянная окантовка без корпуса и парящие круглые кнопки |

---

## 3. Удаление фона аватара (Hard Alpha) и разделение старых/новых Mac

> **Статус: Hard Alpha.** Обе опции помечены бейджем `Hard Alpha` и **выключены по умолчанию** — пользователь включает их осознанно на свой страх и риск.

Реализовано через `MacHardwareCapabilities` (`PalMacAgainApp.swift`), `MacAvatarBackgroundRemover` (`MacAvatarPlayer.swift`) и аппаратный декодер в `MuseH264.swift`:

| Возможность | Новые Mac (Apple Silicon `arm64` + macOS 14+) | Старые Mac (Intel `x86_64`, macOS 14+) | macOS < 14 |
|---|---|---|---|
| **Удаление фона в статике** (`Hard Alpha`) | Доступно (выкл. по умолчанию). Маски кэшируются на первом проходе петли (~48 масок), далее GPU-композитинг. | Доступно (выкл. по умолчанию). | Недоступно (тумблер отключён). |
| **Удаление фона во время видеозвонка** (`Hard Alpha`) | Доступно (выкл. по умолчанию). `VTDecompressionSession` (`32BGRA`) → Vision `VNGenerateForegroundInstanceMaskRequest` (~15 Гц с переиспользованием маски) + Metal GPU + backpressure. | **Жёстко отключено** (`#if os(macOS) && arch(arm64)`), тумблер неактивен. | **Жёстко отключено**. |

---

## 4. Функциональность

**Субтитры звонка.** Кнопка CC на скине и пункт контекстного меню управляют одной настройкой. По умолчанию она выключена. Для видеозвонков отдельный экземпляр MuseChatTimeline обрабатывает события комнаты звонка через общий с iOS фильтр. Переключение видимого чата не меняет комнату субтитров. Голосовые звонки используют реплики MuseVoiceCall. Прозрачная панель не забирает фокус и пропускает мышь. При отсутствии текста или завершении звонка она закрывается. В разделе «Субтитры звонков» под настройками звонка можно менять размер шрифта от 12 до 36 пт. Пример и открытая плашка обновляются сразу. Стрелка возвращает 18 пт. Для субтитров сохраняются видимость и размер шрифта независимо от чата.

- **Bluetooth-паринг (`MG-mac`) и выделенный чат**: при первом подключении создаётся отдельный боковой чат гаджета (`gadgetChatSessionID`). Когда гаджет спарен и активен, поле SDK-токена автоматически блокируется до удаления пары.
- **Аудио/видеозвонки**: полный стек `MuseVoiceCall` + `VoiceProcessingIO` (с шумоподавлением Apple и фиксом `channelMap = [0]` для 9-канального микрофона macOS), универсальное центрирование аватара в круге (`MuseSubjectFraming`), настройки «Видеозвонки с аватаром», «Можно перебивать (Full Duplex)», «Muse приветствует первым», «Автозавершение при тишине». Звонок **не прерывается** при сворачивании окна к краю экрана.
- **Обмен файлами (официальный канал SDK `POST /chat/stream`)**:
  - **Отправка файлов Muse (Drag & Drop):** просто перетащите **любой файл** прямо на аватар (картинку, `.wav`, `.pdf`, `.zip`, код и т.д., можно даже во время звонка). Файлы `≤ 2 МБ` улетают мгновенно as-is через `runtime.sendMediaAttachment` без конвертации; файлы `> 2 МБ` (или не поддерживаемые напрямую `/chat/stream`) автоматически передаются **без потерь** через чанковый механизм `file.read_chunk` с проверкой `SHA-256`.
  - **Получение файлов от Muse (`display.draw_file`):** попросите ассистента прислать файл — приложение само скачает его (до **128 МБ**, большие файлы — в фоне с подтверждением в чат, без 30-секундного таймаута) и сохранит в `~/Downloads` с быстрым пунктом «Показать в Загрузках» в контекстном меню.
  - **Доступ Muse к папкам на Mac:** по умолчанию App Sandbox изолирует ваши файлы. Чтобы ассистент мог просматривать, читать или записывать файлы в ваших папках (в том числе проверять содержимое `~/Downloads` через `downloads.list` / `fs.list`), добавьте нужные папки в **Настройки → Доступ к папкам → «+ Добавить папку…»** (поддерживаются любые языки, пути и внешние диски).
- **Команды macOS (`MacCommandRegistry`)**: `device.health`, `call.start/mute/unmute/hangup`, `clipboard.set`, `shortcuts.list`, `shortcuts.run`, `audio.speak`, `display.set_name`, `display.set_caption`, `display.draw_file`. Аватар загружается через `GET /api/gadget/identity` при подключении к Muse.
- **Маркер экрана**: сворачивание к любому из 4 краёв экрана с 3D-анимацией Genie, свободное перетаскивание маркера вдоль краёв, выбор иконки из выпадающего списка (Лапка, Логотип, Искра или собственный файл).
- **Сохранение состояний (`UserDefaults`)**: позиция основного окна, позиция окна настроек, выбранный скин, позиция и стиль маркера экрана, режимы звонков, удаление фона, запись логов, поверх всех окон, иконка в строке меню.
- **Системные разрешения macOS**: честная проверка реальных TCC-статусов (`Микрофон`, `Камера`, `Bluetooth`, `Папка «Загрузки»`, `Локальная сеть`, `Автоматизация`) с нативным запросом «Разрешить», прямым переходом в нужный раздел Системных настроек macOS и автообновлением статусов при возврате в окно.
- **Диагностика и логи**: тумблер вкл/выкл записи логов + кнопка «Отправить логи» (системное меню «Поделиться» с файлом `~/Library/Logs/PalMacAgain/pal-mac-again.log`, зеркалируется в `/tmp/pal-mac-again.log`).
- **Локализация**: полная поддержка 11 языков — `en`, `ru`, `es`, `zh-Hans`, `ja`, `de`, `fr`, `it`, `ko`, `pt-BR`, `zh-Hant` (814 ключей в `Localizable.strings`, проверено `plutil -lint`).

---

## 5. Сборка и запуск

Для установки поверх рабочей копии используйте тот же Developer ID Application, что и для DMG. Если подходящих сертификатов несколько, задайте полное имя через `CODE_SIGN_IDENTITY`. Без подходящего сертификата скрипт остановится. Для смены номера сборки передайте `PAL_BUILD_NUMBER`.

```bash
./Tools/build-mac-direct-app.sh
codesign --verify --deep --strict "/tmp/pal-mac-direct-release/derived/Build/Products/Release/Pal Again.app"
```

Перед заменой завершите звонок и штатно закройте приложение. Сохраните предыдущий пакет, установите новый по прежнему пути `/Applications/Pal Again.app` и запустите его через `open "/Applications/Pal Again.app"`. Для автономной установки этого пакета на другом Mac приватный ключ не нужен. Для распространения используйте отдельный скрипт DMG с нотарификацией.

При первой смене подписи macOS может заново запросить доступ. Для сравнения последовательных выпусков проверьте `codesign -dr -` у каждого пакета. Правило идентификации должно оставаться совместимым. Не устанавливайте поверх рабочей копии сборку с временной подписью, привязанной к хешу кода.

Перед созданием состояния приложения Pal Again получает эксклюзивную блокировку в Application Support. При выходе система освобождает её. Файл оставляют на месте. При проверке повторного запуска должен остаться один процесс, а после штатного выхода приложение должно снова открываться. На Monterey и для KeepAlive агент читается при следующем входе пользователя. Изменение настроек не запускает процесс и не выгружает текущий агент.

### Важные технические заметки (решённые проблемы)
- **Потокобезопасность Combine**: все колбэки `MuseRuntime` / `appendLog`, обновляющие `@Published`-свойства `PalMacState`, принудительно диспатчатся на `DispatchQueue.main` (иначе `NSHostingView` ловит deadlock `__ulock_wait2`).
- **Микрофон macOS с `VoiceProcessingIO`**: на macOS `VoiceProcessingIO` может отдавать 9-канальный вход `44100 Hz`; в `MuseVoice.swift` выставляется `converter.channelMap = [0]` для `channelCount > 2`, иначе `AVAudioConverter` отдаёт пустые буферы и Muse не слышит голос.
- **Пробуждение из сна**: `NSWorkspace.didWakeNotification` инициирует мягкое переподключение `runtime`.

---

## 6. Что осталось перед релизом / слиянием в `main`

- [ ] Подготовить полноценную иконку приложения macOS (`AppIcon.appiconset` в `MacApp/Resources/Assets.xcassets`).
- [ ] Определиться с каналом дистрибуции (прямая раздача с Developer ID + Notarization или Mac App Store с включением App Sandbox и `com.apple.security.files.downloads.read-write`).
- [ ] Провести регрессионный прогон iOS-сборки и тестов (`MuseGadgetLegacyTests`) перед слиянием `macos-agent` → `main`.
