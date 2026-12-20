# ASMR Android Client V1 Design

Date: 2026-12-17

## Intent

Build an Android-first ASMR listening app that uses RLPlayer as a navigation and basic-library reference, while integrating Eara source behavior verified against the Eara reference app. The app is for one listener who needs a durable local library and RJ-based merging across sources. Eara and ASMR.ONE are the app's independent sources; the JapaneseASMR website is a separate site and is not identified by Eara's `jp-asmr` API route.

## Goals

- Give the app a clear RLPlayer-inspired flow: Library, Discover, and Saved, with a persistent mini-player when audio is active. APK analysis confirms local/online/personal areas, work details, file trees, and player surfaces, but not exact visual styling or navigation order; the app will use its own polished UI rather than claim pixel parity.
- Store works in SQLite with a normalized RJ number as the canonical primary key. Keep source-specific identifiers, metadata, and track trees separate so one work from two sources merges without overwriting local playback or saved state.
- Add Eara as an account-free source with application source key `eara`. Its configurable API base defaults to `https://earaasmr.com`; its API route family contains `/api/jp-asmr/`. That route spelling does not make Eara a JapaneseASMR website adapter.
- Provide an ASMR.ONE account/catalog adapter and resumable metadata synchronization using the Kikoeru request and DTO behavior visible in the local APKs. Keep it separate from Eara.
- Preserve local records on network failures or partial sync. Repeated source imports must be idempotent by normalized RJ.
- Implement a basic listening path and playback history after the local data and source contracts are established.

## Non-goals for V1

- No JapaneseASMR website source integration, login, registration, or password storage.
- ASMR.ONE and Eara are independent sources with separate metadata and access behavior. The user clarified that “asmr.moe” was a mistaken name; no asmr.moe integration is planned.
- No Cloudflare challenge automation. If a normal request receives an interactive challenge, expose a user-visible browser/WebView session only if the target's documented access flow requires it.
- No bulk audio downloading, subtitle translation, lyric overlay, recommendation engine, multi-mirror benchmarking, or server-side playlist synchronization in the first milestone.
- No copying of decompiled app source or assets. RLPlayer and Eara are behavior references; all app code and visual assets are independent.
- No GitHub publication or remote push during local implementation.

## Approaches considered

1. **Native Kotlin/Compose.** This matches Eara and is a strong Android choice, but it gives up the direct Flutter workflow and UI reference represented by RLPlayer. It would also require a second set of navigation and player decisions.
2. **Flutter clean-room app (chosen).** Reuse the platform and broad navigation model that RLPlayer demonstrates, while implementing our own widgets, local data model, and source adapters. It supports the target Android app and gives a direct path to compare interactions against RLPlayer. SQLite remains behind a repository boundary.
3. **WebView wrapper.** Fast for a site shell, but it cannot provide the local-first, RJ-merged catalog and reliable background audio experience requested for the app.

## Product behavior

The Library shows local works first and keeps cached metadata available offline. Discover searches a selected source and offers import/open actions. Saved contains favorites and recently played works. A work detail shows merged source labels and the chosen source's track tree. Playback exposes play/pause, seek, queue, and resume position; the mini-player remains available across the main tabs.

A work without a reliable RJ identifier is not silently merged with another record. Source identifiers remain unique within their source. Source sync only updates source-owned metadata; it does not overwrite playback position, favorite state, or local notes. Missing records during an incomplete scan are retained.

## Architecture and data boundaries

- Flutter UI and navigation depend on domain repositories, not on a specific network host or SQLite plugin.
- `Work.rj` is the canonical primary key after trim + uppercase normalization. The first schema owns `works`, `source_works`, `tracks`, `playback_state`, `saved_state`, and `sync_runs`; source-owned data is keyed by source plus source ID and references `works.rj`.
- `EaraRepository` owns Eara discovery and track-tree requests. Its application source key is `eara`; its API base defaults to `https://earaasmr.com`, and its verified routes are `/api/jp-asmr/search` and `/api/jp-asmr/tracks`. Only `EARA_API_BASE_URL` may override the base, JapaneseASMR hosts are rejected, and API redirects are not followed. The `jp-asmr` route fragment does not define Eara's source identity. Track URLs returned by the API remain media targets; HLS `eara-chapter` ranges are applied as player clipping rather than sent as part of the HTTP URL.
- `AsmrOneRepository` owns ASMR.ONE login, catalog, and sync. Keep login/session material in platform secure storage; its request and DTO behavior comes from the local Kikoeru/Neiro implementation.
- `PlaybackRepository` owns queue and resume state. Media playback implementation is behind a service so source URL headers can be applied without leaking source rules into widgets.
- Network sync is paginated, resumable, and idempotent. A failed page never deletes local works or local listening state.

## Constraints and open evidence

- The available RLPlayer evidence is static Flutter AOT strings/symbols; exact visual hierarchy and interaction states still need runtime comparison if an APK becomes available.
- Eara's decompiled output was incomplete. Its endpoint and DTO evidence is useful but each inferred field remains tolerant of missing values and unknown node types. Keep the app-facing name `Eara`; do not append `ASMR`.
- Local CNL Kikoeru and Neiro code identify ASMR.ONE hosts and expose its account/catalog API behavior. The previous “asmr.moe” reference was a user typo and is out of scope.
- Flutter 3.50.3, Android SDK 36, and the Android toolchain are installed under `D:\DevTools`.

## V1 acceptance

- App starts to the RLPlayer-inspired three-area shell, with a responsive mini-player slot and useful empty/offline states.
- SQLite enforces one canonical work per normalized RJ; source records can merge onto it without replacing local state.
- Eara search and track-tree parsing are independently testable and tolerate optional fields and unknown tree node types.
- Playback resumes from locally persisted position and source-specific request headers are applied only to matching hosts.
- ASMR.ONE catalog/account sync runs through its own adapter, can resume after interruption, and never treats a failed/partial scan as deletion.
- Debug APK builds and installs on an Android device/emulator; the final smoke test exercises offline library, search/import, merged RJ, and playback behavior.
