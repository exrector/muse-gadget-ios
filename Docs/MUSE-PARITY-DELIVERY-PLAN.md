# Pal Again: исполнительный план технической модернизации

Статус: живой план реализации для `test/next-release`.

Дата первичной сверки с кодом: 2026-12-12.

## Источники и граница доказательств

Главный источник требований — закрытый набор исследований
[`exrector/exrector/pal-again`](https://github.com/exrector/exrector/tree/main/pal-again), в частности
[`MUSE-PARITY-IMPLEMENTATION-PLAN-2026-12-11.md`](https://github.com/exrector/exrector/blob/main/pal-again/Docs/MUSE-PARITY-IMPLEMENTATION-PLAN-2026-12-11.md)
из коммита `cc1609220fd81f5573e9084f2ba3c3764d2acec5`. Связанные отчёты о протоколе,
pairing lifecycle, локализациях, media и структуре IPA являются доказательной базой, а не кодом для
механического копирования.

Правила интерпретации:

- официальные SDK и наблюдавшийся wire-протокол сильнее строк UI и импортов из IPA;
- наличие класса, строки, GraphQL operation ID или ресурса в оригинальном Muse не доказывает
  доступный Gadget API;
- закрытые assets, model weights, cookies, Meta bundle identifiers и защищённая FairPlay-реализация
  не переносятся;
- неизвестные endpoints, GraphQL inputs и video signaling не угадываются;
- Pal Again остаётся клиентом удалённого Muse, а не заменяет его локальным ассистентом.

## Неподвижные ограничения продукта

- Минимальная система приложения — iOS/iPadOS 15.0.
- Разработка идёт только в `test/next-release`; `main` сохраняет утверждённое состояние.
- На устройстве обновляется существующий `com.exrector.MuseGadgetLegacy`; второй экземпляр без
  отдельной просьбы не создаётся.
- Действующее pairing, SDK token, device identity и данные пользователя сохраняются. Destructive
  unpair/re-pair/reset требует отдельного согласия.
- iPad с iPadOS 17.7.11 является регрессионным эталоном PiP. Его установка или изменение требуют
  явной необходимости; локальная проблема iPhone не является разрешением трогать iPad.
- Результаты PiP ведутся отдельно в
  [`PIP-PHYSICAL-TEST-MATRIX.md`](PIP-PHYSICAL-TEST-MATRIX.md).
- Старые устройства получают основной UI и функции. Новые системные интеграции включаются через
  availability, не повышая deployment target.

## Текущее состояние относительно 24 пунктов

Обозначения: **готово** — реализовано и имеет достаточную проверку; **частично** — полезная основа
есть, но требования не закрыты; **нет** — требуемой архитектуры нет; **эксперимент** — нельзя считать
готовой функцией; **заблокировано** — нужен подтверждённый server contract или entitlement.

| № | Область | Статус на 2026-12-12 | Фактический разрыв |
|---:|---|---|---|
| 1 | Ротация токенов | **нет** | `MuseRuntime.refreshTokens` создаёт новые `DeviceCredentials` без `preferredVMID`; нужен immutable-copy helper и stale-generation test |
| 2 | Идентификация сессий | **частично** | Chat фильтрует `session_id`, но NDJSON readiness принимает чужой/повторный `hatch.voice.session`; endpoint/JOIN/media callbacks не имеют единого call generation |
| 3 | Изоляция боковых чатов | **частично** | `session_id`/`thread_id` уже передаются и часть событий фильтруется; local chat/outbox/greeting ещё не полностью scoped к pairing + VM + chat, возможен MAIN fallback |
| 4 | Завершение звонка | **нет** | `/voice/end-call` отправляется, но ответ игнорируется; outcome не моделируется как acknowledged/rejected/unknown и не fenced от нового звонка |
| 5 | Server input hold | **нет** | `hatch.voice.switch_input_hold` только попадает в trace; отдельного `gateServerHeld`, mic epoch и очистки unsent buffers нет |
| 6 | Запоздавшие ответы | **частично** | Есть локальный `gateFenced`, но нет полной модели `item_id`, `submission_message_id`, `response_message_id` и provider response ID из SDK |
| 7 | Жизненный цикл команд | **частично** | Есть duplicate ID, generation и лимит параллельности; server `timeout_ms`, owner scope, cancellation и uncertain result отсутствуют |
| 8 | Pairing lifecycle | **нет** | UI forget, remote unpair, token revoke и reset идут разными путями; shutdown асинхронен, Keychain delete не проверяется, owner data изолированы не полностью |
| 9 | Единый пользовательский mute | **частично** | Меню, звонок и CallKit синхронизированы в `test/next-release`; нужно отделить server/shortcut/interruption gates и закончить физическую регрессию |
| 10 | Режимы `AVAudioSession` | **нет** | Сейчас намеренно используется `.playAndRecord/.default`; `.videoChat` и `.voiceChat` нельзя включать без физического A/B |
| 11 | `AudioSessionCoordinator` | **нет** | Wake word, call, native playback/dictation и CallKit управляют общей session раздельно |
| 12 | MediaServices recovery | **нет** | Нет централизованной обработки `mediaServicesWereLost`/`mediaServicesWereReset` и контролируемого пересоздания audio objects |
| 13 | Восстановление видео | **частично** | Есть layer failure flush, PLI, keyframe request и foreground recovery; нет renderer-health state и bounded recovery workflow |
| 14 | Audio-only fallback | **частично** | Opus и H.264 уже независимы, но потеря media завершает весь звонок, а UI не моделирует video unavailable при живом audio |
| 15 | PiP | **эксперимент** | iPad native video-call PiP подтверждён; iPhone 6s ведётся в отдельной матрице. Окончательная архитектура поверхностей не выбрана |
| 16 | Сетевой transport | **частично** | UDP/ICE-TCP, consent и selected path есть; `.contentProcessed` errors игнорируются, UDP receive/state закрываются не полностью, deadlines используют wall clock |
| 17 | RTCP | **частично** | Compound packets обходятся, но любой PT=203 завершает звонок без полной проверки version, bounds, source list и track scope |
| 18 | RTAI-like inspector | **частично** | `MuseCallProfiler` пишет monotonic debug NDJSON и часть событий; нет единого bounded timeline, correlation IDs, полного channel coverage, export и UI |
| 19 | Server-driven состояния | **частично** | `agent.status` и `task.status` обрабатываются, но connection/call/task/activity/speaking/approval/render availability ещё не разделены полностью |
| 20 | Аватар по состояниям | **частично** | Cached identity/avatar и локальные состояния есть; нет доказанной таблицы official variants → scoped server state, unknown должен оставаться явным |
| 21 | Микрофон и динамик отдельно | **нет** | Есть user microphone mute; отдельного speaker mute, не влияющего на remote input, нет |
| 22 | Субтитры | **частично** | NDJSON audio transcripts показываются; reply identity fencing неполон, video path не должен получать выдуманный transcript channel |
| 23 | App Intents | **нет** | Реальных App Intents для call/mute/dictate/side chat/camera нет; нужны iOS 16 availability и сохранение UI iOS 15 |
| 24 | Live Activities | **нет** | ActivityKit target/state отсутствует; базовая функция iOS 16.1+, интерактивные действия iOS 17+ |

`готово` намеренно не выставлено ни одному пункту: даже существующий код пока не закрывает
физическую матрицу и соседние lifecycle-инварианты всего пункта.

## Архитектурные решения

### Контекст владельца и поколения

Ввести неизменяемые scoped-контексты вместо чтения «текущего состояния» внутри позднего callback:

- `PairingOwnerContext`: pairing ID, stable node ID, logical VM ID, generation;
- `CallSessionContext`: call ID, requested thread ID, admitted session/thread IDs, generation и
  admission timestamps;
- `InvocationContext`: invocation ID, owner generation, deadline, idempotency/side-effect state;
- opaque local correlation IDs для диагностики без записи токенов и текста пользователя.

Любой callback сначала сверяет captured context. Старое поколение не изменяет новую пару, чат,
звонок или команду.

### Один координатор pairing lifecycle

`PairingLifecycleCoordinator` сериализует local forget, remote unpair, confirmed token revocation,
reset и новое provision. Ordinary forget сохраняет stable device identity и SDK token, но очищает
или изолирует данные владельца. Server unregister остаётся `unsupported`, пока Meta не даст API.

### Один координатор аудиосессии

`AudioSessionCoordinator` выдаёт lease владельцам wake word, voice/video call, CallKit, dictation и
local playback. Он не меняет `.default` на voice modes без A/B. После MediaServices reset
пересоздаются только объекты всё ещё активных владельцев; запись сама не запускается.

### Разделённая media state model

Независимо хранить call lifecycle, transport health, audio availability, video packet availability,
renderer health и PiP presentation. Потеря H.264 не завершает здоровый Opus; потеря всего transport
завершает звонок. Server modality не меняется без подтверждённого signaling.

### Inspector использует существующие каналы

Inspector получает уже существующие Control, Chat, NDJSON, Media, CallKit и PiP события. Он не
открывает второй stream и не делает второй admission. Хранилище bounded, monotonic и redacted;
экспорт выполняется явно пользователем.

## Порядок реализации

Каждый этап — отдельная серия небольших коммитов. Следующий этап начинается после unit/synthetic
gate предыдущего; физические проверки проводятся только в обозначенных контрольных точках.

### Этап 0. Чистая исходная точка и диагностический каркас

1. Отделить существующий незавершённый PiP-кандидат от P0 core work; не смешивать их в коммите.
2. Добавить context/generation models и redaction tests без изменения поведения.
3. Расширить низкоуровневый `MuseCallProfiler` категориями и bounded writer, пока без тяжёлого UI.

Результат: следующие изменения доказуемо сопоставляются с одним owner/call/invocation.

### Этап 1. Credentials, pairing owner и teardown

Пункты: 1, 8 и owner-часть 3/7.

1. Immutable token rotation, сохраняющий `preferredVMID` и будущий pairing ID.
2. Checked Keychain deletion и owner transaction/journal.
3. Единый coordinator для local forget, remote unpair и confirmed revoke.
4. Pairing-scoped grants, chat reference, outbox, avatar/cache и delayed callbacks.
5. Только synthetic teardown tests; действующую пару физически не удалять без отдельного согласия.

### Этап 2. Command и chat ownership

Пункты: 3 и 7.

1. Captured session/chat/owner IDs для send, subscribe, outbox и greetings.
2. Strict ACK и запрет неявного MAIN fallback.
3. `timeout_ms`, deadline, cancellation и invocation outcome (`success`, `failed`, `uncertain`).
4. Replay protection для non-idempotent commands и owner fence для approval completion.

### Этап 3. Call protocol и NDJSON semantics

Пункты: 2, 4, 5, 6 и завершение 9/22.

1. `CallSessionContext` и generation на endpoint, JOIN, NDJSON и media callbacks.
2. Строгая readiness-проверка только реально предусмотренных полей.
3. End-call outcome с bounded cleanup и captured IDs/timestamps.
4. Отдельный `gateServerHeld`, mic epoch и повторная проверка перед фактической отправкой.
5. Reply fencing по SDK identifiers; старые PCM и captions не попадают в новую реплику.
6. User mute остаётся одним состоянием, временные gates его не меняют.

Контрольная физическая проверка: voice call и video call на iPhone 6s; mute до звонка, CallKit,
interruption, Home/return. iPad — только как явно согласованный regression gate.

### Этап 4. Audio и media resilience

Пункты: 10–14, 16 и 17.

1. `AudioSessionCoordinator` без немедленной смены mode.
2. MediaServices lost/reset, route и interruption recovery.
3. Send/receive/path-state errors и монотонные ICE/consent deadlines.
4. Полная RTCP validation; неизвестный BYE сначала логируется и scoped к SSRC/track.
5. Renderer health, bounded PLI recovery и local audio-only presentation при живом Opus.
6. Отдельный физический A/B `.default`/`.voiceChat`/`.videoChat`; победитель выбирается по громкости,
   echo, распознаванию конца фразы, обрезанию речи и стабильности на старых устройствах.

### Этап 5. PiP, Inspector и server-driven UI

Пункты: 15 и 18–22.

1. Завершить Inspector UI/export поверх уже собранной timeline.
2. Объединить независимые server/call/media/render states без выдуманных переходов.
3. Добавить speaker mute и verified captions.
4. PiP проверять по физической матрице: сначала clean native video-call path, потом ровно одна новая
   гипотеза. iPad path не регрессировать.
5. Две постоянные поверхности принимать только после измерения CPU/VPU/memory и кадров на iPhone 6s.

### Этап 6. Системная интеграция по availability

Пункты: 23 и 24.

- iOS 15: существующий UI остаётся полностью рабочим.
- iOS 16+: App Intents, использующие существующий runtime/session, а не создающие второй.
- iOS 16.1+: Live Activity звонка.
- iOS 17+: интерактивные действия Live Activity.
- Dynamic Island показывается только на поддерживаемом железе; отсутствие Island не отключает
  lock-screen activity.

## Что реализовывать максимально, но не сейчас

После core stabilization можно переносить подходящие продуктовые возможности из evidence set через
собственные `commands_v2`: contacts, calendar update/delete, reminders update, PhotoKit,
дополнительные HomeKit/HealthKit actions, bounded Bluetooth scan, Share Extension и локальные media
adapters. Они не называются «оригинальными wire-командами Meta», пока это не доказано.

Сохраняются существующие приоритеты PA-030 LAN music, PA-031 LAN commands и PA-032 custom wake word.

## Заблокировано до подтверждения сервера

- самостоятельный server unregister/revoke;
- push registration/switch/unregister и VM wake для собственного bundle;
- VNC endpoint и права gadget role;
- Spaces и полный side-chat CRUD;
- server audio-only modality switch, ICE restart и video turn signaling.

Для разблокировки требуется официальный SDK/API, наблюдавшийся разрешённый контракт либо ответ Meta.
Строки IPA и GraphQL operation IDs недостаточны.

## Общий acceptance gate

Для каждого патча:

1. Unit/synthetic tests для success, stale callback, mismatch, timeout и cancellation.
2. `git diff --check`, сборка с iOS 15 deployment target и полный regression suite.
3. Установка через `ideviceinstaller upgrade` только на явно выбранное устройство.
4. Различать: собрано, установлено, запущено, сценарий выполнен, пользователь подтвердил.
5. Не re-pair/reset действующих устройств без отдельного согласия.
6. Не передвигать `main` до завершения согласованной физической матрицы.
7. После проверки обновить таблицу: commit, устройство, ОС и фактический результат.

## Ближайшая техническая сборка

Ближайший релиз должен состоять из этапов 0–3 и безопасной части Inspector foundation. Он исправляет
credentials, owner/session identity, chat/command lifecycle, end-call, server input hold, reply
fencing и mute semantics. Он **не** меняет глобально audio mode, не обещает новый PiP, не добавляет
неподтверждённые server APIs и не повышает минимальную iOS.

Audio/media, PiP/UI и system integration идут следующими изолированными слоями после стабилизации
ядра. Такой порядок сохраняет рабочие функции и позволяет по логам понять, какой слой дал изменение
на каждом физическом устройстве.

## 2026-12-18 — решение владельца: влить ios-minimal-mode в main

Владелец явно распорядился влить `ios-minimal-mode` (линия до 57aae98: SDK-патчи #807/#798/#832,
PiP-фикс после отбоя, заморозка PiP на 6s по модели, статус-рамка Modern, тёмная тема iOS+Mac
с настройкой «Оформление», документация) в `main`, оставив ветку для дальнейших экспериментов.
Это перекрывает gate №6 («не передвигать main до завершения физической матрицы») решением владельца:
установки финальной линии выполнены на 6s, 15 Pro Max, iPad, Mac (Apple Silicon) и Mac Mini AK Lost
(Intel), сценарные подтверждения владельца на 6s/15 Pro Max/Intel ещё ожидаются и ведутся в
PIP-PHYSICAL-TEST-MATRIX.md. Приватная ветка test/iphone15-pip-local (код импорта ключей для
15 Pro Max) подтягивает ту же линию отдельным merge и не публикуется.
