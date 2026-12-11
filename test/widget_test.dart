import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:ljk_scanner_uas/main.dart';
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/models/scan_result_model.dart';
import 'package:ljk_scanner_uas/providers/app_state_provider.dart';
import 'package:ljk_scanner_uas/screens/calibration_screen.dart';
import 'package:ljk_scanner_uas/screens/recap_screen.dart';
import 'package:ljk_scanner_uas/screens/scan_result_screen.dart';
import 'package:ljk_scanner_uas/screens/settings_screen.dart';
import 'package:ljk_scanner_uas/screens/splash_screen.dart';
import 'package:ljk_scanner_uas/screens/tutorial_sheet.dart';
import 'package:ljk_scanner_uas/services/ocr_matcher_service.dart';
import 'package:ljk_scanner_uas/services/omr_processor_service.dart';
import 'package:ljk_scanner_uas/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;
  late StorageService storage;
  late AppStateProvider provider;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ljk_widget_test_');
    storage = StorageService(directoryProvider: () async => tempDir);
    provider = AppStateProvider(storageService: storage);
    await provider.initialize();
  });

  tearDown(() async {
    provider.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('LjkScannerApp renders 3 navigation destinations and default Scan LJK tab', (
    tester,
  ) async {
    await tester.pumpWidget(LjkScannerApp(provider: provider));
    await tester.pump();

    expect(find.text('Scan LJK'), findsOneWidget);
    expect(find.text('OFF (2B)'), findsOneWidget);
    expect(find.text('Rekap (0/216)'), findsOneWidget);
    expect(find.text('Kunci & Kalibrasi'), findsOneWidget);
  });

  testWidgets('RecapScreen displays 216 students and filters by class X E.2', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: RecapScreen(provider: provider)),
    );
    await tester.pumpAndSettle();

    expect(find.text('0 / 216 Siswa'), findsOneWidget);
    expect(find.text('Export Excel 6 Kelas (.xlsx)'), findsOneWidget);
    expect(find.text('Export CSV Gabungan (.csv)'), findsOneWidget);
    expect(find.text('ADITYA PUTRA PRATAMA'), findsOneWidget);

    await tester.tap(find.text('X E.2').first);
    await tester.pumpAndSettle();

    expect(find.text('AISYAH ALIFAH DHANIEL'), findsOneWidget);
    expect(find.text('ADITYA PUTRA PRATAMA'), findsNothing);
  });

  testWidgets('SettingsScreen switches Tipe A / Tipe B and saves valid keys', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(provider: provider)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Preview TIPE A: Total 35 soal'), findsOneWidget);

    await tester.tap(find.text('Paket TIPE B'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Preview TIPE B: Total 35 soal'), findsOneWidget);
    expect(find.text('Simpan Kunci Jawaban (Tipe A & B)'), findsOneWidget);
  });

  testWidgets('SettingsScreen syncs on external restore, tracks unsaved changes, warns on identical A/B, and saves Menjodohkan column count', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(provider: provider)),
    );
    await tester.pumpAndSettle();

    // 1. External update syncs controllers immediately when clean (also remove 'F' from Tipe A so 5-col save succeeds)
    final customA = provider.answerKeyConfig.tipeA.copyWith(
      benarSalah: const ['S', 'S', 'S', 'S', 'S'],
      menjodohkan: const ['D', 'E', 'A', 'E', 'B'],
    );
    final noFTipeB = provider.answerKeyConfig.tipeB.copyWith(
      menjodohkan: const ['A', 'B', 'C', 'D', 'E'],
    );
    await tester.runAsync(() async {
      await provider.updateAnswerKeyConfig(
        provider.answerKeyConfig.copyWith(
          tipeA: customA,
          tipeB: noFTipeB,
        ),
      );
    });
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('S, S, S, S, S'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('S, S, S, S, S'), findsOneWidget);

    // 2. Editing shows unsaved indicator (jump to top to reach PG Biasa field)
    final verticalScrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    (tester.state(verticalScrollable.first) as ScrollableState)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
    final pgBiasaField = find.byType(TextField).first;
    await tester.enterText(pgBiasaField, 'E, E, E, E, E, E, E, E, E, E, E, E, E, E, E');
    await tester.pumpAndSettle();
    expect(find.textContaining('Ada perubahan belum disimpan'), findsOneWidget);

    // 3. Selecting 5 (A-E) Menjodohkan columns + saving persists layoutConfig
    await tester.scrollUntilVisible(
      find.text('5 (A-E)'),
      250,
      scrollable: verticalScrollable.first,
    );
    await tester.ensureVisible(find.text('5 (A-E)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 (A-E)'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Simpan Kunci Jawaban (Tipe A & B)'),
      250,
      scrollable: verticalScrollable.first,
    );
    await tester.ensureVisible(find.text('Simpan Kunci Jawaban (Tipe A & B)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simpan Kunci Jawaban (Tipe A & B)'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      if (provider.layoutConfig.menjodohkanColumnCount == 5 &&
          !provider.hasUnsavedSettingsChanges &&
          find
              .text('Kunci jawaban & kalibrasi OMR berhasil disimpan.')
              .evaluate()
              .isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
    expect(provider.layoutConfig.menjodohkanColumnCount, 5);
    expect(find.textContaining('Ada perubahan belum disimpan'), findsNothing);

    // 4. Making Tipe B identical to Tipe A shows identical-packages warning
    await tester.runAsync(() async {
      final identicalConfig = provider.answerKeyConfig.copyWith(
        tipeB: provider.answerKeyConfig.tipeA.copyWith(
          packageType: ExamPackage.tipeB,
        ),
      );
      await provider.updateAnswerKeyConfig(identicalConfig);
    });
    await tester.pumpAndSettle();
    (tester.state(verticalScrollable.first) as ScrollableState)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.textContaining('Kunci Tipe A dan Tipe B identik!'), findsOneWidget);
  });

  testWidgets(
    'ScanResultScreen renders 4 score cards and prompts before overwriting duplicate',
    timeout: const Timeout(Duration(seconds: 20)),
    (tester) async {
    final student = provider.students.first; // XE1_01
    // Pre-save an existing record to trigger duplicate confirmation.
    await tester.runAsync(() async {
      await provider.saveScanResult(
        ScanResult(
          studentId: student.id,
          nama: student.nama,
          kelas: student.kelas,
          noAbsen: student.noAbsen,
          packageType: ExamPackage.tipeA,
          pgBiasa: const SectionScore(correct: 10, wrong: 5),
          pgKompleks: const SectionScore(correct: 5, wrong: 5),
          benarSalah: const SectionScore(correct: 3, wrong: 2),
          menjodohkan: const SectionScore(correct: 4, wrong: 1),
          scannedAt: DateTime.utc(2026, 12, 10, 8, 0),
        ),
      );
    });

    final dummyImg = img.Image(width: 1000, height: 1400);
    final dummyBytes = Uint8List.fromList(img.encodeJpg(dummyImg));
    final keyA = provider.answerKeyConfig.tipeA;
    final eval = OmrProcessorService().evaluateAnswers(
      detectedByQuestion: {
        1: const <String>{}, // gray zone -> PERLU_CEK
        for (var i = 2; i <= 15; i++) i: <String>{keyA.pgBiasa[i - 1]},
        for (var i = 0; i < 10; i++) 16 + i: keyA.pgKompleks[i],
        for (var i = 0; i < 5; i++) 26 + i: <String>{keyA.benarSalah[i]},
        for (var i = 0; i < 5; i++) 31 + i: <String>{keyA.menjodohkan[i]},
      },
      answerKey: keyA,
      fillRatiosByQuestion: {
        1: const {'A': 0.27, 'B': 0.02, 'C': 0.01, 'D': 0.01, 'E': 0.01},
      },
      fillThreshold: 0.42,
    );

    final draft = PendingScanDraft(
      ocrMatch: OcrMatchResult(
        matchedStudent: student,
        detectedClass: student.kelas,
        detectedPackage: ExamPackage.tipeA,
        confidence: 0.92,
        rawOcrText: student.nama,
        topCandidates: [student],
      ),
      omrResult: OmrProcessingResult(
        evaluation: eval,
        annotatedImageBytes: dummyBytes,
        cleanWarpedImageBytes: dummyBytes,
        usedPerspectiveWarp: true,
        usedOpenCv: false,
      ),
      selectedStudent: student,
      packageType: ExamPackage.tipeA,
      originalImageBytes: dummyBytes,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<bool>(
                      builder: (_) =>
                          ScanResultScreen(provider: provider, draft: draft),
                    ),
                  );
                },
                child: const Text('Buka Hasil'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buka Hasil'));
    await tester.pumpAndSettle();

    expect(find.text('ADITYA PUTRA PRATAMA'), findsOneWidget);
    expect(find.textContaining('Bacaan pensil:'), findsOneWidget);
    expect(find.text('Kelas: X E.1'), findsOneWidget);
    expect(find.text('PG Biasa'), findsOneWidget);
    expect(find.text('PG Kompleks'), findsOneWidget);
    expect(find.text('Benar / Salah'), findsOneWidget);
    expect(find.text('Menjodohkan'), findsOneWidget);
    expect(find.textContaining('PERLU CEK'), findsOneWidget);
    expect(find.text('34'), findsWidgets);

    // 1-tap manual override on question 1 -> select 'C' (correct answer for Tipe A #1) -> 35/35!
    final q1Finder = find.byKey(const ValueKey<String>('question_btn_1'));
    await tester.ensureVisible(q1Finder);
    await tester.tap(q1Finder);
    await tester.pumpAndSettle();

    expect(find.text('Koreksi Manual No. 1 (PG Biasa)'), findsOneWidget);
    await tester.tap(find.text('C').last);
    await tester.pumpAndSettle();
    expect(find.text('35'), findsWidgets);

    await tester.tap(find.text('Simpan & Scan Berikutnya'));
    await tester.pumpAndSettle();

    expect(find.text('Data Siswa Sudah Ada'), findsOneWidget);
    await tester.tap(find.text('Timpa Data'));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      if (provider.existingResultFor('XE1_01')?.totalBenar == 35) break;
    }
    await tester.pumpAndSettle();

    expect(provider.existingResultFor('XE1_01')?.totalBenar, 35);
  });

  testWidgets('CalibrationScreen switches Mode A / Mode B and renders interactive zones', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: CalibrationScreen(provider: provider)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kotak Nama (OCR)'), findsWidgets);
    expect(find.text('Kotak Kelas (OCR)'), findsWidgets);
    expect(find.text('Kotak Paket A/B (OCR)'), findsWidgets);
    expect(find.text('Blok PG Biasa'), findsWidgets);
    expect(find.text('Blok PG Kompleks'), findsWidgets);
    expect(find.text('Blok Benar/Salah'), findsWidgets);
    expect(find.text('Blok Menjodohkan'), findsWidgets);

    await tester.tap(find.text('Mode B: Grid OMR'));
    await tester.pumpAndSettle();

    expect(find.text('Grid Kelas (OMR)'), findsWidgets);
    expect(find.text('Grid No. Absen (OMR)'), findsWidgets);
    expect(find.text('Grid Huruf Nama (OMR)'), findsWidgets);
    expect(find.text('Grid Paket A/B (OMR)'), findsWidgets);
    expect(find.text('Simpan Kalibrasi Tata Letak'), findsOneWidget);
  });

  testWidgets('ScanResultScreen displays auto-adjusted Tipe A/B banner and vivid Green/Red counts', (tester) async {
    final student = provider.students[1];
    final dummyImg = img.Image(width: 1000, height: 1400);
    final dummyBytes = Uint8List.fromList(img.encodeJpg(dummyImg));
    final keyB = provider.answerKeyConfig.tipeB;
    final eval = OmrProcessorService().evaluateAnswers(
      detectedByQuestion: {
        1: const <String>{'C'}, // wrong vs Tipe B #1 ('A')
        for (var i = 2; i <= 15; i++) i: <String>{keyB.pgBiasa[i - 1]},
        for (var i = 0; i < 10; i++) 16 + i: keyB.pgKompleks[i],
        for (var i = 0; i < 5; i++) 26 + i: <String>{keyB.benarSalah[i]},
        for (var i = 0; i < 5; i++) 31 + i: <String>{keyB.menjodohkan[i]},
      },
      answerKey: keyB,
    );

    final draft = PendingScanDraft(
      ocrMatch: OcrMatchResult(
        matchedStudent: student,
        detectedClass: student.kelas,
        detectedPackage: ExamPackage.tipeB,
        confidence: 0.91,
        rawOcrText: '${student.nama}\nTIPE SOAL B',
        topCandidates: [student],
      ),
      omrResult: OmrProcessingResult(
        evaluation: eval,
        annotatedImageBytes: dummyBytes,
        cleanWarpedImageBytes: dummyBytes,
        usedPerspectiveWarp: true,
        usedOpenCv: false,
      ),
      selectedStudent: student,
      packageType: ExamPackage.tipeB,
      detectedSheetPackage: ExamPackage.tipeB,
      manualTogglePackage: ExamPackage.tipeA,
      originalImageBytes: dummyBytes,
    );

    await tester.pumpWidget(
      MaterialApp(home: ScanResultScreen(provider: provider, draft: draft)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('TIPE SOAL B'), findsWidgets);
    expect(find.text('Gunakan TIPE A'), findsOneWidget);
    expect(find.text('BENAR'), findsOneWidget);
    expect(find.text('SALAH'), findsOneWidget);
    expect(find.text('34'), findsWidgets);
    expect(find.text('1'), findsWidgets);
  });

  testWidgets('RecapScreen opens 4-section audit detail sheet when tapping a scanned student', (tester) async {
    final student = provider.students.first;
    await tester.runAsync(() async {
      await provider.saveScanResult(
        ScanResult(
          studentId: student.id,
          nama: student.nama,
          kelas: student.kelas,
          noAbsen: student.noAbsen,
          packageType: ExamPackage.tipeB,
          pgBiasa: const SectionScore(correct: 14, wrong: 1),
          pgKompleks: const SectionScore(correct: 9, wrong: 1),
          benarSalah: const SectionScore(correct: 5, wrong: 0),
          menjodohkan: const SectionScore(correct: 4, wrong: 1),
          scannedAt: DateTime.utc(2026, 12, 10, 9, 15),
        ),
      );
    });

    await tester.pumpWidget(
      MaterialApp(home: RecapScreen(provider: provider)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('ADITYA PUTRA PRATAMA'));
    await tester.pumpAndSettle();

    expect(find.text('Detail Hasil Koreksi'), findsOneWidget);
    expect(find.text('PG Biasa'), findsOneWidget);
    expect(find.text('PG Kompleks'), findsOneWidget);
    expect(find.text('Benar / Salah'), findsOneWidget);
    expect(find.text('Menjodohkan'), findsOneWidget);
  });

  testWidgets('SettingsScreen blocks saving 5-column Menjodohkan when keys contain F', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(provider: provider)),
    );
    await tester.pumpAndSettle();

    // Tipe B defaults contain 'F' in Menjodohkan (#32), so selecting 5 (A-E) must fail validation
    await tester.scrollUntilVisible(
      find.text('5 (A-E)'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('5 (A-E)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 (A-E)'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.textContaining('mengandung huruf F'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('mengandung huruf F'), findsOneWidget);
  });

  testWidgets('SplashScreen transitions cleanly once initialized and TutorialSheet shows 4 steps', (
    tester,
  ) async {
    var finished = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          provider: provider,
          minDuration: const Duration(milliseconds: 50),
          onFinished: () => finished = true,
        ),
      ),
    );
    expect(find.text('LJK Scanner UAS'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 80));
    expect(finished, isTrue);

    await tester.runAsync(() => provider.markTutorialSeen());
    expect(provider.hasSeenTutorial, isTrue);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TutorialSheet())),
    );
    expect(find.text('Panduan Cepat Scanner LJK'), findsOneWidget);
    expect(find.text('Langkah 1 dari 4'), findsOneWidget);
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(find.text('Langkah 2 dari 4'), findsOneWidget);
  });

  testWidgets('ScanResultScreen displays PG Kompleks Benar X/Y pill badges', (
    tester,
  ) async {
    final student = provider.students.first;
    final keyA = provider.answerKeyConfig.tipeA;
    final detected = <int, Set<String>>{};
    var q = 1;
    for (final a in keyA.pgBiasa) {
      detected[q++] = {a};
    }
    for (var i = 0; i < keyA.pgKompleks.length; i++) {
      // Mark only the first expected option on Q16 (e.g. Benar 1/3)
      detected[q++] = i == 0 ? {keyA.pgKompleks[i].first} : keyA.pgKompleks[i];
    }
    for (final a in keyA.benarSalah) {
      detected[q++] = {a};
    }
    for (final a in keyA.menjodohkan) {
      detected[q++] = {a};
    }

    final omrService = OmrProcessorService();
    final eval = omrService.evaluateAnswers(
      detectedByQuestion: detected,
      answerKey: keyA,
    );
    final blankCanvas = img.Image(width: 200, height: 280);
    img.fill(blankCanvas, color: img.ColorRgb8(255, 255, 255));
    final pngBytes = Uint8List.fromList(img.encodePng(blankCanvas));

    final draft = PendingScanDraft(
      ocrMatch: OcrMatchResult(
        matchedStudent: student,
        detectedClass: student.kelas,
        detectedPackage: ExamPackage.tipeA,
        confidence: 0.96,
        rawOcrText: student.nama,
        topCandidates: [student],
      ),
      omrResult: OmrProcessingResult(
        evaluation: eval,
        annotatedImageBytes: pngBytes,
        cleanWarpedImageBytes: pngBytes,
        usedPerspectiveWarp: true,
        usedOpenCv: false,
      ),
      selectedStudent: student,
      packageType: ExamPackage.tipeA,
      originalImageBytes: pngBytes,
    );

    await tester.pumpWidget(
      MaterialApp(home: ScanResultScreen(provider: provider, draft: draft)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Detail Ketepatan PG Kompleks'), findsOneWidget);
    expect(find.text('No.16: Benar 1/3'), findsOneWidget);
  });
}
