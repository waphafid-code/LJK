# Accuracy, Anti-Swap Tipe A/B, & Zero-Decorative-Features Hardening Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Guarantee that every answer key entered by the teacher (all 4 question types across Paket Tipe A and Tipe B) grades accurately without Tipe A/B mix-ups, align OMR bubble grid coordinates consistently across templates, and eliminate every decorative, stale, or partially wired UI control across the app.

**Architecture:** Harden the existing Model -> Service -> Provider -> Screen architecture by unifying LJK template column counts (`menjodohkanColumnCount`) in `LayoutConfig`, adding explicit package detection (`packageBoxRect` / `identityPackageGridRect`) and package-conflict detection in `OcrMatcherService` + `AppStateProvider`, making `SettingsScreen` reactive to `AppStateProvider` updates and unsaved-change state, replacing decorative camera taps with real tap-to-focus (`setFocusPoint`) + active-key peek, and making `RecapScreen` student rows inspectable/editable.

**Tech Stack:** Flutter 3.47 (Dart 3.13), `camera`, `opencv_dart`, `image`, `google_mlkit_text_recognition`, `path_provider`, `share_plus`, `csv`, `excel`, `permission_handler`, `google_fonts`, `flutter_test`.

**Spec:** User requirements across the `ljk_scanner_uas` specification (SMAN 4 Padang 216 students `X E.1`–`X E.6`, offline JSON/CSV/XLSX via `path_provider` without database, 4 question types for Tipe A & Tipe B, 2B pencil preprocessing, and zero decorative features).

## Global Constraints

- **Offline & Zero Database:** Never introduce SQLite, Hive, Isar, or Firebase; persist all configuration and scan records atomically (`*.tmp` then `rename()`) to local JSON, CSV, and `.xlsx` files via `path_provider`.
- **216 Students Source of Truth:** All student IDs (`XE1_01`..`XE6_36`), classes (`X E.1`..`X E.6`), absen numbers (`1`..`36`), and official names come exclusively from `assets/daftar_siswa.json`.
- **4 Question Types Without Weighted Final Score:** Grade and display raw `Benar` and `Salah` counts per type (`Pilihan Ganda Biasa`, `Pilihan Ganda Kompleks`, `Benar / Salah`, `Menjodohkan`) and total `Benar` / `Salah`.
- **Tipe A & Tipe B Strict Separation:** Never silently overwrite a teacher's package selection without surfacing a visible conflict banner when paper OCR/OMR disagrees with the active toggle; never let `menjodohkan` column geometry diverge between Tipe A and Tipe B on the same LJK template.
- **Zero Decorative Controls:** Every visible button, gesture, slider, badge, and list tile must perform a real, verified state change or navigation action.

## Review Focus

1. **Tipe A vs Tipe B Silent Swap on Conflict:** Teacher sets toggle to `TIPE B` for a stack, but OCR/OMR reads `TIPE A` (or vice versa) — the app must NOT silently overwrite without warning; `ScanResultScreen` must display an explicit high-contrast `Konflik Paket Soal` banner showing both selected toggle and detected sheet label.
2. **Menjodohkan 5-vs-6 Column Geometry Mismatch:** Tipe A has keys `A..E` while Tipe B has `D, F, A, E, B` (includes `F`) — if `LjkGridLayout` shifts from 5 columns to 6 columns per package instead of using one template column count (`LayoutConfig.menjodohkanColumnCount`), one package reads misaligned bubble X-coordinates.
3. **Stale Settings Controllers After Restore/Reset:** `MainNavigation` uses `IndexedStack`, keeping `SettingsScreen` mounted — restoring a JSON backup in `RecapScreen` must immediately sync `SettingsScreen` text controllers and clear unsaved banners instead of letting stale controllers overwrite restored keys.
4. **Compact / Trailing-Comma / Unnumbered Key Pasting:** Teachers pasting keys from Word/PDF tables (e.g., `16. A, C, D`, `20. A, B, C,`, or `ACD` without commas for PG Kompleks) must parse cleanly without false validation errors.
5. **Identical Tipe A & Tipe B Keys Warning:** If a teacher accidentally pastes the same keys into both Tipe A and Tipe B, `SettingsScreen` must display a non-blocking warning so both packages are not graded identically by mistake.

---

### Task 1: Unify Template Geometry (`menjodohkanColumnCount` & Package Zone) in `LayoutConfig` and Harden Key Parsing

**Files:**
- Modify: `lib/models/layout_config_model.dart`
- Modify: `lib/models/answer_key_model.dart`
- Test: `test/models_test.dart`

**Interfaces:**
- Consumes: `ExamPackage`, `PackageAnswerKey`, `NormalizedRect`
- Produces:
  - `LayoutConfig.menjodohkanColumnCount` (`int`, default `6`, clamped `5..6`)
  - `LayoutConfig.packageBoxRect` (`NormalizedRect` for Mode A `TIPE A / TIPE B` area)
  - `LayoutConfig.identityPackageGridRect` (`NormalizedRect` for Mode B `A / B` 2-bubble area)
  - `PackageAnswerKey.parseComplexChoiceList` supporting compact tokens (`ACD` -> `{'A','C','D'}`), trailing commas, and numbered lines
  - `AnswerKeyConfig.hasIdenticalPackages` (`bool`)

- [ ] **Step 1: Write failing tests in `test/models_test.dart`**

Add tests verifying:
1. `PackageAnswerKey.parseComplexChoiceList('16. A, B, C,\n17. ACD\n18: B, E', allowed: PackageAnswerKey.allowedPgOptions)` returns `[{'A','B','C'}, {'A','C','D'}, {'B','E'}]`.
2. `AnswerKeyConfig.defaults().hasIdenticalPackages` is `false`, and returns `true` when `tipeA` and `tipeB` have identical answers.
3. `LayoutConfig.defaults()` includes `menjodohkanColumnCount` (`6` by default, clamped `5..6`), `packageBoxRect`, and `identityPackageGridRect`, and survives JSON round-trip.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test --no-pub test/models_test.dart`
Expected: FAIL with missing getters `hasIdenticalPackages`, `menjodohkanColumnCount`, `packageBoxRect`, `identityPackageGridRect`, and `ACD` not split into `{'A','C','D'}`.

- [ ] **Step 3: Implement model updates in `lib/models/layout_config_model.dart` and `lib/models/answer_key_model.dart`**

- In `lib/models/layout_config_model.dart`:
  - Add `final NormalizedRect packageBoxRect;` (default `NormalizedRect(left: 0.66, top: 0.20, width: 0.30, height: 0.08)`), `final NormalizedRect identityPackageGridRect;` (default `NormalizedRect(left: 0.04, top: 0.23, width: 0.24, height: 0.05)`), and `final int menjodohkanColumnCount;` (default `6`, clamped `5..6`).
  - Wire them into `defaults()`, `copyWith()`, `toJson()`, and `fromJson()`.
- In `lib/models/answer_key_model.dart`:
  - Update `parseComplexChoiceList` so if a single non-empty token has length > 1 and every character is in `allowed` (e.g., `'ACD'`), split it into individual character options `{'A', 'C', 'D'}`.
  - Add `bool get hasIdenticalPackages` on `AnswerKeyConfig` comparing `pgBiasa`, `pgKompleks` sets, `benarSalah`, and `menjodohkan` between `tipeA` and `tipeB`.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test --no-pub test/models_test.dart`
Expected: PASS (all tests green).

---

### Task 2: Align `OmrProcessorService` Grid & Mode B Package Detection with `LayoutConfig`

**Files:**
- Modify: `lib/services/omr_processor_service.dart`
- Test: `test/omr_processor_service_test.dart`

**Interfaces:**
- Consumes: `LayoutConfig.menjodohkanColumnCount`, `LayoutConfig.identityPackageGridRect`
- Produces:
  - `IdentityGridReadResult.detectedPackage` (`ExamPackage?`)
  - `LjkGridLayout.computeCells(PackageAnswerKey key, int width, int height, {LayoutConfig? layout})` using `cfg.menjodohkanColumnCount` consistently across both `TIPE A` and `TIPE B`

- [ ] **Step 1: Write failing tests in `test/omr_processor_service_test.dart`**

Add tests verifying:
1. `LjkGridLayout.computeCells` generates the exact same column count (`6` when `layout.menjodohkanColumnCount == 6`, `5` when `5`) for both `tipeA` and `tipeB` keys.
2. `OmrProcessorService.readIdentityGrids` detects `ExamPackage.tipeB` when bubble `B` (column 1 of 1x2 grid) in `layout.identityPackageGridRect` is shaded on a synthetic Mode B sheet.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test --no-pub test/omr_processor_service_test.dart`
Expected: FAIL with missing `detectedPackage` getter on `IdentityGridReadResult` and `tipeA` producing 5 columns instead of 6.

- [ ] **Step 3: Implement updates in `lib/services/omr_processor_service.dart`**

- Add `final ExamPackage? detectedPackage;` to `IdentityGridReadResult` and include it in `summaryText`.
- Update `LjkGridLayout.computeCells` to read `cfg.menjodohkanColumnCount` (`6` -> `A..F`, `5` -> `A..E`) instead of `key.menjodohkanOptionCount`.
- Update `_extractIdentityGridValues` to read a 1-row x 2-column grid in `layout.identityPackageGridRect` (`col 0 = TIPE A`, `col 1 = TIPE B`) using relative contrast (`bestVal >= 0.28 && (bestVal - secondVal) >= 0.12`).

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test --no-pub test/omr_processor_service_test.dart`
Expected: PASS.

---

### Task 3: Add Mode A Package Crop & Explicit Tipe A/B Conflict Detection in `OcrMatcherService` and `AppStateProvider`

**Files:**
- Modify: `lib/services/ocr_matcher_service.dart`
- Modify: `lib/providers/app_state_provider.dart`
- Test: `test/ocr_matcher_service_test.dart`
- Test: `test/app_state_provider_test.dart`

**Interfaces:**
- Consumes: `LayoutConfig.packageBoxRect`, `IdentityGridReadResult.detectedPackage`
- Produces:
  - `PendingScanDraft.hasPackageConflict` (`bool`)
  - `PendingScanDraft.detectedSheetPackage` (`ExamPackage?`)
  - `PendingScanDraft.manualTogglePackage` (`ExamPackage`)
  - `OcrMatcherService.matchFromIdentityGrid` propagates `gridResult.detectedPackage`

- [ ] **Step 1: Write failing tests in `test/ocr_matcher_service_test.dart` and `test/app_state_provider_test.dart`**

Add tests verifying:
1. `matchFromIdentityGrid` forwards `gridResult.detectedPackage` (`ExamPackage.tipeB`) into `OcrMatchResult.detectedPackage`.
2. In `AppStateProvider.processCapturedImage`: when `activePackage` is `ExamPackage.tipeA` and the Mode B sheet has `TIPE B` shaded in `identityPackageGridRect`, `draft.detectedSheetPackage == ExamPackage.tipeB`, `draft.manualTogglePackage == ExamPackage.tipeA`, `draft.hasPackageConflict == true`, and `provider.activePackage` is NOT silently mutated on conflict (instead `draft` flags the conflict for teacher confirmation while defaulting `draft.packageType` safely or letting teacher pick!).

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test --no-pub test/ocr_matcher_service_test.dart test/app_state_provider_test.dart`
Expected: FAIL with missing `hasPackageConflict`, `detectedSheetPackage`, `manualTogglePackage`, and `detectedPackage` being `null`.

- [ ] **Step 3: Implement updates in `lib/services/ocr_matcher_service.dart` and `lib/providers/app_state_provider.dart`**

- In `OcrMatcherService`:
  - Forward `gridResult.detectedPackage` in `matchFromIdentityGrid`.
  - In `recognizeAndMatch`, also crop `cfg.packageBoxRect`, enhance with `enhancePencilCropBytes`, run OCR, and pass combined `packageText` into `matchFromSeparateTexts(..., packageText: packageText)` so `TIPE A / TIPE B` is reliably detected even if `headerRect` only surrounds the name.
- In `PendingScanDraft` & `AppStateProvider.processCapturedImage`:
  - Record `manualTogglePackage: _activePackage` and `detectedSheetPackage: ocrMatch.detectedPackage`.
  - Compute `bool get hasPackageConflict => detectedSheetPackage != null && detectedSheetPackage != manualTogglePackage;`.
  - Preserve `packageType: _activePackage` when `hasPackageConflict` is true (so the teacher's explicit stack toggle is respected until they confirm switching to `detectedSheetPackage` on `ScanResultScreen`), and do NOT mutate `_activePackage` silently behind their back.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test --no-pub test/ocr_matcher_service_test.dart test/app_state_provider_test.dart`
Expected: PASS.

---

### Task 4: Fix Stale Settings State, Identical-Key Guard, & Menjodohkan Column Selector in `SettingsScreen`

**Files:**
- Modify: `lib/screens/settings_screen.dart`
- Modify: `lib/screens/calibration_screen.dart`
- Test: `test/widget_test.dart`

**Interfaces:**
- Consumes: `AppStateProvider.answerKeyConfig`, `AppStateProvider.layoutConfig`, `AnswerKeyConfig.hasIdenticalPackages`
- Produces:
  - Live `ListenableBuilder` / provider listener sync in `SettingsScreen` when `_hasUnsavedChanges == false`
  - Unsaved-changes banner in `SettingsScreen` + `PopScope` / tab reminder
  - Identical Tipe A & B warning banner
  - Explicit `Opsi Menjodohkan LJK: 5 (A-E) / 6 (A-F)` selector synced with `LayoutConfig.menjodohkanColumnCount`
  - Interactive `packageBoxRect` / `identityPackageGridRect` + live bubble-grid preview inside `CalibrationScreen`

- [ ] **Step 1: Write failing widget tests in `test/widget_test.dart`**

Add widget tests verifying:
1. When `provider.updateAnswerKeyConfig(...)` or `restoreFromBackupJson(...)` updates keys externally while `SettingsScreen` is mounted, `SettingsScreen` text fields update to reflect the restored keys immediately.
2. Editing a key field in `SettingsScreen` shows an `"Ada perubahan belum disimpan"` indicator until `Simpan Kunci Jawaban` is tapped.
3. Setting `TIPE B` keys equal to `TIPE A` keys displays a visible warning `"Kunci Tipe A dan Tipe B identik!"`.
4. Changing the `Opsi Menjodohkan LJK` selector (`5 (A-E)` vs `6 (A-F)`) and tapping `Simpan Kunci Jawaban` updates `provider.layoutConfig.menjodohkanColumnCount`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test --no-pub test/widget_test.dart`
Expected: FAIL because `SettingsScreen` neither listens to external provider updates nor displays unsaved / identical-key warnings.

- [ ] **Step 3: Implement reactive sync & guards in `lib/screens/settings_screen.dart` and add package box + cell-grid preview in `lib/screens/calibration_screen.dart`**

- In `SettingsScreen`:
  - Subscribe to `widget.provider.addListener(_onProviderChanged)` in `initState` and remove in `dispose`; when `_hasUnsavedChanges` is `false`, call `_syncFromConfig(widget.provider.answerKeyConfig)` and sync `_menjodohkanCols = widget.provider.layoutConfig.menjodohkanColumnCount`.
  - Track `_hasUnsavedChanges` on any field/slider/column change and clear it on `_saveAll()` / `_resetDefaults()`.
  - Display warning cards when `_hasUnsavedChanges` is true and when `AnswerKeyConfig(tipeA: keyA, tipeB: keyB).hasIdenticalPackages` is true.
  - Persist `menjodohkanColumnCount` to `widget.provider.updateLayoutConfig(...)` on Save.
- In `CalibrationScreen`:
  - Add `Kotak Paket A/B` (`packageBoxRect` in Mode A) and `Grid Paket A/B` (`identityPackageGridRect` in Mode B) to `_LjkAreaKind` and `_visibleAreas`.
  - Render a `CustomPainter` grid preview inside the 4 answer block boxes using `LjkGridLayout.computeCells` so the teacher visually sees every bubble row/column aligning with their LJK photo.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test --no-pub test/widget_test.dart`
Expected: PASS.

---

### Task 5: Eliminate Remaining Decorative Controls & Harden Conflict / Audit Flows Across `ScannerScreen`, `ScanResultScreen`, and `RecapScreen`

**Files:**
- Modify: `lib/widgets/ljk_overlay_painter.dart`
- Modify: `lib/screens/scanner_screen.dart`
- Modify: `lib/screens/scan_result_screen.dart`
- Modify: `lib/screens/recap_screen.dart`
- Test: `test/widget_test.dart`

**Interfaces:**
- Consumes: `PendingScanDraft.hasPackageConflict`, `PendingScanDraft.detectedSheetPackage`, `AppStateProvider.layoutConfig`, `AppStateProvider.answerKeyConfig`
- Produces:
  - `LjkOverlayPainter({required bool isAligned, required LayoutConfig layoutConfig})` reflecting actual calibrated header ratio
  - Real tap-to-focus (`setFocusPoint`) + `"Lihat Kunci"` active-package quick-peek sheet on `ScannerScreen` (replacing the decorative `_isAligned` toggle button)
  - `"Konflik Paket Soal"` banner with 1-tap switch button on `ScanResultScreen`
  - Tappable student rows in `RecapScreen` opening an audit detail dialog/sheet (view & delete/inspect breakdown per question type)

- [ ] **Step 1: Write failing widget tests in `test/widget_test.dart`**

Add widget tests verifying:
1. When `ScanResultScreen` receives a `PendingScanDraft` with `manualTogglePackage: ExamPackage.tipeA` and `detectedSheetPackage: ExamPackage.tipeB`, it displays the conflict banner containing `'Terdeteksi TIPE B'` and a 1-tap `'Gunakan TIPE B'` button.
2. In `RecapScreen`, tapping a scanned student card opens a detail sheet showing that student's 4-section breakdown (`PG Biasa`, `PG Kompleks`, `Benar / Salah`, `Menjodohkan`) instead of being inert.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test --no-pub test/widget_test.dart`
Expected: FAIL with `'Terdeteksi TIPE B'` / `'Gunakan TIPE B'` not found and tapping a `RecapScreen` card doing nothing.

- [ ] **Step 3: Implement UI wiring in `ljk_overlay_painter.dart`, `scanner_screen.dart`, `scan_result_screen.dart`, and `recap_screen.dart`**

- Update `LjkOverlayPainter` to draw the header divider line using `layoutConfig.headerRect.bottom` and display `layoutConfig.identityMode.label`.
- Update `ScannerScreen`:
  - Tap on viewfinder triggers real `controller.setFocusPoint(Offset(dx, dy))` + visual focus reticle feedback.
  - Replace the decorative right-hand toggle button with a `"Cek Kunci"` button opening a modal sheet showing the active `TIPE A` or `TIPE B` answer key summary (so teachers can verify active keys directly from the camera screen!).
- Update `ScanResultScreen`:
  - When `widget.draft.hasPackageConflict` is true (and `_packageType != widget.draft.detectedSheetPackage`), display an amber/red `Konflik Paket Soal` card with a 1-tap `Gunakan ${detected.label}` button calling `_switchPackage(detected)`.
  - If the user has made manual edits (`_hasManualEdits`), ask confirmation before `_switchPackage` discards manual edits.
- Update `RecapScreen`:
  - Wrap `_StudentRecapTile` in `InkWell(onTap: ...)` for scanned students to open a modal bottom sheet displaying `QuestionBreakdownCard` + timestamp + OCR confidence + `Detail Nomor`.

- [ ] **Step 4: Run full analyzer & test suite**

Run:
1. `flutter test --no-pub`
2. `flutter analyze --no-pub`
Expected: 0 analyzer issues, 100% tests passing.
