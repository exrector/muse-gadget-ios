# Pal Phone Pair

Experimental local Mac helper for pairing Pal Again with the official Muse app on the same iPhone. Use it only with your own phone on a trusted Mac. The Mac presents the phone's existing gadget identity over Bluetooth, then hands the new credentials back to that phone. It does not run a second Muse client.

## Requirements

- A Bluetooth-capable Mac with Xcode, Python 3 and an iPhone already trusted by Xcode. Keep the phone unlocked, near the Mac and connected by USB or Xcode Wi-Fi.
- A development build of Pal Again from this branch on the iPhone, with a saved Muse SDK token and no device pairing. Release builds have no import handler. Use the regular app identifier and upgrade in place.
- The same SDK token available on the Mac, either entered at a hidden Terminal prompt or previously saved by Pal Mac. Never put the token in a command, a source file or a ticket.
- Sign in to the official Muse app on the phone. Enable Developer Mode in its Devices settings if needed.

## Run from the repository root

```sh
bash Tools/PhonePair/build.sh
xcrun devicectl list devices
python3 Tools/PhonePair/pair.py check PHONE_UDID --keychain
python3 Tools/PhonePair/pair.py pair PHONE_UDID --keychain
```

Replace PHONE_UDID with the physical phone's identifier. Omit --keychain to enter the SDK token privately. The check restarts Pal Again and verifies a fresh request without advertising or writing device credentials. Pair also restarts Pal Again. Do not start another check or pair during a session.

1. Allow Bluetooth on the Mac if prompted. Wait for the advertised gadget name in Terminal.
2. On the same iPhone, open Muse → Settings → Devices → +. Select the newly advertised MG-mac in the add-device list. The six-character phone suffix in Terminal is the logical gadget identity. Only proceed if you started this session and recognize the device. If offered Current Wi-Fi, select it. The phone uses its existing connection.
3. Keep the phone connected. After Bluetooth provisioning, the helper launches Pal Again to finish. The Terminal receipt confirms Keychain storage. Check Online separately for VM registration.

## Safety and recovery

Each run uses a fresh UUID and a ten-minute ticket. The phone checks its own time. The two clients derive separate request and transfer keys from the SDK token via HKDF-SHA256. The helper authenticates the ticket with HMAC-SHA256 and binds the AES-GCM response to the exact request. The Mac handles credentials in memory and stages only a sealed result in a private temporary directory. The phone accepts only the active ticket, its own identity and the SDK's listed server addresses. An insert-only Keychain write prevents replacement. Neither device's existing pairing is exported. The SDK's community BLE pairing has no hardware attestation. Use a trusted environment.

Ctrl-C cancels the helper. If interrupted after Muse issues credentials, check Pal Again before retrying. An interrupted handoff can leave a device entry in Muse. Do not remove an existing gadget or erase app data. The helper remains installed for later use. Rebuild after changing Swift sources.
