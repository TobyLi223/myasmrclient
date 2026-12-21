# Favorites and Reviews Implementation Plan

> **For agentic workers:** This plan is executed natively in the current session; no subagents or commits are requested.

**Goal:** Make local folders, ASMR.ONE's official liked list, other-source sync, listening progress, and personal reviews usable from the app.

**Architecture:** Keep source favorites and account playlists as distinct targets. Favorite actions persist locally first; ASMR.ONE works also sync to the official liked system playlist, while Eara works sync to an owned `来自其他源` playlist when an ASMR.ONE RJ match is available. Persist personal review data beside saved state and expose it in a dedicated library view.

**Tech Stack:** Flutter, Dart, sqflite, existing ASMR.ONE repository and account controller.

**Spec:** User-approved behavior in the conversation on 2026-12-21, including the screenshot-inspired long-press collection selector.

## Global Constraints

- Preserve all unrelated dirty worktree changes.
- Do not treat the user-created `favourites` playlist as ASMR.ONE's official liked list.
- Eara cloud-sync failures must never undo the local favorite and must remain silent.
- New favorites start in the `想听` state.
- Keep review and progress separate from folder membership.

## Review Focus

- An RJ match is missing or the account is offline: local saving remains intact and Eara sync shows no error.
- An existing `来自其他源` playlist is reused rather than duplicated.
- ASMR.ONE system-liked synchronization fails after local saving: local favorite remains visible.
- Long titles, many folders, and signed-out state do not overflow or expose invalid cloud targets in the selector.
- Reviews with missing rating or text and progress-only records remain representable.

### Task 1: Persist personal reviews and progress

**Files:**
- Modify `lib/domain/work.dart`, `lib/domain/saved_work_options.dart`, `lib/data/local/app_database.dart`, `lib/data/local/work_repository.dart`
- Test `test/data/local/work_repository_test.dart`

- [ ] Add failing repository tests for saving/reading a rating and review, plus the `想听` default label.
- [ ] Run the focused test and confirm failure is due to the missing API/fields.
- [ ] Add a database migration and repository methods for personal review fields without changing favorite-folder membership.
- [ ] Run focused repository tests.

### Task 2: Implement source-specific cloud behavior

**Files:**
- Modify `lib/features/account/asmr_one_account_controller.dart`
- Test `test/features/asmr_one_account_test.dart`

- [ ] Add failing tests for reusing/creating `来自其他源`, preserving local Eara favorites when remote sync fails, and local-first ASMR.ONE favorite writes.
- [ ] Run the focused tests and confirm the expected failures.
- [ ] Implement automatic Eara sync for newly saved works and pending Eara favorites after login; keep failed Eara sync silent.
- [ ] Run focused account tests.

### Task 3: Add the long-press collection selector

**Files:**
- Create `lib/features/saved/saved_work_collections_dialog.dart`
- Modify `lib/features/work/work_detail_screen.dart`
- Test `test/features/work/work_detail_actions_test.dart`

- [ ] Add a widget test proving short press toggles the default favorite and long press opens a multi-select target list.
- [ ] Run the widget test and confirm the long-press interaction is missing.
- [ ] Build a compact, scrollable selector with local favorite, local folders, official ASMR.ONE liked, and editable cloud playlists; apply changes only on confirm.
- [ ] Run focused detail and collection tests.

### Task 4: Expose and edit review data

**Files:**
- Modify `lib/features/account/asmr_one_account_controller.dart`, `lib/features/library/library_controller.dart`, `lib/features/saved/saved_screen.dart`
- Test `test/features/saved_screen_global_filter_test.dart` or a focused saved-screen test

- [ ] Add failing tests for a dedicated review view and editing rating/text.
- [ ] Run the focused widget test and confirm the view/editor is missing.
- [ ] Load account reviews into local review fields, save edits locally and sync matched ASMR.ONE records, and add a concise review view while retaining existing progress controls.
- [ ] Run focused saved-screen and account tests.

### Task 5: Verify the integrated change

- [ ] Run `flutter test --no-pub`.
- [ ] Run `flutter analyze --no-pub` and confirm 0 errors and 0 warnings.
- [ ] Run `git diff --check`.
- [ ] Review the final diff to ensure unrelated dirty work remains untouched.
