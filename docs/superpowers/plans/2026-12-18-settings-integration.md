# Settings Integration Plan

## Context

The current Settings screen contains a static “网页端未接入的功能” notice. The user asked to implement those settings as real app behavior, inspect the result, and package an Android APK. The current worktree is already dirty from authorized app development; preserve all existing edits and do not reset, clean, or replace unrelated files.

The reference is `D:\asmrk\asmr.one网页设置\Settings - ASMR Online.html`. The app targets Android and must be packaged for `arm64-v8a` only. Do not install or test on a phone or emulator. Keep build and package caches on D:.

## Global Constraints

- Keep existing source identities (`eara`, `asmr-one`) and existing ASMR.ONE account/playlist semantics.
- Every setting presented as available must persist and have a real consumer; remove the static “not connected” notice.
- Keep the UI Chinese and Material 3. Do not add empty or inert controls.
- Preserve the user's existing uncommitted edits.
- Do not use the user's emulator or phone.
- Build only the Android `arm64-v8a` APK, with Gradle and Pub caches on D:.

## Tasks

### Task 1 — Global keyword filter engine

Add a tested, isolated parser/matcher for global block/filter keywords. Match the ASMR.ONE search keyword semantics found in the supplied settings reference or the local Kikoeru implementation. Keep this task to new domain files and tests; do not edit shared settings or discovery files.

### Task 2 — Local subtitle ZIP library

Add a tested local subtitle archive index that imports ZIP subtitle files, maps content to RJ works, and supports body search and lookup for playback. Keep this task to subtitle-specific files and tests; report any dependency requirement without editing shared settings files.

### Task 3 — ASMR.ONE recommendation data access

Inspect the local Kikoeru decompilation and existing repository behavior. Add tested repository access for the weekly popular, personalized recommendation, and similar-work data required by settings. Keep changes to the ASMR.ONE repository and its tests only; do not edit shared settings, discovery, or work-detail UI.

### Task 4 — Track folder preference resolver

Add a tested resolver for the preferred effect-sound folder and preferred audio type, using the existing track tree and metadata. Keep changes to new player/domain helper files and their tests; do not edit shared settings, work detail, or player screens.

### Task 5 — Persist all applicable setting values

Add persistence fields, defaults, parsers, and controller setters for applicable ASMR.ONE settings. This task owns only `app_settings_repository.dart`, `app_settings_controller.dart`, and their tests. Cover content language, harmonized tags, playlist default, recommendation flags, player quality/style, global filters, subtitle import/search state, source server selection, and smart-path preferences. Keep Android-only behavior compatible; do not add an app-language switch because the app's established requirement is Chinese UI.

### Task 6 — Connect settings UI and consumers

Wire persisted settings into the settings screen and the actual discovery/work detail/saved/playback consumers, using Tasks 1–4 interfaces. Include weekly popular/recommendation/similar toggles, account playlist default, audio quality/style, global filtering, subtitle ZIP import and body search/playback lookup, server selection where supported by existing source contracts, language filtering, harmony-tag display, and smart path/audio preference. Keep screen-awake behavior working. Remove the static not-connected notice and make every visible control functional. Do not add desktop sidebar mode because this product target is Android only.

#### Task 6b — Player style consumer

Connect the persisted `playerStyle` setting to the compact player bar and full player screen. Preserve the existing layout as `new`; make `compact` a visibly denser layout while keeping playback, seeking, subtitles, favorites, sleep timer, and queue controls available. Read the setting through the existing settings scope so a change takes effect without restarting playback. Add focused widget coverage that verifies both modes differ and remain usable. Do not edit settings persistence or unrelated player behavior.

#### Task 6c — Content language filter

Make the existing content-language setting filter every visible work shelf and search result on the home page. Use the language editions already represented in work metadata. `all` shows every work; when metadata has no recognized language, keep the work visible. Do not change the app's Chinese interface or filtering for saved collections. Add focused tests for language aliases and unknown metadata.

#### Task 6d — Playback quality consumer

Connect the persisted playback-quality preference to audio track selection. Use the optional low-quality stream URL supplied by ASMR.ONE when the user chooses flow-saving playback; use the existing stream URL when quality is prioritized or the low-quality URL is absent. Other sources without a low-quality variant continue using their existing stream. Add focused tests for both choices and fallback behavior.

#### Task 6e — Track path preference consumer

Connect the existing track-folder preference resolver to the work detail folder tree. On open, expand the nested folder path that best matches the selected audio type; when effect-folder preference is enabled, prioritize a matching effects folder. Keep the setting label and description accurate, leave folders collapsed when no preferences apply, and add focused coverage for selection and expansion.

#### Task 6f — Default cloud playlist quick-add

Make the saved default ASMR.ONE cloud playlist setting actionable from work-card menus. When logged in and a default playlist is selected, offer one-tap add/remove by RJ using the existing account-controller membership methods and refresh the visible membership state. Handle unavailable or non-manageable playlists with a clear user message. Keep source matching based on RJ and do not mutate local favorites for non-liked playlists.

#### Task 6g — Unsupported harmonized-tag setting

Inspect the local app/source models and Kikoeru decompilation for an actual alternate or harmonized tag mapping. If no mapping source exists, remove the inert toggle and its unused persistence/controller state rather than implying that it changes labels. Keep unrelated settings persistence and UI unchanged.

#### Task 6h — Apply the global keyword filter to saved works

Apply the existing persisted `globalFilterText` to both local favorites and ASMR.ONE cloud-playlist works shown by the saved screen. Reuse `GlobalKeywordFilter` and the same work fields and metadata mapping already used by discovery: title, RJ number, tags, voice actors, and circle. Compute the saved screen's visible works once per build; use that filtered collection for the header count, cards, card actions, and the empty state so a hidden work cannot remain visible through the rendered list. Preserve source selection, playlist membership, favorite state, and all existing saved-screen interactions. Add focused widget coverage for matching and hidden local favorites and cloud-playlist works, including the filtered empty state. Do not change persisted settings, discovery behavior, or detail-screen filtering in this task.

### Task 7 — Verification and arm64 package

Run focused tests, `flutter analyze`, the complete `flutter test` suite, and `git diff --check`. Resolve failures caused by this change without removing unrelated work. Build a release APK with `--target-platform android-arm64`; verify its path, nonzero size, and arm64-only output.

## Pre-flight Scan and Rulings

| Tasks | Shared files/interfaces | Finding |
|---|---|---|
| 1 vs 6 | Filter engine is consumed by settings/discovery | No file overlap; Task 6 owns integration. |
| 2 vs 6 | Subtitle library is consumed by settings/playback | No file overlap; Task 6 owns integration and dependency wiring. |
| 3 vs 6 | Repository methods are consumed by home/detail UI | Task 3 owns repository files; Task 6 owns consumers. |
| 4 vs 6 | Resolver is consumed by settings/track selection | No file overlap; Task 6 owns integration. |
| 5 vs 6 | Setting values are consumed by UI and feature adapters | Task 5 owns persisted schema; Task 6 owns consumers. |

Ruling: run independent feature agents concurrently when their file ownership is disjoint — the user explicitly requested one subagent per small function to speed implementation; the cost if the ownership boundary is wrong is integration rework, contained by reserving persisted-state files for Task 5 and consumer wiring for Task 6.
