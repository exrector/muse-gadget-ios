# Pal Again Privacy Policy

Last updated: January 2, 2027

Pal Again is an independent iOS and iPadOS client. Its source is publicly available under the terms described in the [licensing scope](LICENSE-SCOPE.md). It contains no advertising SDK and does not track people across apps or websites.

## Optional testing statistics and crash diagnostics

Pal Again asks once, after pairing, whether to send testing statistics. They stay off until you agree. If you agree, the app periodically sends an anonymous random installation identifier, a new random identifier for each app session, timestamps, app version and build number, device model, operating-system version, language, TestFlight status, and short technical events such as “pairing started,” “connection registered,” “voice note sent,” “command failed,” or call timing and transport counters. It also sends Apple MetricKit crash and hang reports when iOS provides them.

The random installation identifier is created by Pal Again and is not an Apple advertising or device identifier. These data are not linked to your identity and never contain chat text or call transcripts, Muse tokens, account details, gadget names, filenames, photos, audio, document contents, network addresses, Shortcut names or local-network targets. You can turn sharing off in Settings at any time; queued events and reports are then deleted from the device.

Testing events are sent in small batches to a developer-operated Cloudflare Worker and stored in an EU-hosted Cloudflare D1 database for up to 90 days solely to understand testing, reproduce problems and improve the app. MetricKit reports are stored for up to 30 days. Raw IP addresses are not stored. A salted one-way hash of the source IP is retained for no more than 48 hours only to protect the receiver from abuse. Cleanup after accepted uploads enforces these limits.

## Data stored on your device

- Your Muse Gadget SDK Token and pairing credentials are stored in the iOS Keychain.
- Chat history and selected preferences are stored on the device.
- A bounded connectivity journal stores fixed technical event codes, counts and timestamps for the current pairing locally to help diagnose connection issues. It does not store chat, tokens, network addresses or audio. Only the technical summary is included in a requested health/status reply; the backing file and pairing marker are not sent. Removing the pairing clears its local journal.
- If you enable iCloud chat sync, chat text is stored in your private iCloud key-value store under your Apple ID.
- Photos stay on the device where they were selected or captured unless you explicitly send them to Muse.
- The front TrueDepth camera can measure distance to a surface in the center of the frame for a paired Muse request while using a compatible stand. Depth frames are processed on-device; the command returns numeric distance and measurement metadata, not a photo, depth map, or facial identity data. Optional local perception processes camera/depth frames on-device; only numeric observations can be shared when telemetry sharing is enabled.

You can clear local chat history, disable synchronization, revoke permissions, replace your SDK Token or remove the saved Muse pairing from the app's Settings screen.

## Data sent when you use Muse

Pal Again sends data when you use a feature, or when your paired Muse sends a command. Once you have granted an iOS permission, Muse can use it while the app is open on screen, with no further confirmation for each use. A new Apple Shortcut or local-network target always needs a tap on the device. Depending on what you use, this can include:

- chat messages and Muse responses;
- photos and voice notes you send;
- your voice during a live conversation with Muse, and Muse's voice and video back, while the conversation is open;
- camera captures and short voice recordings requested by Muse;
- device information requested by supported commands, such as location, motion, battery state or local-network results.

This information is sent to Muse services through the authenticated gadget connection. A live conversation with the "Video Calls with Muse's Avatar" setting on is a video call: its encrypted audio and video go directly between the device and Meta's media server for Muse (SRTP), as in the Muse Gadget SDK; the microphone sends only while the conversation window is open. Muse's handling of information is governed by its own privacy policy and terms.

## Permissions

Bluetooth and Local Network access support pairing and discovery. On a supported iPhone, Bluetooth can also control a compatible motorized stand when you enable the optional stand feature. Camera, microphone, location and motion access are requested separately and can be denied or revoked in iOS Settings. Pal Again continues to expose only the features allowed by the permissions you grant.

## Local network and Shortcuts

Pal Again asks before permanently allowing a Muse-requested Apple Shortcut or a local-network target. Approved items can be removed later in Settings.

## Contact and deletion requests

Pal Again has no developer-operated user-account database. For questions, bug reports, diagnostic-data deletion requests or privacy requests, write to support@exrector.com or open an issue in the [public repository](https://github.com/exrector/muse-gadget-ios/issues). **Send a Report** in Settings opens an email with the connection log, app version and device model, which you can read before sending. It never includes your chat or tokens. Do not include SDK Tokens, pairing credentials, private messages, photos or other secrets in an issue.

---

# Политика конфиденциальности Pal Again

Обновлено: 15 ноября 2026 года

Pal Again — независимый клиент для iOS и iPadOS. Исходный код доступен публично на [указанных в репозитории условиях](LICENSE-SCOPE.md). В приложении нет рекламных SDK и отслеживания человека между приложениями или сайтами.

После создания пары приложение один раз спрашивает разрешение на отправку статистики тестирования; до согласия она выключена. При согласии периодически отправляются случайный анонимный идентификатор установки, новый случайный идентификатор каждого запуска, время, версия приложения и сборки, модель устройства, версия системы, язык, признак TestFlight и короткие технические события: этапы настройки и подключения, используемые функции, результаты команд, ошибки, длительность и параметры связи звонков. Когда iOS предоставляет отчёты Apple MetricKit о сбоях и зависаниях, они также отправляются.

Идентификатор создаётся самим Pal Again и не является рекламным или аппаратным идентификатором Apple. Статистика не связана с личностью и не содержит текст чата или расшифровки звонков, токены Muse, данные аккаунта, имя гаджета, имена и содержимое файлов, фото, аудио, сетевые адреса, названия быстрых команд или локальные цели. Отправку можно отключить в настройках; очередь событий и отчётов на устройстве при этом удаляется.

События тестирования хранятся до 90 дней в размещённой в ЕС базе Cloudflare D1, а отчёты MetricKit — до 30 дней. Они используются только для анализа тестирования, воспроизведения проблем и улучшения приложения. Исходные IP-адреса не сохраняются; их односторонний хеш живёт не более 48 часов исключительно для защиты приёмника от злоупотреблений. Ежедневная автоматическая очистка обеспечивает эти сроки.

SDK Token и данные пары хранятся в iOS Keychain. История чата и настройки остаются на устройстве; при включённой синхронизации текст чата хранится в вашем личном iCloud. Фото, голос, сообщения и запрошенные данные устройства передаются Muse только при использовании соответствующей функции. В живом разговоре ваш голос уходит Muse, пока открыто окно разговора; с настройкой «Видеозвонки с аватаром Muse» это видеозвонок, и зашифрованные звук и видео идут напрямую между устройством и медиасервером Meta для Muse, как в Muse Gadget SDK. Разрешения можно отозвать в настройках iOS, а историю, синхронизацию и пару — удалить в настройках Pal Again.

TrueDepth используется для измерения расстояния до поверхности в центре кадра по запросу Muse при подключённой совместимой подставке. Кадры глубины обрабатываются локально, Muse получает числовое расстояние и параметры измерения без фото, карты глубины и идентификации лица. При включённом локальном восприятии кадры обрабатываются на устройстве; числовые наблюдения доступны Muse только при включённой передаче телеметрии.

Вопросы и запросы можно отправить на support@exrector.com или оставить в [Issues репозитория](https://github.com/exrector/muse-gadget-ios/issues), не публикуя токены, данные пары, личные сообщения, фотографии и другие секреты.
