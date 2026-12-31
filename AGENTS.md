# AGENTS.md

## Rights and authorized automation

This file is not a grant of access or AI-processing rights. Original Pal Again
material is covered by [LICENSE](LICENSE) and the [AI rights reservation](AI-POLICY.md).
Only exrector's express task-specific authorization permits processing on the
rights holder's behalf; no independent training or reuse is authorized.
Preserve upstream licenses, copyright and attribution notices. For new
materials, verify rights and update [REUSE.toml](REUSE.toml); see
[CONTRIBUTING.md](CONTRIBUTING.md).

# **КРИТИЧЕСКИ ВАЖНО: РЕАЛЬНЫЕ USB-УСТРОЙСТВА И ТЕСТОВЫЕ ВЕТКИ**

## **НИКОГДА НЕ ОБЪЯВЛЯТЬ IPHONE ИЛИ IPAD НЕДОСТУПНЫМ ТОЛЬКО ПО `devicectl`, `xcdevice` ИЛИ `ios-remote`**

Старые устройства и старые версии iOS могут быть полностью доступны через USB, но отображаться
в CoreDevice неполно: без имени, UDID или состояния `available`. В частности, iPhone 6s с iOS 15
в этом проекте штатно устанавливается и тестируется через `libimobiledevice`.

Перед любым выводом о недоступности подключённого устройства обязательно выполнить:

```sh
idevice_id -l
cfgutil list
ideviceinfo -u <UDID> -k ProductVersion
ideviceinfo -u <UDID> -k DeviceName
```

Для установки на USB-устройство использовать существующий production bundle приложения:

```sh
ideviceinstaller -u <UDID> upgrade /absolute/path/to/MuseGadgetLegacy.app
```

`upgrade` заменяет установленную сборку с тем же bundle identifier и сохраняет её данные.

## **ТЕСТОВАЯ GIT-ВЕТКА НЕ ОЗНАЧАЕТ ВТОРОЙ ЭКЗЕМПЛЯР ПРИЛОЖЕНИЯ**

- Изменения разрабатывать в отдельной Git-ветке от зафиксированного рабочего состояния.
- `main` при этом не менять и не передвигать.
- На реальном устройстве обновлять обычный `com.exrector.MuseGadgetLegacy`.
- Не собирать и не устанавливать `DeviceTest` / `com.exrector.MuseGadgetLegacy.DeviceTest`, если
  пользователь прямо не попросил отдельный параллельный экземпляр приложения.
- Не удалять production-приложение перед установкой: использовать `upgrade`, чтобы сохранить данные.
- Не вовлекать другие устройства в регресс-тест без явной необходимости или просьбы пользователя.

Если нужны снимки экрана, запуск, Home или касания на iOS 16 и старше, помнить: `ios-remote` их не
поддерживает. Использовать USB-инструменты `libimobiledevice` и уже настроенный WDA/pymobiledevice3;
не требовать от пользователя переподключения или нового pairing, пока `idevice_id` и `cfgutil`
видят устройство.

## **PIP: НЕ ВЫДУМЫВАТЬ ПОРОГ ВЕРСИИ И НЕ ПОВТОРЯТЬ СТАРЫЕ ЭКСПЕРИМЕНТЫ**

- Нативный video-call PiP через `AVPictureInPictureVideoCallViewController` и
  `ContentSource(activeVideoCallSourceView:contentViewController:)` официально доступен с
  **iOS/iPadOS 15.0**. Нельзя без нового физического доказательства вводить порог 16, 17 или 18.
- iOS 16 изменила правила фонового доступа к локальной камере. Это не минимальная версия для
  показа удалённого `AVSampleBufferDisplayLayer` в video-call PiP.
- Рабочий результат на iPad нельзя автоматически переносить на iPhone той же или другой версии:
  форм-фактор и версия ОС являются разными переменными.
- Каждое новое физическое устройство сначала проверять на чистом нативном video-call пути — без
  sample-buffer playback-обхода, ручного поворота, квадратного/16:9 кропа и подмены clean aperture.
- Перед новым экспериментом обязательно открыть и дополнить, а не переписать,
  [`Docs/PIP-PHYSICAL-TEST-MATRIX.md`](Docs/PIP-PHYSICAL-TEST-MATRIX.md). Уже проваленные варианты
  не повторять без новой гипотезы и заранее записанного отличия теста.
- Сборка, установка и `isPictureInPictureSupported == true` не считаются подтверждением PiP.
  Подтверждение требует реального звонка, выхода Home, видимого плавающего видео и возврата в
  приложение; ориентация проверяется отдельно.

## Project location

This is the canonical checkout. Keep the project in its original checkout; never move active development into a Codex session, history or archive directory.

## Before changing protocol code

1. Read `README.md`, `SECURITY.md` and `Docs/PROTOCOL-STATUS.md`.
2. Compare behavior with the pinned official SDK in `Vendor/muse-gadget-sdk`.
3. Never copy credentials or profiles from the local museSDK directory.
4. For Muse parity modernization, read
   [`Docs/MUSE-PARITY-DELIVERY-PLAN.md`](Docs/MUSE-PARITY-DELIVERY-PLAN.md) and its linked private
   evidence set before selecting a patch. Update its status only after verified implementation.

## Non-negotiable rules

- Never commit SDK tokens, device tokens, Apple signing credentials or user conversations.
- Do not claim pairing, VM registration, command delivery, chat or voice works without live end-to-end evidence.
- BLE is a temporary pairing transport. Daily runtime must not depend on proximity to the phone that runs Muse.
- iOS commands are an explicit allowlist. Do not emulate Linux `system.run`, arbitrary `file.read` or `file.write`.
- A remote command never gains reach on its own: each new Shortcut name and each new local host and port needs a tap on the device, and `lan.request` stays limited to private IPv4 and `.local` hosts.
- Protected iOS capabilities require user-granted permissions and must fail closed.
- Preserve Apache 2.0 headers and notices when adapting upstream code.

## Verification

```sh
./Tools/run-protocol-smoke.sh

xcodebuild \
  -project MuseGadgetLegacy.xcodeproj \
  -scheme MuseGadgetLegacy \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/muse-gadget-ios-derived \
  CODE_SIGNING_ALLOWED=NO \
  build-for-testing
```

## Connected Physical iOS/iPadOS Devices (USB / Wi-Fi)

**STRICT RULE — NEVER use a second app name or second bundle ID (`Pal Again Test` / `DeviceTest` / `.DeviceTest`).** Always build and install the single primary app **`Pal Again`** (`-configuration Debug`, `com.exrector.MuseGadgetLegacy`) directly over the existing installation so pairing, Keychain credentials, and history stay intact.

Never truncate `xcrun devicectl list devices` with `head` (simulators are sorted alphabetically before physical devices). For **iOS 15 devices (iPhone 6s)**, `devicectl` only shows an ECID without UDID — always check **both** `devicectl` and `idevice_id -l`:

```sh
xcrun devicectl list devices | grep -i physical
idevice_id -l
```

Test hardware includes iPhone 15 Pro Max, iPad (6th generation) and iPhone 6s.
Choose the intended device from the live list above. Keep device names and UDIDs out of the repository.

Build and install **`Pal Again`** (`Debug`, `com.exrector.MuseGadgetLegacy`):

```sh
xcodebuild \
  -project MuseGadgetLegacy.xcodeproj \
  -scheme MuseGadgetLegacy \
  -configuration Debug \
  -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/muse-ios-device-build \
  CODE_SIGN_STYLE=Automatic \
  PROVISIONING_PROFILE_SPECIFIER="" \
  -allowProvisioningUpdates \
  build

# iOS 17+:
xcrun devicectl device install app --device <UDID> /tmp/muse-ios-device-build/Build/Products/Debug-iphoneos/MuseGadgetLegacy.app
xcrun devicectl device process launch --device <UDID> com.exrector.MuseGadgetLegacy

# iOS 15 (iPhone 6s) — MUST package as .ipa and use `ideviceinstaller -w upgrade`:
rm -rf /tmp/muse-ios-ipa && mkdir -p /tmp/muse-ios-ipa/Payload
ditto /tmp/muse-ios-device-build/Build/Products/Debug-iphoneos/MuseGadgetLegacy.app /tmp/muse-ios-ipa/Payload/MuseGadgetLegacy.app
(cd /tmp/muse-ios-ipa && ditto -c -k --sequesterRsrc --keepParent Payload PalAgain.ipa)
ideviceinstaller -u "$UDID" -w upgrade /tmp/muse-ios-ipa/PalAgain.ipa
```

> Note: If `ideviceinstaller` / `ideviceinfo` reports `Could not connect to lockdownd: Mux error (-8)` on `iPhone 6s`, the USB mux session is stale or the phone is locked — unlock the phone and replug the Lightning cable, then retry.

## USB Screen Recording (QuickTime / `Valeria`)

On iOS, enabling `VoiceProcessingIO` (`setVoiceProcessingEnabled(true)`, used by Full Duplex on speaker) breaks audio routing to QuickTime USB screen capture (`Valeria`). Native Muse (`HatchApp`) uses plain `Remote IO` (`hasEchoCancelledInput = NO`). `MuseVoiceCall` automatically falls back to `Remote IO` when `isScreenOrSystemAudioCaptured()` is true (`UIScreen.main.isCaptured`, `.airPlay`, or `Valeria`).
