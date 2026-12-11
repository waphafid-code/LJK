import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/providers/app_state_provider.dart';
import 'package:ljk_scanner_uas/screens/scan_result_screen.dart';
import 'package:ljk_scanner_uas/services/ocr_matcher_service.dart';
import 'package:ljk_scanner_uas/services/omr_processor_service.dart';

/// Anti-swap tests (Part A): a Type A sheet must ALWAYS be graded with the
/// Type A key and a Type B sheet ALWAYS with the Type B key — in initial
/// grading, in re-grading after a manual toggle change, and in re-grading
/// after a detected-package change. A detected package that disagrees with
/// the teacher's manual toggle is a conflict to confirm, never a silent
/// re-grade with the other key.
void main() {
  final config = AnswerKeyConfig.defaults();

  /// Detected answers that are 100% correct under [key] (35/35).
  Map<int, Set<String>> detectedFromKey(PackageAnswerKey key) {
    final detected = <int, Set<String>>{};
    var q = 1;
    for (final a in key.pgBiasa) {
      detected[q++] = {a};
    }
    for (final s in key.pgKompleks) {
      detected[q++] = Set<String>.from(s);
    }
    for (final a in key.benarSalah) {
      detected[q++] = {a};
    }
    for (final a in key.menjodohkan) {
      detected[q++] = {a};
    }
    return detected;
  }

  int gradeWith({
    required Map<int, Set<String>> detected,
    required PackageAnswerKey key,
  }) {
    return OmrProcessorService()
        .evaluateAnswers(detectedByQuestion: detected, answerKey: key)
        .totalBenar;
  }

  /// Minimal draft for conflict/banner tests: real OMR evaluation graded
  /// with the MANUAL toggle key, plus a valid 1x1 PNG so the annotated
  /// preview renders in widget tests.
  PendingScanDraft makeDraft({
    required ExamPackage detectedPackage,
    required ExamPackage manualTogglePackage,
  }) {
    final manualKey = config.forPackage(manualTogglePackage);
    final evaluation = OmrProcessorService().evaluateAnswers(
      detectedByQuestion: detectedFromKey(manualKey),
      answerKey: manualKey,
    );
    final omr = OmrProcessingResult(
      evaluation: evaluation,
      annotatedImageBytes: Uint8List.fromList(
        img.encodePng(img.Image(width: 1, height: 1)),
      ),
      cleanWarpedImageBytes: Uint8List(0),
      usedPerspectiveWarp: false,
      usedOpenCv: false,
    );
    return PendingScanDraft(
      ocrMatch: OcrMatchResult(
        matchedStudent: null,
        detectedClass: null,
        detectedPackage: detectedPackage,
        confidence: 0.0,
        rawOcrText: '',
        topCandidates: const [],
      ),
      omrResult: omr,
      packageType: manualTogglePackage,
      detectedSheetPackage: detectedPackage,
      manualTogglePackage: manualTogglePackage,
      originalImageBytes: Uint8List(0),
    );
  }

  group('AnswerKeyConfig.forPackage mapping (single choke point)', () {
    test('Type A always selects tipeA, Type B always selects tipeB', () {
      expect(
        config.forPackage(ExamPackage.tipeA).pgBiasa,
        config.tipeA.pgBiasa,
      );
      expect(
        config.forPackage(ExamPackage.tipeB).pgBiasa,
        config.tipeB.pgBiasa,
      );
      expect(
        config.forPackage(ExamPackage.tipeA).packageType,
        ExamPackage.tipeA,
      );
      expect(
        config.forPackage(ExamPackage.tipeB).packageType,
        ExamPackage.tipeB,
      );
      expect(config.tipeA.pgBiasa, isNot(config.tipeB.pgBiasa));
    });

    test('ExamPackage.fromCode never inverts A/B', () {
      expect(ExamPackage.fromCode('A'), ExamPackage.tipeA);
      expect(ExamPackage.fromCode('B'), ExamPackage.tipeB);
      expect(ExamPackage.fromCode('TIPE A'), ExamPackage.tipeA);
      expect(ExamPackage.fromCode('TIPE B'), ExamPackage.tipeB);
      expect(ExamPackage.fromCode('TIPE_B'), ExamPackage.tipeB);
    });

    test('JSON round-trip keeps tipe_a in tipeA and tipe_b in tipeB', () {
      final restored = AnswerKeyConfig.fromJson(config.toJson());
      expect(restored.tipeA.pgBiasa, config.tipeA.pgBiasa);
      expect(restored.tipeB.pgBiasa, config.tipeB.pgBiasa);
      expect(restored.tipeA.menjodohkan, config.tipeA.menjodohkan);
      expect(restored.tipeB.menjodohkan, config.tipeB.menjodohkan);
      expect(restored.forPackage(ExamPackage.tipeA).pgBiasa,
          config.tipeA.pgBiasa);
      expect(restored.forPackage(ExamPackage.tipeB).pgBiasa,
          config.tipeB.pgBiasa);
    });

    test('default keys are not identical across packages', () {
      expect(config.hasIdenticalPackages, isFalse);
    });
  });

  group('Grading uses the matching key, never the other one', () {
    test('Type A answers graded with Type A key score 35/35', () {
      final detected = detectedFromKey(config.tipeA);
      expect(gradeWith(detected: detected, key: config.tipeA), 35);
    });

    test('Type A answers graded with Type B key score low', () {
      final detected = detectedFromKey(config.tipeA);
      // Only 5/35 answers coincide between the two keys (1 PG Biasa +
      // 4 Benar/Salah); the rest must not count as correct.
      expect(gradeWith(detected: detected, key: config.tipeB),
          lessThanOrEqualTo(8));
    });

    test('Type B answers graded with Type B key score 35/35', () {
      final detected = detectedFromKey(config.tipeB);
      expect(gradeWith(detected: detected, key: config.tipeB), 35);
    });

    test('Type B answers graded with Type A key score low', () {
      final detected = detectedFromKey(config.tipeB);
      expect(gradeWith(detected: detected, key: config.tipeA),
          lessThanOrEqualTo(8));
    });
  });

  group('Package conflict is flagged, never silently re-graded', () {
    test('detected B + toggle A is a conflict graded with A', () {
      final draft = makeDraft(
        detectedPackage: ExamPackage.tipeB,
        manualTogglePackage: ExamPackage.tipeA,
      );
      expect(draft.hasPackageConflict, isTrue);
      expect(draft.detectedSheetPackage, ExamPackage.tipeB);
      expect(draft.manualTogglePackage, ExamPackage.tipeA);
      // The draft keeps the MANUAL toggle key: it must not silently
      // carry the detected package as its grading package.
      expect(draft.packageType, ExamPackage.tipeA);
      expect(draft.omrResult.totalBenar, 35);
    });

    test('detected A + toggle B is a conflict graded with B', () {
      final draft = makeDraft(
        detectedPackage: ExamPackage.tipeA,
        manualTogglePackage: ExamPackage.tipeB,
      );
      expect(draft.hasPackageConflict, isTrue);
      expect(draft.detectedSheetPackage, ExamPackage.tipeA);
      expect(draft.manualTogglePackage, ExamPackage.tipeB);
      expect(draft.packageType, ExamPackage.tipeB);
      expect(draft.omrResult.totalBenar, 35);
    });

    test('detected package equal to toggle is not a conflict', () {
      final draft = makeDraft(
        detectedPackage: ExamPackage.tipeA,
        manualTogglePackage: ExamPackage.tipeA,
      );
      expect(draft.hasPackageConflict, isFalse);
      expect(draft.packageType, ExamPackage.tipeA);
    });

    test('no detected package is not a conflict', () {
      final evaluation = OmrProcessorService().evaluateAnswers(
        detectedByQuestion: detectedFromKey(config.tipeA),
        answerKey: config.tipeA,
      );
      final draft = PendingScanDraft(
        ocrMatch: const OcrMatchResult(
          matchedStudent: null,
          detectedClass: null,
          detectedPackage: null,
          confidence: 0.0,
          rawOcrText: '',
          topCandidates: [],
        ),
        omrResult: OmrProcessingResult(
          evaluation: evaluation,
          annotatedImageBytes: Uint8List(0),
          cleanWarpedImageBytes: Uint8List(0),
          usedPerspectiveWarp: false,
          usedOpenCv: false,
        ),
        packageType: ExamPackage.tipeA,
        originalImageBytes: Uint8List(0),
      );
      expect(draft.hasPackageConflict, isFalse);
    });
  });

  group('ScanResultScreen conflict banner', () {
    testWidgets('detected A + toggle B shows Konflik Paket Soal banner',
        (tester) async {
      final draft = makeDraft(
        detectedPackage: ExamPackage.tipeA,
        manualTogglePackage: ExamPackage.tipeB,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ScanResultScreen(
            provider: AppStateProvider(),
            draft: draft,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Konflik Paket Soal'), findsOneWidget);
      expect(
        find.textContaining('Toggle: TIPE B — Terdeteksi: TIPE A'),
        findsOneWidget,
      );
      // One-tap confirmation to switch to the DETECTED package; the
      // banner must not silently grade with it beforehand.
      expect(find.text('Gunakan TIPE A'), findsOneWidget);
      expect(find.text('Tetap TIPE B'), findsOneWidget);
    });

    testWidgets('detected B + toggle A shows the mirrored conflict',
        (tester) async {
      final draft = makeDraft(
        detectedPackage: ExamPackage.tipeB,
        manualTogglePackage: ExamPackage.tipeA,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ScanResultScreen(
            provider: AppStateProvider(),
            draft: draft,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Konflik Paket Soal'), findsOneWidget);
      expect(
        find.textContaining('Toggle: TIPE A — Terdeteksi: TIPE B'),
        findsOneWidget,
      );
      expect(find.text('Gunakan TIPE B'), findsOneWidget);
    });

    testWidgets('no conflict when detected package equals toggle',
        (tester) async {
      final draft = makeDraft(
        detectedPackage: ExamPackage.tipeA,
        manualTogglePackage: ExamPackage.tipeA,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ScanResultScreen(
            provider: AppStateProvider(),
            draft: draft,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Konflik Paket Soal'), findsNothing);
    });
  });
}
