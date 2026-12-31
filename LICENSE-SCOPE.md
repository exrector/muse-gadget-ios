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

The following material **does not switch to the Pal Again license**:

| Material | Terms |
| --- | --- |
| [Muse Gadget SDK](https://github.com/facebookincubator/muse-gadget-sdk), referenced by `Vendor/muse-gadget-sdk` | Upstream Apache-2.0 and accompanying notices |
| [Vendored portable implementation](Vendor/mlkem-native-v6/UPSTREAM.md) | The licenses and notices documented in the vendored directory |
| Meta-derived ports: `MuseCallJoin.swift`, `MuseH264.swift`, `MuseMediaSession.swift`, `MuseSRTP.swift`, and `MuseSTUN.swift` in `App/Sources/Protocol/` | [Apache-2.0](LICENSES/Apache-2.0.txt); this exception covers the listed files in full |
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
