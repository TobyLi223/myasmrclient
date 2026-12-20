# ASMR Client V1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the first Android app slice with an RLPlayer-inspired library/discover/saved shell, an RJ-keyed SQLite catalog, ASMR.ONE account/catalog sync, Eara search and track browsing, and audio/video/image playback with local resume state.

**Architecture:** Flutter UI talks to repositories; SQLite owns canonical RJ identity and local state; source adapters own source metadata and network behavior. ASMR.ONE uses the Kikoeru API behavior visible in CNL Kikoeru, Neiro, and RLPlayer. Eara uses application source key `eara` and its own configurable API base (`https://earaasmr.com` by default); the Eara API route family contains `/api/jp-asmr/...`. That route name does not identify the JapaneseASMR website as an app source.

**Tech Stack:** Flutter/Dart, Android SDK 36, SQLite via `sqflite`, HTTP via `http`, audio playback via `just_audio`, video playback via `video_player`, background audio controls via `just_audio_background`; `sqflite_common_ffi` for database tests.

**Spec:** `docs/superpowers/specs/2026-12-17-asmr-client-v1-design.md`

## Global Constraints

- `Work.rj` is the canonical primary key after trim + uppercase normalization.
- Source identifiers remain unique within their source; source-owned data is keyed by source plus source ID and references `works.rj`.
- Source sync only updates source-owned metadata; it does not overwrite playback position, favorite state, or local notes.
- A failed page never deletes local works or local listening state.
- ASMR.ONE and Eara remain separate sources with separate metadata and access behavior; JapaneseASMR is not the Eara source.
- Implement ASMR.ONE requests from the local APK code: keep its API base configurable, default to `https://api.asmr.one`, and use fake HTTP clients for tests.
- Keep network calls direct: no automatic mirror rotation, retry framework, or challenge automation in V1.
- Do not copy decompiled app source or assets.

## Review Focus

- RJ values with whitespace/lowercase, invalid values, and leading zeroes — Task 2 tests normalization, rejection, and preservation of digits.
- Re-importing a source work while playback/favorite state exists — Task 2 proves source upsert preserves local state.
- Eara responses with absent optional fields or unknown track node types — Task 3 proves tolerant parsing and retention of unknown nodes.
- Network failure during a page/import — Tasks 4 and 6 prove previously stored records remain available.
- Media URLs on unrelated hosts — Task 5 proves the JapaneseASMR Referer is sent only to the observed exact media hosts, independently of Eara's source key.

---

### Task 1: Flutter Android shell

**Files:**
- Create: Flutter project files in the repository root via `flutter create --platforms=android --project-name=asmr_client .`
- Create: `lib/main.dart`
- Create: `lib/app/asmr_app.dart`
- Create: `lib/app/main_shell.dart`
- Create: `lib/features/library/library_screen.dart`
- Create: `lib/features/discover/discover_screen.dart`
- Create: `lib/features/saved/saved_screen.dart`
- Create: `lib/features/player/mini_player.dart`
- Test: `test/app/main_shell_test.dart`

**Interfaces:**
- Consumes: Flutter SDK only.
- Produces: `AsmrApp` starts at `MainShell`; `MainShell` exposes Library, Discover, and Saved navigation and reserves a persistent mini-player slot.

- [ ] **Step 1: Create the Flutter Android project** with `flutter create --platforms=android --project-name=asmr_client .`.
- [ ] **Step 2: Write widget tests** for default Library selection, switching among all three areas, and mini-player slot visibility across navigation.
- [ ] **Step 3: Run `flutter test test/app/main_shell_test.dart`** and confirm the tests fail because the app shell does not exist.
- [ ] **Step 4: Implement the shell** with accessible labels and clear empty/offline states; use original widgets and styling.
- [ ] **Step 5: Run `flutter test test/app/main_shell_test.dart`** and confirm all shell tests pass.
- [ ] **Step 6: Run `flutter build apk --debug`** and confirm a debug APK is produced.
- [ ] **Step 7: Commit** as `feat: add Flutter app shell`.

### Task 2: RJ domain and SQLite repository

**Files:**
- Create: `lib/domain/work.dart`
- Create: `lib/domain/source_work.dart`
- Create: `lib/domain/track_node.dart`
- Create: `lib/domain/rj_number.dart`
- Create: `lib/data/local/app_database.dart`
- Create: `lib/data/local/work_repository.dart`
- Create: `test/domain/rj_number_test.dart`
- Create: `test/data/local/work_repository_test.dart`
- Modify: `pubspec.yaml` to add `sqflite` and test-only `sqflite_common_ffi`.

**Interfaces:**
- Consumes: Task 1 Flutter project.
- Produces: `String normalizeRj(String input)` trims and uppercases `RJ` followed by digits while preserving the digits; `SourceWork` carries `sourceKey`, `sourceId`, `rj`, `title`, and nullable `coverUrl`, `pageUrl`, and `metadataJson`; `TrackNode` carries stable `trackKey`, nullable `parentKey`, `title`, `type`, optional duration/stream/download URLs, `sortOrder`, and `extraJson`; `PlaybackState` carries RJ/source/track identity, position, and update time. `WorkRepository` exposes `upsertSourceWork(SourceWork)`, `replaceSourceTracks(sourceKey, sourceId, tracks)`, `listLibrary()`, `listSaved()`, `getWork(rj)`, `setFavorite(rj, isFavorite)`, `savePlaybackState(PlaybackState)`, and `getPlaybackState(rj)`.

- [ ] **Step 1: Add the SQLite test dependencies** and run `flutter pub get`.
- [ ] **Step 2: Write tests** for case/whitespace normalization, invalid identifiers, preservation of leading zeroes, two source IDs merging under one RJ, and source re-import preserving favorite/playback state.
- [ ] **Step 3: Run the focused tests** and confirm they fail before implementation.
- [ ] **Step 4: Implement the schema and repository** with `works`, `source_works`, `tracks`, `playback_state`, `saved_state`, and `sync_runs`; use transactions for source upserts and never delete on missing/failed pages.
- [ ] **Step 5: Run `flutter test test/domain/rj_number_test.dart test/data/local/work_repository_test.dart`** and confirm all tests pass against an in-memory SQLite database.
- [ ] **Step 6: Commit** as `feat: add RJ-keyed local catalog`.

### Task 3: Eara source adapter

**Files:**
- Create: `lib/data/remote/eara_repository.dart`
- Create: `lib/data/remote/eara_parser.dart`
- Create: `test/data/remote/eara_repository_test.dart`
- Create: `test/fixtures/japanese_asmr_search.json`
- Create: `test/fixtures/japanese_asmr_tracks.json`
- Modify: `pubspec.yaml` to add `http`.

**Interfaces:**
- Consumes: Task 2 `SourceWork` and `TrackNode` models.
- Produces: `EaraRepository.search(String query, {int limit = 20, int offset = 0})` and `getTracks(String rj)`; constructor receives the Eara API base URI and injected HTTP client. `SearchPage` carries `items`, `limit`, `offset`, and optional total. Search uses `https://earaasmr.com/api/jp-asmr/search` with `q`, `limit`, `offset`, and `sort=release`; track lookup uses `/api/jp-asmr/tracks?rj=<RJ>`. The app source key is `eara`; `jp-asmr` is only part of the API route. No account or password flow is added.

- [x] **Step 1: Add the `http` dependency** and run `flutter pub get`.
- [x] **Step 2: Write fake-HTTP tests** for exact route/query construction, parsing of `items` with RJ/source ID/title/page URL/cover, track nodes with nested `children`, and absent/unknown optional fields.
- [x] **Step 3: Run the focused tests** and confirm they fail before implementation.
- [x] **Step 4: Implement the adapter and tolerant JSON parser**; preserve unknown node types as data rather than dropping the branch, and return clear errors for non-success HTTP responses or invalid JSON.
- [x] **Step 5: Run `flutter test test/data/remote/eara_repository_test.dart`** and confirm all tests pass.
- [x] **Step 6: Commit** as `feat: add Eara discovery adapter`.

### Task 4: Library, discovery, and saved-state integration

**Files:**
- Create: `lib/features/discover/discover_controller.dart`
- Create: `lib/features/library/library_controller.dart`
- Modify: `lib/features/discover/discover_screen.dart`
- Modify: `lib/features/library/library_screen.dart`
- Modify: `lib/features/saved/saved_screen.dart`
- Create: `lib/features/work/work_detail_screen.dart`
- Test: `test/features/catalog_flow_test.dart`

**Interfaces:**
- Consumes: Task 2 `WorkRepository` and Task 3 `EaraRepository`.
- Produces: `DiscoverController.search(query)` calls the selected source repository; `importWork(SourceWork)` upserts its source record and track tree through `WorkRepository`; `LibraryController.load()` reads `listLibrary()` and `listSaved()`. A user can search Eara, import a result by RJ, open a work detail showing source labels and track tree, favorite it, and find it offline in Library/Saved.

- [x] **Step 1: Write widget/controller tests** for successful search/import, merged source labels for one RJ, favorite visibility, and an HTTP failure that leaves prior local records intact.
- [x] **Step 2: Run the focused tests** and confirm they fail before implementation.
- [x] **Step 3: Wire the screens to injected repositories** with loading, empty, error, retry, and offline-library states.
- [x] **Step 4: Run `flutter test test/features/catalog_flow_test.dart`** and confirm all tests pass.
- [x] **Step 5: Commit** as `feat: connect catalog screens to repositories`.

### Task 5: Streaming player and resume state

**Files:**
- Create: `lib/features/player/playback_controller.dart`
- Create: `lib/features/player/audio_playback_service.dart`
- Modify: `lib/features/player/mini_player.dart`
- Create: `lib/features/player/full_player_screen.dart`
- Test: `test/features/player/playback_controller_test.dart`
- Modify: `pubspec.yaml` to add `just_audio`.

**Interfaces:**
- Consumes: Task 2 playback-state repository and source track media URLs.
- Produces: `AudioTrack` carries RJ/source/track identity, title, and media URI; `PlaybackController.loadQueue(List<AudioTrack>, {int initialIndex = 0})` drives an injected `AudioPlaybackService`. The player supports play/pause, seek, next-track queue movement, persisted position, and resume on process restart. V1 streams available source URLs; bulk audio download is outside this plan.

- [ ] **Step 1: Add the `just_audio` dependency** and run `flutter pub get`.
- [ ] **Step 2: Write tests** for restoring a saved position, persisting position updates, and advancing the queue after track completion using a fake audio service.
- [ ] **Step 3: Run the focused tests** and confirm they fail before implementation.
- [ ] **Step 4: Implement the player service/controller** and apply `Referer: https://japaneseasmr.com/` only when the request host is exactly `japaneseasmr.com` or `pic.weeabo0.xyz`.
- [ ] **Step 5: Run `flutter test test/features/player/playback_controller_test.dart`** and confirm all tests pass.
- [ ] **Step 6: Run `flutter build apk --debug`** and confirm the Android APK builds.
- [ ] **Step 7: Commit** as `feat: add streaming playback and resume`.

### Task 6: ASMR.ONE account, catalog, and sync

**Files:**
- Create: `lib/data/remote/asmr_one_repository.dart`
- Create: `lib/data/local/account_session_store.dart`
- Create: `lib/features/account/asmr_one_account_screen.dart`
- Create: `lib/features/account/asmr_one_account_controller.dart`
- Test: `test/data/remote/asmr_one_repository_test.dart`
- Test: `test/features/asmr_one_account_test.dart`
- Modify: `pubspec.yaml` to add `flutter_secure_storage`.
- Modify: `lib/features/discover/discover_screen.dart` to expose ASMR.ONE search/import alongside Eara.

**Interfaces:**
- Consumes: Task 2 `SourceWork`, `TrackNode`, and `WorkRepository`; Task 4 screens; Task 5 playback.
- Produces: an injected `AsmrOneRepository` with `login(name, password)`, paginated `listWorks`, `search`, `getWork`, and `getTracks`; an account screen that stores the returned token securely and starts a local catalog sync. Source key is `asmr-one`. The API base URI is configurable and defaults to `https://api.asmr.one`.

- [ ] **Step 1: Write fake-HTTP and account-screen tests** for `/api/auth/me`, works pagination, search, work/tracks parsing, secure token storage, and sync importing by RJ.
- [ ] **Step 2: Run the focused tests** and confirm they fail before implementation.
- [ ] **Step 3: Implement the adapter using the request and DTO behavior visible in the local Kikoeru/Neiro code**; keep account and source metadata separate from Eara.
- [ ] **Step 4: Wire source selection, login state, catalog sync, and playback from ASMR.ONE tracks.**
- [ ] **Step 5: Run the focused tests and `flutter build apk --debug`**; confirm an outage or failed page leaves the local catalog intact.
- [ ] **Step 6: Commit** as `feat: add ASMR.ONE account and catalog sync`.

### Task 7: Media classification, video/image viewing, and background audio

**Files:**
- Create: `lib/domain/media_kind.dart`
- Create: `lib/features/media/video_player_screen.dart`
- Create: `lib/features/media/image_viewer_screen.dart`
- Modify: `lib/data/remote/eara_parser.dart` and the ASMR.ONE parser from Task 6 to preserve MIME/type and media URL aliases in track metadata.
- Modify: `lib/features/work/work_detail_screen.dart` to dispatch folders, audio, video, images, and unknown nodes to the correct action.
- Modify: `lib/features/player/audio_playback_service.dart`, `lib/features/player/playback_controller.dart`, `lib/main.dart`, and Android manifest/activity configuration for background playback metadata, lock-screen controls, and foreground media service.
- Test: media classification, work-detail action dispatch, player metadata, and media viewer states.
- Modify: `pubspec.yaml` to add `video_player` and `just_audio_background`.

**Interfaces:**
- Consumes: Task 5 audio queue/controller and Task 6 production startup and ASMR.ONE track parser.
- Produces: audio nodes use the existing audio queue; video nodes open an inline/full-screen video player with play/pause/seek; image nodes open a zoomable viewer; folder nodes remain navigation/grouping nodes; unknown nodes remain visible but are not launched as audio.
- Background audio continues when the app is backgrounded or the screen is locked, with media notification/lock-screen controls and track metadata.

- [ ] **Step 1: Add parser/classifier and widget tests** for `audio`, `video`, `image`, `folder`, unknown types, MIME aliases, and common URL extensions; verify only audio nodes enter the audio queue.
- [ ] **Step 2: Implement separate video and zoomable image viewers** using network URLs and the JapaneseASMR Referer only for the existing exact host allowlist.
- [ ] **Step 3: Add background audio integration** for the existing single player, track notification metadata, lock-screen controls, and Android `mediaPlayback` service configuration.
- [ ] **Step 4: Declare only the media-service permissions required by the integration (`WAKE_LOCK`, `FOREGROUND_SERVICE`, and `FOREGROUND_SERVICE_MEDIA_PLAYBACK`); keep remote media and SQLite free of broad storage permissions.**
- [ ] **Step 5: Run focused tests, full `flutter test`, analyzer, `git diff --check`, and an ARM64-only build. Install on one connected Android 12 device and smoke-test audio, background controls, video, and image viewing.**
- [ ] **Step 6: Commit** as `feat: support video, images, and background audio`.

### Task 8: Public discovery, openable results, and working settings

**Files:**
- Modify: `lib/data/remote/eara_parser.dart` and its tests to parse the live `earaasmr.com/api/jp-asmr/tracks` response envelope, including `trackTree`.
- Modify: `lib/data/remote/asmr_one_repository.dart` and its tests so search, work detail, and tracks can be requested without a token; account catalog listing and sync remain authenticated.
- Modify: `lib/features/discover/discover_controller.dart` and `lib/features/discover/discover_screen.dart` so ASMR.ONE search works signed out, result rows open their detail directly, and the Eara feed can be refreshed.
- Modify: `lib/data/local/app_database.dart`; create `lib/data/local/app_settings_repository.dart` and `lib/features/settings/app_settings_controller.dart`; connect settings through `lib/app/main_shell.dart`, `lib/app/asmr_app.dart`, and `lib/features/player/playback_controller.dart`.
- Test: the live-shaped track envelope, unauthenticated ASMR.ONE search/detail/track requests, open-from-search flow, settings persistence/migration, source selection, theme, and automatic next-track preference.

**Interfaces:**
- ASMR.ONE `search`, `getWork`, and `getTracks` accept an optional token and omit the Authorization header when signed out. `listWorks` and account sync still require a token.
- Opening a search result fetches that source's detail and tracks, stores the source record under its normalized RJ in SQLite, then opens the existing work-detail screen. The explicit import action remains available.
- Persist the default source, theme mode (`system`, `light`, or `dark`), and automatic next-track behavior in SQLite. The selected default source applies immediately and on the next launch; theme applies to `MaterialApp`; the playback preference controls completion behavior.
- Do not add account requirements to public search or copy decompiled code/assets. Keep all build, test, and temporary outputs on D:. Validate only on the connected physical phone `1a2c2aaf`; never use an emulator.

- [ ] **Step 1: Add failing regression tests** using the observed live response shapes and signed-out request behavior.
- [ ] **Step 2: Implement the parser, repository, Discover open/refresh flow, and persistent settings with the smallest compatible changes.**
- [ ] **Step 3: Run focused tests, full `flutter test`, `flutter analyze`, and `git diff --check`.**
- [ ] **Step 4: Build an ARM64-only debug APK on D:, install it on physical device `1a2c2aaf`, and verify feed load/refresh, signed-out RJ search, opening a work and its track tree, and settings persistence after relaunch.**
- [ ] **Step 5: Review the diff and record the implementation and verification results.**
