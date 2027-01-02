# Licensing scope

The original **Pal Again** material in this revision (iOS, iPadOS, macOS in
`MacApp/`, and `DiagnosticsBackend/`) is offered under the
[Pal Again Noncommercial and No AI License 1.0](LICENSE)
(`LicenseRef-PalAgain-NC-NoAI-1.0`), only to the extent that exrector holds
the necessary rights. It includes original apps, extensions, documentation,
research, tests, tools and original implementations when first published.
Personal use and noncommercial builds are permitted under the applicable terms.
**Commercial use and AI processing of protected original Pal Again material
are prohibited under the public license.** Only exrector, as the rights holder,
may grant a separate exception through express written authorization. No such
exception is available to Anthropic or the other excluded parties defined in
the license. Pal Again is source-available, not OSI open source.

## Practical examples

The public license allows individuals to inspect, build, run, study, modify
and share original Pal Again material solely for noncommercial purposes,
subject to the license conditions and required attribution.

The following uses are outside the noncommercial grant and require separate
express written authorization from exrector:

- Selling the application, modified builds, access to them, or distributing
  copies for payment.
- Incorporating protected Pal Again code or assets into a commercial product,
  a paid service, a monetized application, or commercial development.
- Operating or deploying protected material for a business or commercial
  advantage, even if the resulting software is never sold to the public.
- Using a free distribution as promotion for a commercial offering, or
  obtaining compensation tied to protected material. Donations, sponsorships
  or cost reimbursements associated with a derivative build are not
  automatically an exemption; ask before undertaking such an arrangement.

Free personal builds and legitimate noncommercial contributions remain
welcome. No general exception is granted for AI-assisted personal development,
including analysis, debugging and patch generation with a model. A contributor
who wishes to use an AI assistant with protected material must first request
task-specific written authorization. Ordinary non-AI tools and the intended
operation of the application remain permitted as stated in the license.

## Permission requests

Email [support@exrector.com](mailto:support@exrector.com) with the subject
`Pal Again — permission request`. Include:

- The requesting person or organization and contact details.
- The exact material or version, intended use, distribution or commercial
  model, and duration.
- If AI processing is requested, the specific task, tool/provider, data
  required and retention or reuse arrangements.

Do not send tokens, private chats, or other sensitive data. Requests are
considered individually. Silence, public access, a contributor agreement or
an existing account with any provider is not permission. Only a separate
express written authorization from exrector grants the stated exception;
any such authorization remains subject to its specific scope and the license's
excluded-party provision. No approval is implied by this document.

## Upstream and third-party material

The following material **does not switch to the Pal Again license**:

| Material | Terms |
| --- | --- |
| [Muse Gadget SDK](https://github.com/facebookincubator/muse-gadget-sdk), referenced by `Vendor/muse-gadget-sdk` | Upstream Apache-2.0 and accompanying notices |
| [Vendored portable implementation](Vendor/mlkem-native-v6/UPSTREAM.md) | The licenses and notices documented in the vendored directory |
| Meta-derived ports: `MuseCallJoin.swift`, `MuseH264.swift`, `MuseMediaSession.swift`, `MuseSRTP.swift`, and `MuseSTUN.swift` in `App/Sources/Protocol/` | [Apache-2.0](LICENSES/Apache-2.0.txt); this exception covers the listed files in full |
| TinyASR diagnostic header in `App/Diagnostics/TinyASR/` | Its unmodified [Apache-2.0 license](App/Diagnostics/TinyASR/LICENSE); the header remains third-party material |
| Other third-party contributions, assets and dependencies, including any with separate notices | Their existing terms; The Pal Again license grants no rights in those materials and does not replace their notices |

File-level licensing metadata is recorded in [REUSE.toml](REUSE.toml).
[Media rights](ASSET-RIGHTS.md) and [brand rules](TRADEMARKS.md) distinguish
original assets and implementation from independently owned material.
Metadata is not proof of ownership or clearance; it preserves the applicable
rights boundaries. The [contributor agreement](CONTRIBUTOR-AGREEMENT.md) is a
separate affirmative grant for new accepted third-party contributions.

The exceptions above do not grant Apache-2.0 rights to new original material
covered by the Pal Again license. The Pal Again license does not restrict any
rights granted separately by upstream authors or other rights holders. See [NOTICE](NOTICE) for attribution.

Copies already obtained under Apache-2.0, including earlier releases and
repository revisions such as [`9812698`](https://github.com/exrector/muse-gadget-ios/tree/98126984e25352193b86922a9c0d02d850643092),
retain the rights granted by that license. This change is not retroactive.

Copies validly licensed under [MITNC-1.0](https://github.com/exrector/muse-gadget-ios/blob/c45b30a1f7ca825daeae187a4241b5360e51fab4/LICENSES/MITNC-1.0.txt) before this change likewise retain those rights, subject to their original terms. Neither earlier license is retroactively revoked.
