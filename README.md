# CloudStream iOS (Native Swift 6 / SwiftUI)

A native iOS 17+ / iPadOS 17+ media center reverse-engineered from [`recloudstream/cloudstream`](https://github.com/recloudstream/cloudstream) (`master`, GPL-3.0).

## Architecture Mapping (Android Kotlin → iOS Swift)
| Android (`recloudstream/cloudstream`) | iOS (`CloudStreamIOS`) |
| --- | --- |
| `library/.../MainAPI.kt` | `Sources/Core/MainAPI.swift` (`MainAPIProtocol`, `TvType`, `ExtractorLink`) |
| `app/.../ui/WatchType.kt` | `Sources/Core/WatchType.swift` (`WatchType` IDs `0..5` + SwiftData `LibraryEntry`) |
| `app/.../plugins/RepositoryManager.kt` | `Sources/Plugins/RepositoryManager.swift` (`CSRepositoryManifest`, `CSSitePlugin`) |
| `app/.../plugins/PluginManager.kt` | 3-Tier Runtime: Native Swift `MainAPI`, Declarative JSON (`JSONProviderAdapter.swift`), Sandboxed `JavaScriptCore` (`JSPluginRuntime.swift`) |
| `app/.../syncproviders/` | `Sources/Sync/SyncProviders.swift` (AniList, MyAnimeList, Simkl, Kitsu, LocalList + Keychain) |
| `app/.../subtitles/` | `Sources/Sync/SubtitleProviders.swift` (OpenSubtitles, Subdl, SubSource, Addic7ed) |
| `app/.../ui/player/CS3IPlayer.kt` | `Sources/Player/StreamPlayerView.swift` (`AVPlayer`, PiP, `ExtractorLink` switcher, subtitle offset) |
| `app/.../ui/download/` | `Sources/Player/OfflineDownloadManager.swift` (`AVAssetDownloadURLSession`) |

## Build an `.ipa` from Windows (No Mac Required)
1. Unzip this archive and push all files (including `.github/workflows/ios-build.yml`) to a GitHub repository.
2. Open **Actions → Build Unsigned iOS IPA** and click **Run workflow** (or push to `main`).
3. Download the `CloudStreamIOS-unsigned-ipa` artifact when the `macos-15` job completes.
4. Sideload `CloudStreamIOS-unsigned.ipa` onto your iPhone from Windows using **AltStore**, **SideStore**, or **Sideloadly**.
