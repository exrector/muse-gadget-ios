# Contributing to Pal Again

Pal Again exists to give older iPhones and iPads a useful second life. Contributions are welcome: code, device testing, translations, accessibility reviews, documentation and reproducible bug reports all help.

## Contribution rights and approval

For new copyrightable contributions, read and explicitly accept
[Pal Again Contributor Agreement 1.0](CONTRIBUTOR-AGREEMENT.md) in the pull
request. The contributor retains ownership; the separate grant lets the
maintainer distribute the contribution in official paid and free builds.
Each rights holder must accept before merge. The maintainer records the
acceptance and verifies provenance; a commit sign-off alone is not a substitute.

Do not use AI systems to process protected Pal Again material without the
maintainer's express task-specific permission. See [how to request permission](LICENSE-SCOPE.md#permission-requests) before sharing any protected source with an AI tool. Disclose any AI-assisted
contribution, the source and permission for any external material, and
required attribution. Preserve upstream notices. The project may decline
contributions with unverified rights or unauthorized AI processing.

Ordinary bug reports and suggestions do not require a contributor agreement.

## Before opening a pull request

1. Read [BUILDING.md](Docs/BUILDING.md) and build the current `main` branch.
2. Never commit an SDK Token, pairing credential, Apple signing certificate or personal chat data.
3. Keep the deployment target at iOS 15 unless a change is explicitly discussed.
4. Preserve English and Russian localization for user-facing text.
5. Run the test suite and describe the physical device and OS version used for verification.

## Report a bug or propose a feature

Open a [GitHub issue](https://github.com/exrector/muse-gadget-ios/issues) with the device model, OS version, the exact action performed and the visible result. Redact tokens, account identifiers and private conversation content.

For protocol work, link the relevant upstream Muse Gadget SDK behavior and state clearly whether the result was verified on a physical device.
