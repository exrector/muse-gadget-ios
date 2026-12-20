# Licensing scope

The original **Pal Again for iOS and iPadOS** material in this revision is
available under the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE), only to the
extent that exrector holds the rights to license it. This covers the original
app, its iOS extensions, and its own documentation, tests, and tools. The
license terms are based on [The Shop's MITNC-1.0](https://github.com/the-shop/mitnc/tree/c60939f0d38bcd3368c16680de33d2cf96adb87a).
This revision is source-available.

The following material **does not switch to MITNC**:

| Material | Terms |
| --- | --- |
| [Muse Gadget SDK](https://github.com/facebookincubator/muse-gadget-sdk), referenced by `Vendor/muse-gadget-sdk` | Upstream Apache-2.0 and accompanying notices |
| [Vendored portable implementation](Vendor/mlkem-native-v6/UPSTREAM.md) | The licenses and notices documented in the vendored directory |
| Meta-derived ports: `MuseCallJoin.swift`, `MuseH264.swift`, `MuseMediaSession.swift`, `MuseSRTP.swift`, and `MuseSTUN.swift` in `App/Sources/Protocol/` | [Apache-2.0](LICENSES/Apache-2.0.txt); this exception covers the listed files in full |
| `App/Sources/UI/MainViewController.swift` and `App/Sources/UI/PermissionsViewController.swift` | [Apache-2.0](LICENSES/Apache-2.0.txt); these files are excluded in full to preserve existing contribution terms |
| Standalone macOS material in `MacApp/` and diagnostics service material in `DiagnosticsBackend/` | Unchanged: [Apache-2.0](LICENSES/Apache-2.0.txt) where no separate terms apply |
| Other third-party contributions, assets and dependencies, including any with separate notices | Their existing terms; MITNC grants no rights in those materials and does not replace their notices |

The exceptions above do not grant Apache-2.0 rights to new original material
covered by MITNC, and MITNC does not restrict any rights granted separately
by upstream authors or other rights holders. See [NOTICE](NOTICE) for attribution.

Copies already obtained under Apache-2.0, including earlier releases and
repository revisions such as [`9812698`](https://github.com/exrector/muse-gadget-ios/tree/98126984e25352193b86922a9c0d02d850643092),
retain the rights granted by that license. This change is not retroactive.
