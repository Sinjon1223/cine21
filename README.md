# CloudStream iOS (Native Swift 6 / SwiftUI)

A native iOS 17+ / iPadOS 17+ media center modelled on [`recloudstream/cloudstream`](https://github.com/recloudstream/cloudstream) (GPL-3.0).

## Features
- **Providers & repositories**: add CloudStream-style repositories (`repo.json` / `plugins.json` links, `cloudstreamrepo://` links, GitHub file links or shortcodes), browse their plugins, and install, update or remove them.
- **Built-in providers**: *Open Movies* (Blender open movies and Apple HLS reference streams) and *Internet Archive* (public-domain films).
- **Player**: custom full-screen player with audio-track and subtitle menus, external SRT/WebVTT subtitles (from the provider or the Files app) with timing and size controls, speed control, source switching with automatic fallback, double-tap seek, Picture in Picture, fill/fit, lock-screen controls and resume from where you stopped.
- **Library**: Watching / Completed / On Hold / Dropped / Plan to Watch, plus per-episode watch progress.

## Why Android `.cs3` plugins don't work
Plugins from Android CloudStream repositories are `.cs3` files: compiled Android (DEX/Kotlin) code. iOS cannot load or run Android code, and Apple doesn't allow apps to download and run native code. No iOS app can run them. The app still reads those repositories and lists their plugins, marked **Android only**.

iOS plugins are written in **JavaScript** (run in a sandboxed JavaScriptCore context) or **JSON** (endpoint templates). Each provider you want has to be written, or ported, in one of those formats.

## Writing a JavaScript plugin
See [`Examples/repo/archive-classics.js`](Examples/repo/archive-classics.js) for a complete, working example.

```js
var manifest = {
  internalName: "MySite", displayName: "My Site", mainUrl: "https://mysite.example",
  language: "en", types: ["Movie", "TvSeries"],
  allowedDomains: ["mysite.example", "cdn.mysite.example"],   // the only hosts http may reach
  version: 1
};

function getMainPage() { return [{ name: "Popular", items: [/* Item */] }]; }   // optional
function search(query) { return [{ name, url, type: "Movie", poster, year }]; }
function load(url) {
  return { name, url, type, poster, background, year, plot, tags,
           episodes: [{ name, season, episode, data }],   // series
           data };                                        // movie (no episodes)
}
function loadLinks(data) {
  return { links: [{ url, name, quality: "1080p", isM3u8: true, referer, headers }],
           subtitles: [{ url, lang: "English" }] };
}
```

Helpers available inside plugins: `http.get(url, headers)`, `http.post(url, body, headers)` (synchronous, returns `{ status, ok, text, url, headers, json() }`), `console.log`, `atob`, `btoa`. Functions may also be `async`. Relative URLs are resolved against `mainUrl`.

## JSON plugins
```json
{
  "internalName": "MyApi", "displayName": "My API", "baseUrl": "https://api.example.com",
  "supportedTypes": ["Movie"], "allowedDomains": ["api.example.com"],
  "homeEndpoint": "/home", "searchEndpoint": "/search?q={query}",
  "loadEndpoint": "/load?url={url}", "linksEndpoint": "/links?data={data}"
}
```
Each endpoint must return the same JSON shapes the JavaScript functions return.

## Hosting a repository
A repository is just static files. [`Examples/repo`](Examples/repo) holds a complete one (`repo.json` → `plugins.json` → `archive-classics.js`). Its links are relative, so it works wherever you host it. The host must be publicly reachable over HTTPS: a public GitHub repo, GitHub Pages or a public gist.

With a **public** GitHub repo, add this in **Extensions → Add Repository**:
```
https://raw.githubusercontent.com/<user>/<repo>/main/Examples/repo/repo.json
```
Raw links to a **private** repository return 404 on the phone.

## Build an `.ipa` from Windows (No Mac Required)
1. Push this folder (including `.github/workflows/ios-build.yml`) to a GitHub repository.
2. Open **Actions → Build Unsigned iOS IPA** and click **Run workflow** (or push to `main`).
3. Download the `CloudStreamIOS-unsigned-ipa` artifact when the `macos-15` job completes.
4. Sideload `CloudStreamIOS-unsigned.ipa` onto your iPhone from Windows using **AltStore**, **SideStore**, or **Sideloadly**.

## Architecture
| Android (`recloudstream/cloudstream`) | iOS (`CloudStreamIOS`) |
| --- | --- |
| `library/.../MainAPI.kt` | `Sources/Core/MainAPI.swift` (`MainAPIProtocol`, `TvType`, `ExtractorLink`, `SubtitleFile`) |
| `app/.../ui/WatchType.kt` | `Sources/Core/WatchType.swift` (`WatchType`, SwiftData `LibraryEntry`, `WatchProgress`) |
| `app/.../plugins/RepositoryManager.kt` | `Sources/Plugins/RepositoryManager.swift`, `PluginModels.swift` |
| `app/.../plugins/PluginManager.kt` | Native Swift providers, JSON (`JSONProviderAdapter.swift`), JavaScriptCore (`JSPluginRuntime.swift`) |
| `app/.../ui/player/CS3IPlayer.kt` | `Sources/Player/PlayerEngine.swift`, `StreamPlayerView.swift` |
| `app/.../subtitles/` | `Sources/Sync/SubtitleProviders.swift` (SRT/WebVTT parser) |
| `app/.../syncproviders/` | `Sources/Sync/SyncProviders.swift` (Keychain token storage) |
