# Pal Again 2: короткий план следующей версии

Цель второй версии — не пытаться перенести весь Linux и ESP32 SDK сразу, а заметно улучшить ежедневное использование чата и закрыть функции, уже официально поддерживаемые Muse.

## Обязательный пакет

1. **Серверная история Muse.** Загружать `/chat/history`, объединять её с локальной историей и не создавать дубли.
2. **Stop/Cancel.** Позволить пользователю остановить длинный ответ и сохранить уже полученную часть.
3. **Полезный Device Health.** Зарядка, температура системы, Low Power Mode, свободное место, версия приложения, разрешения, connection uptime и последний ping.
4. **Озвучка ответов.** Живая проверка 2026-11-05 показала, что текущий серверный путь пока непригоден для выпуска: voice-modality возвращает текст-заглушку, а `stream_tts` отклоняет ID нормального текстового ответа с HTTP 400. Пользовательский переключатель удалён; production-чат остаётся текстовым. Повторить пробу после изменения сервера, не выдавая системный голос Apple за голос Muse.
5. **Полноэкранный ответ.** Крупный текст, настраиваемый размер, удобное чтение на старом iPhone.
6. **Доведение существующих команд.** Физически проверить camera, location, brightness, caption, card clearing, voice volume, remote recording, LAN и полный результат Shortcuts.
7. **Актуальная документация.** Обновить protocol status и добавить журнал отслеживания upstream SDK.

## Если обязательный пакет готов и стабилен

8. **Side chats.** Отдельные разговоры по `session_id`.
9. **Безопасные документы VM.** Ограниченная папка Pal Again Documents с preview и подтверждением сохранения.
10. **Первые локальные интеграции.** SSDP/UPnP discovery и один проверенный адаптер, вероятнее всего Home Assistant.
11. **Дополнительные датчики.** Высокоуровневые события движения и только реально доступные датчики устройства.

## Отдельная крупная работа, не смешивать с небольшим обновлением

12. **Realtime voice.** Экран звонка, отдельная Noise voice session, потоковый микрофон и звук, субтитры, корректное завершение. Сначала half-duplex, затем при успехе barge-in/full-duplex.

## Не включать во вторую версию

- Linux `system.run` и произвольный доступ к файловой системе iOS.
- ESP32 `device.ota`.
- Автоматические тесты удаления или замены на текущем аватаре владельца проекта. Пользовательские функции управления собственным аватаром остаются.
- Универсальный SSH.
- Полный набор MQTT, BLE central и видеотрансляцию на ESP32 одновременно: это отдельные будущие модули.

## Критерии готовности версии 2

- Все unit/protocol tests проходят.
- Каждая новая пользовательская функция проверена на iPad.
- Применимые функции также проверены на iPhone 6s с iOS 15.8.8.
- Pairing, существующий чат и Keychain не сломаны.
- App Store privacy declarations соответствуют фактическому поведению.
- Текущий аватар владельца проекта сохранён без изменений; пользовательские команды установки, замены и удаления аватара продолжают работать.

## Состояние на 2026-11-12

План выше оставлен как был написан. Что из него вошло в бету 2.0 (ветка `feature/2.0-video`):

- **Realtime voice (пункт 12)** сделан: живой разговор голосом, half-duplex, с кнопкой «Перебить». Проверен на iPad (6-го поколения) и iPhone 6s.
- **Видеозвонок с аватаром Muse** в плане не значился и добавлен сверх него: протокол перенесён из незавершённой ветки SDK `anantn/linux-video-calls`. Описание и замеры в [Docs/VIDEO-CALLS-PLAN.md](Docs/VIDEO-CALLS-PLAN.md).
- **Озвучка текстовых ответов (пункт 4)** не сделана: сервер по-прежнему отклоняет запрос. Голосом Muse отвечает только в живом разговоре.
- **Сброс приложения** и кнопка «Вернуться» в пошаговой настройке добавлены сверх плана.

Полный список изменений по версиям ведётся в [CHANGELOG.md](CHANGELOG.md), а проверки на устройствах в [Docs/PROTOCOL-STATUS.md](Docs/PROTOCOL-STATUS.md).
---

# Живой каталог возможностей upstream Muse Gadget SDK

Последняя сверка: **29 ноября 2026 года**. Upstream: [facebookincubator/muse-gadget-sdk](https://github.com/facebookincubator/muse-gadget-sdk), ветка main, последний проверенный коммит [440e06f](https://github.com/facebookincubator/muse-gadget-sdk/commit/440e06ff7122a902e552e0590cbfcf093881b34c) от 28 ноября. Просмотрена история main с 5 ноября (191 коммит); ниже отобраны изменения, значимые для Apple-платформ, а также отдельные платформенные возможности для справки.

**Назначение каталога:** держать перед глазами возможности SDK независимо от решения об их реализации. Это инвентаризация, а не обязательства, сроки или изменение приоритетов исходного плана. «В main» означает наличие в upstream, а не поддержку официальным приложением Muse, сервером для конкретного аккаунта или Pal Again. Применимость, права credential, региональные ограничения и совместимость с iOS 15+ проверяются отдельно. Исходный план выше и [справочник от 5 ноября](SDK-FUNCTIONS-PLAIN-LANGUAGE-2026-11-05.md) сохранены; их исторические статусы не считать актуальным аудитом кода.

## Изменения SDK с 5 по 28 ноября

| Возможность | Что даёт / что проверять в Pal Again | Источник upstream |
|---|---|---|
| Gadget API — управление | Сервис Noise SERVICE_GADGET (6), POST `/api/gadget/control` вместо `/link-control`; ESP32 также переносит tunnel и me. Проверить миграцию Swift transport, scopes, body chunks/reset, ACK, reconnect и отсутствие зависимости от старого маршрута. Чат, голос и другие daemon routes не переносить без подтверждения. | [#511](https://github.com/facebookincubator/muse-gadget-sdk/pull/511), [#515](https://github.com/facebookincubator/muse-gadget-sdk/pull/515) |
| Имя Muse | GET `/api/gadget/me` после регистрации, `result.muse_name`; обновление при переподключении, отказ не ломает соединение. | [#501](https://github.com/facebookincubator/muse-gadget-sdk/pull/501) |
| Персональный аватар My Muse | Опциональная синхронизация своего аватара и клипов, кэш последнего валидного состояния, периодическое обновление. 28 ноября ESP32 перешёл с внутренних /identity и /fs/raw на GET `/api/gadget/identity` и возвращаемые им URLs `/api/gadget/identity/avatar?`. Pal Again уже имеет собственные аватары; проверить миграцию и восстановление доступности, не изменяя текущий аватар владельца при тестах. | [#466](https://github.com/facebookincubator/muse-gadget-sdk/pull/466), [#521](https://github.com/facebookincubator/muse-gadget-sdk/pull/521) |
| Описание гаджета | `device_family: "gadget"`, стабильный model_id, metadata.model_name, `device.guide` — Markdown до 4096 байт с возможностями и ограничениями; опциональные gadget- node IDs для новых установок, сохранение существующих ID. Сверить регистрацию и команды iPhone/iPad. | [#333](https://github.com/facebookincubator/muse-gadget-sdk/pull/333), [#414](https://github.com/facebookincubator/muse-gadget-sdk/pull/414) |
| Прямой голосовой/видеозвонок | Linux получил двусторонний Opus и входящее H.264-видео Muse, Noise signaling, SRTP, UDP с TCP fallback. Сопоставить с ветками Pal Again 2.0 voice/video; наличие в SDK не гарантирует работу на конкретном аккаунте. | [#375](https://github.com/facebookincubator/muse-gadget-sdk/pull/375), [#382](https://github.com/facebookincubator/muse-gadget-sdk/pull/382) |
| Транскрипт, жизненный цикл и синхронные субтитры | События начала/конца ответа, частичный/полный транскрипт, PCM audio offsets; синхронизация текста с воспроизведением, обработка прерываний и barge-in. | [#340](https://github.com/facebookincubator/muse-gadget-sdk/pull/340), [#503](https://github.com/facebookincubator/muse-gadget-sdk/pull/503) |
| Wake word Hey Muse | Локальная модель `models/hey_muse.pte` (~23 KB, int8, ExecuTorch), микрофонный pre-roll, opt-in. ESP32 запускает голосовую заметку, Linux — realtime call. Для iOS исследовать перенос модели/front end, энергопотребление, разрешения и допустимость фонового режима; не обещать системный wake word. | [#343](https://github.com/facebookincubator/muse-gadget-sdk/pull/343), [#325](https://github.com/facebookincubator/muse-gadget-sdk/pull/325) |
| Интерактивные варианты ответа Muse | Отображение списка вариантов из ответа и отправка выбранного текста в чат, защита от повторных/устаревших выборов; проверить сохранение selection state и scopes. Нативный SwiftUI picker возможен как отдельная функция. | [#406](https://github.com/facebookincubator/muse-gadget-sdk/pull/406), [#509](https://github.com/facebookincubator/muse-gadget-sdk/pull/509) |
| Приложения, создаваемые Muse (WASM) | Экспериментальная opt-in функция ESP32: Muse создаёт, устанавливает и запускает WebAssembly-модули с UI, canvas, анимацией, чатом, файлами, состоянием и hardware imports. Для Pal Again исследовать безопасную декларативную UI-модель либо иной разрешённый Apple подход. Upstream WAMR trust model не является полноценной security sandbox; нельзя предполагать допустимость загрузки исполняемого кода в App Store. | [#407](https://github.com/facebookincubator/muse-gadget-sdk/pull/407) |
| Home Link: UDP discovery | VM через гаджет может обращаться к LAN broadcast/multicast (mDNS, SSDP и vendor protocols), расширенный `device.discover`. Для iOS проверить локальные разрешения, multicast entitlement при необходимости, ограничения background и пользовательское одобрение. | [#486](https://github.com/facebookincubator/muse-gadget-sdk/pull/486), [#490](https://github.com/facebookincubator/muse-gadget-sdk/pull/490) |
| Home Link: net.forward | Временная переадресация LAN TCP/UDP портов в VM для обратных событий устройств и media fetch. ESP32-реализация NAPT не переносится напрямую на iOS; отдельно оценить Network Extension, entitlement, безопасность и ограничения ОС. | [#487](https://github.com/facebookincubator/muse-gadget-sdk/pull/487) |
| Новый musegadgets BLE protocol | Аудио, push-to-talk, settings, offline clips, link modes, token proof, device session, UI/video streams, кредитное управление потоком, Forget. Это полноценный BLE transport, в отличие от первоначального Bluetooth pairing Pal Again. Экспериментально; официальный Muse app gate и совместимость конкретных версий требуют живой проверки. | [#523](https://github.com/facebookincubator/muse-gadget-sdk/pull/523), [#525](https://github.com/facebookincubator/muse-gadget-sdk/pull/525) |
| Portable Link setup / device session / RNG | C99-библиотеки pairing v5, token-only provisioning, token proof, sealed credentials/data session и генератор случайных чисел; возможны эталонные тест-векторы для Swift без обязательного переноса C. | [#524](https://github.com/facebookincubator/muse-gadget-sdk/pull/524) |
| BLE relay к Muse VM | Гаджет может использовать подключённый телефон для VM session, а не собственный Wi-Fi. Проверить топологию, роли CoreBluetooth, iOS background lifecycle, Muse app gate и совместимость с текущей прямой Noise-сессией. | [#523](https://github.com/facebookincubator/muse-gadget-sdk/pull/523), [#525](https://github.com/facebookincubator/muse-gadget-sdk/pull/525) |
| Live Call over BLE | `mg_command_live_call` (0x85), `mg_command_subtitle` (0x87), управление звонком, громкость, статусы, субтитры, входящее видео; звонок проходит через подключённое официальное приложение Muse. Это отдельный путь от прямых звонков Pal Again. | [#526](https://github.com/facebookincubator/muse-gadget-sdk/pull/526) |
| Интерактивные UI/video streams | Muse Gadgets Test для iPhone отправляет экран/веб-страницу/видео на BLE-гаджет, получает touch-back и HID; есть audio/mic test и bench tools. Pal Again потенциально может стать принимающим гаджетом, но направление потока не означает, что Muse уже умеет генерировать произвольный UI таким способом. Проверить официальный клиент; screen sharing пока не имеет полного шифрования кадров по BLE. | [#528](https://github.com/facebookincubator/muse-gadget-sdk/pull/528) |
| Офлайн-очередь голосовых заметок | Хранение клипов без сети, повторная доставка до подтверждения, сохранение состояния и удаление контента при смене владельца. Для iOS — локальная защищённая очередь, дедупликация, явный статус доставки; проверить уже реализованные механизмы. | [#460](https://github.com/facebookincubator/muse-gadget-sdk/pull/460), [#525](https://github.com/facebookincubator/muse-gadget-sdk/pull/525) |
| Аудио и видеокодеки | LC3/SBC для BLE; H.264/VP8 — переносимые библиотеки и оптимизации CPU/RAM. Для iOS сначала оценить AVFoundation/VideoToolbox и необходимость отдельных декодеров. MCU-оптимизации сами по себе не являются функциями приложения. | [#522](https://github.com/facebookincubator/muse-gadget-sdk/pull/522), [#540](https://github.com/facebookincubator/muse-gadget-sdk/pull/540) |
| Уведомление о позднем ответе | Не терять поздний ответ; визуальная/звуковая индикация и доставка transcript-only replies. Это не APNs и не серверные push-уведомления iOS. | [#268](https://github.com/facebookincubator/muse-gadget-sdk/pull/268), [#424](https://github.com/facebookincubator/muse-gadget-sdk/pull/424), [#425](https://github.com/facebookincubator/muse-gadget-sdk/pull/425) |
| UI и управление | Latest Reply, пять размеров текста, прогресс ответа, несколько сообщений в одном turn, Markdown/plain text, emoji, CJK, светлая/тёмная тема, жест громкости, touch/lock/passcode; сравнить с существующим SwiftUI и accessibility. | [#393](https://github.com/facebookincubator/muse-gadget-sdk/pull/393), [#457](https://github.com/facebookincubator/muse-gadget-sdk/pull/457), [#334](https://github.com/facebookincubator/muse-gadget-sdk/pull/334), [#510](https://github.com/facebookincubator/muse-gadget-sdk/pull/510), [#465](https://github.com/facebookincubator/muse-gadget-sdk/pull/465), [#401](https://github.com/facebookincubator/muse-gadget-sdk/pull/401) |
| Движение и таймер | Lift-to-wake, face-down quiet, локальный foreground Timer с выбором времени; проверить, что можно сделать через CoreMotion и системные уведомления без обещания пробуждения suspended app. | [#464](https://github.com/facebookincubator/muse-gadget-sdk/pull/464), [#479](https://github.com/facebookincubator/muse-gadget-sdk/pull/479) |
| Фото вместе с голосом | Отправка фотографии и голосовой заметки в одном turn; проверить пользовательский сценарий и payload, не только отдельные медиа. | [#219](https://github.com/facebookincubator/muse-gadget-sdk/pull/219) |
| Надёжность и безопасность | История соединений, восстановление зависшего tunnel, проверка сохранённой пары, обработка токенов, известные server hosts, TLS trust store, отчёт о сбое при следующей регистрации с правилами удаления. Сопоставить с iOS reconnect, Keychain, diagnostics opt-in и защитой персональных данных. | [#372](https://github.com/facebookincubator/muse-gadget-sdk/pull/372), [#338](https://github.com/facebookincubator/muse-gadget-sdk/pull/338), [#505](https://github.com/facebookincubator/muse-gadget-sdk/pull/505), [#507](https://github.com/facebookincubator/muse-gadget-sdk/pull/507), [#506](https://github.com/facebookincubator/muse-gadget-sdk/pull/506) |
| Дополнительные device skills | Upstream пополнился интеграциями Sony Bravia, Samsung TV, Fire TV, Amazon Echo, Music Assistant, Nanoleaf, NUT UPS, UPnP gateways, Tuya, Bambu Lab, HomeWhiz, VeSync, Pentair, Pixoo и другими. Это навыки для Muse и доступных транспортов, не автоматически доступные iOS API. Сверять с [живым каталогом skills](https://github.com/facebookincubator/muse-gadget-sdk/blob/main/skills/CATALOG.md). | [skills/CATALOG.md](https://github.com/facebookincubator/muse-gadget-sdk/blob/main/skills/CATALOG.md) |
| Zephyr, firmware updates, product hooks | Новый Zephyr target nRF54L15, BLE MCUmgr/SMP update, model binding, safe boot и расширяемые product commands. Старый `device.ota` удалён из SDK 14 ноября. Для Pal Again полезны протокол/тесты; обновления самого iOS-приложения через App Store/TestFlight. | [#527](https://github.com/facebookincubator/muse-gadget-sdk/pull/527), [#537](https://github.com/facebookincubator/muse-gadget-sdk/pull/537), [#402](https://github.com/facebookincubator/muse-gadget-sdk/pull/402), [#511](https://github.com/facebookincubator/muse-gadget-sdk/pull/511) |

## Дополнительные возможности и уточнения SDK — сверка 2 декабря 2026

| Возможность | Назначение / применимость к iOS | Источник |
|---|---|---|
| Full-duplex software AEC | Эхоподавление при активном микрофоне во время речи ассистента, возможность hands-free перебивания. В Pal Again ручное перебивание уже реализовано; голосовой full duplex требует отдельного исследования, не замены рабочего ручного режима. | [#382](https://github.com/facebookincubator/muse-gadget-sdk/pull/382) |
| Прокси | HTTP CONNECT / SOCKS5, авторизация и сетевые профили; проверить облачные транспорты, прямой LAN и отсутствие неявного fallback. | [#437](https://github.com/facebookincubator/muse-gadget-sdk/pull/437), [#426](https://github.com/facebookincubator/muse-gadget-sdk/pull/426) |
| Remote Mirror | Экран, звук, касания и клавиатура через кабель ESP32, запись и несколько гаджетов. Для Apple нужен отдельный защищённый канал собственного приложения. | [#418](https://github.com/facebookincubator/muse-gadget-sdk/pull/418) |
| Command Guard | Опциональный Linux-пример: allow/confirm/block, scope check, журнал с контролем целостности. | [#274](https://github.com/facebookincubator/muse-gadget-sdk/pull/274) |
| Voice note toggle / защита от коротких записей | Нажатия для начала/отправки, фильтрация случайных коротких записей, pre-roll. | [#297](https://github.com/facebookincubator/muse-gadget-sdk/pull/297), [#311](https://github.com/facebookincubator/muse-gadget-sdk/pull/311) |
| Spoken-turn hint | Опциональный device hint для коротких голосовых ответов; не гарантирует снижение задержки. | [#319](https://github.com/facebookincubator/muse-gadget-sdk/pull/319) |
| TLS session resumption | Сохранение TLS session при DNS/TCP отказе, сброс при ошибке TLS. | [#468](https://github.com/facebookincubator/muse-gadget-sdk/pull/468), [#475](https://github.com/facebookincubator/muse-gadget-sdk/pull/475) |
| Gadget Apps API 1.2 (draft) | Capability Registry и аппаратные потоки, `app.api`, установка/каталог/запуск/остановка, локальный WASM runtime, UI/canvas, события, сохранение состояния на VM, локальные файлы, статус/логи и manifest permissions. Требуется проверка iOS runtime, scopes, App Review; это не готовый SwiftUI SDK. | [#407](https://github.com/facebookincubator/muse-gadget-sdk/pull/407), [#412](https://github.com/facebookincubator/muse-gadget-sdk/pull/412), [#435](https://github.com/facebookincubator/muse-gadget-sdk/pull/435), [SDK](https://github.com/facebookincubator/muse-gadget-sdk/tree/main/esp32/components/muse_apps/sdk) |
| My Muse: синхронизация и кеш | ETag/304, согласованность диапазонов, выбор размера/формата still_renditions, 202 Retry-After, повтор сохранения; клипы на ESP32-S31 как отдельное экспериментальное расширение. | [#551](https://github.com/facebookincubator/muse-gadget-sdk/pull/551), [#562](https://github.com/facebookincubator/muse-gadget-sdk/pull/562), [#566](https://github.com/facebookincubator/muse-gadget-sdk/pull/566), [#572](https://github.com/facebookincubator/muse-gadget-sdk/pull/572) |
| Защита авторизации | Запрет переноса токенов при редиректах между origin, временные ошибки не должны приводить к ошибочной отвязке. | [#565](https://github.com/facebookincubator/muse-gadget-sdk/pull/565), [#570](https://github.com/facebookincubator/muse-gadget-sdk/pull/570) |

Открытые предложения (не считать доступными функциями): [#575](https://github.com/facebookincubator/muse-gadget-sdk/pull/575) — переход новых сопряжений на gadget-, сохранение сохранённых node ID; отдельная миграция старых записей. [#543](https://github.com/facebookincubator/muse-gadget-sdk/pull/543) — Android companion skill с allowlisted templates, структурированным подтверждением исполнения и расширяемыми модулями; архитектурный ориентир, не iOS API.

Последний проверенный upstream commit: [5de5b37](https://github.com/facebookincubator/muse-gadget-sdk/commit/5de5b3715b68d3d564e707cf33830e3fb42e6020) от 1 декабря 2026. После предыдущей сверки — 18 коммитов. Предыдущий каталог сохранён для истории. 

## Отдельные идеи и существующие задачи Pal Again

- [Issue #4](https://github.com/exrector/muse-gadget-ios/issues/4): opt-in APNs + Cloudflare Worker, запрос обратной связи TestFlight, нативный переход к форме обратной связи. Это собственная продуктовая инфраструктура, не push-канал Muse.
- Apple TV: [прототип](Docs/AppleTV/README.md), сопряжение, регистрация и caption уже проверены; отдельный продукт и расширение возможностей пока не обязательны.
- HomePod: выбор устройства ввода/вывода для звонка требует отдельной проверки AVAudioSession и фактической доступности маршрута; не считать подтверждённым.
- Исходные задачи: серверная история, Stop/Cancel, health, полноэкранное чтение, side chats, документы, локальные протоколы и датчики сохраняются в верхней части плана. Перед назначением работ сверять со свежим кодом и ветками 2.0: часть функций могла быть уже реализована после исходного аудита.

## Правило дальнейшего обновления каталога

При следующей сверке зафиксировать дату и SHA upstream main; просмотреть коммиты после этого SHA, отделить merged от открытых PR, обновлять таблицу новыми возможностями и изменениями протокола независимо от намерения их внедрить. Открытые предложения указывать отдельно, не выдавая за доступные API. Не изменять приоритеты, код приложения или pinned SDK submodule без отдельной задачи.

Открытые предложения на момент сверки, для справки: [#543](https://github.com/facebookincubator/muse-gadget-sdk/pull/543) — Android companion skill, не iOS; [#539](https://github.com/facebookincubator/muse-gadget-sdk/pull/539) — дополнительный экспериментальный ESP32 avatar renderer; [#538](https://github.com/facebookincubator/muse-gadget-sdk/pull/538) — Stack-Chan robot support. Не считать их частью main без проверки слияния.
