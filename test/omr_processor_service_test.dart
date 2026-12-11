import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/models/layout_config_model.dart';
import 'package:ljk_scanner_uas/models/scan_result_model.dart';
import 'package:ljk_scanner_uas/services/omr_geometry_service.dart';
import 'package:ljk_scanner_uas/services/omr_processor_service.dart';

void main() {
  group('OmrProcessorService.evaluateAnswers', () {
    final key = AnswerKeyConfig.defaults().tipeA;
    final processor = OmrProcessorService();

    test('grades exact matches, blanks, multi-marks, and complex sets accurately', () {
      final detected = <int, Set<String>>{};
      var q = 1;

      // PG Biasa (15): 13 exact, 1 blank, 1 double-marked
      for (var i = 0; i < key.pgBiasa.length; i++) {
        if (i == 0) {
          detected[q] = <String>{}; // blank
        } else if (i == 1) {
          detected[q] = <String>{'A', 'B'}; // multi-mark -> wrong
        } else {
          detected[q] = <String>{key.pgBiasa[i]};
        }
        q++;
      }

      // PG Kompleks (10): 8 exact, 1 missing one option, 1 extra option
      for (var i = 0; i < key.pgKompleks.length; i++) {
        if (i == 0) {
          detected[q] = <String>{key.pgKompleks[i].first}; // partial -> wrong
        } else if (i == 1) {
          detected[q] = <String>{...key.pgKompleks[i], 'E', 'D'}; // superset -> wrong
          if (detected[q]!.length == key.pgKompleks[i].length) {
            detected[q] = <String>{'E'}; // ensure mismatch
          }
        } else {
          detected[q] = Set<String>.from(key.pgKompleks[i]);
        }
        q++;
      }

      // Benar/Salah (5): 4 exact, 1 wrong
      for (var i = 0; i < key.benarSalah.length; i++) {
        if (i == 0) {
          detected[q] = <String>{key.benarSalah[i] == 'B' ? 'S' : 'B'};
        } else {
          detected[q] = <String>{key.benarSalah[i]};
        }
        q++;
      }

      // Menjodohkan (5): all 5 exact
      for (var i = 0; i < key.menjodohkan.length; i++) {
        detected[q] = <String>{key.menjodohkan[i]};
        q++;
      }

      final eval = processor.evaluateAnswers(
        detectedByQuestion: detected,
        answerKey: key,
      );

      expect(eval.pgBiasa.correct, 13);
      expect(eval.pgBiasa.wrong, 2);
      expect(eval.pgBiasa.blank, 1);
      expect(eval.pgBiasa.multiMarked, 1);

      expect(eval.pgKompleks.correct, 8);
      expect(eval.pgKompleks.wrong, 2);

      expect(eval.benarSalah.correct, 4);
      expect(eval.benarSalah.wrong, 1);

      expect(eval.menjodohkan.correct, 5);
      expect(eval.menjodohkan.wrong, 0);

      expect(eval.details.length, 35);
      expect(eval.totalBenar, 30);
      expect(eval.totalSalah, 5);
    });

    test('flags gray-zone fill ratios (0.25..0.30 or low delta) as PERLU_CEK / needsCheck', () {
      final ratios = <int, Map<String, double>>{
        1: {'C': 0.27, 'B': 0.02, 'A': 0.01, 'D': 0.01, 'E': 0.01},
        2: {'C': 0.01, 'B': 0.01, 'A': 0.65, 'D': 0.01, 'E': 0.01},
      };
      final detected = <int, Set<String>>{
        1: <String>{},
        2: <String>{'A'},
      };

      final eval = processor.evaluateAnswers(
        detectedByQuestion: detected,
        answerKey: key,
        fillRatiosByQuestion: ratios,
        fillThreshold: 0.42,
      );

      expect(eval.details[0].status, AnswerStatus.needsCheck);
      expect(eval.details[0].needsCheck, isTrue);
      expect(eval.pgBiasa.needsCheck, 1);

      expect(eval.details[1].status, AnswerStatus.correct);
      expect(eval.details[1].needsCheck, isFalse);
    });

    // Part C note: the 0.16 delta below is NOT a knife edge any more.
    // Q1's delta (0.24) is decisive (>= 0.16 + 0.03 hysteresis); Q2's
    // delta (0.14) falls inside the ±0.03 hysteresis band around 0.16
    // and stays needsCheck. See the 'Deterministic OMR (Part C)' group
    // for the exact 0.15/0.16/0.20 boundary cases.
    test('relative contrast scoring accepts faint 2B pencil (>=0.30, delta >=0.16) and flags double dark (>=0.32)', () {
      // Q1: faint 2B mark on 'C' (0.34), faint erasure on 'B' (0.10) -> delta 0.24 >= 0.16 -> 'C' (correct for Tipe A #1)
      // Q2: two dark marks 'A' (0.48) and 'D' (0.34) -> secondMaxFill >= 0.32 -> needsCheck / double
      // Q3: two strong marks 'B' (0.55) and 'C' (0.49) -> multiMarked (wrong)
      final ratios = <int, Map<String, double>>{
        1: {'C': 0.34, 'B': 0.10, 'A': 0.03, 'D': 0.02, 'E': 0.01},
        2: {'C': 0.02, 'B': 0.01, 'A': 0.48, 'D': 0.34, 'E': 0.02},
        3: {'A': 0.02, 'B': 0.55, 'C': 0.49, 'D': 0.01, 'E': 0.01},
      };

      final eval = processor.evaluateAnswers(
        detectedByQuestion: const {},
        answerKey: key,
        fillRatiosByQuestion: ratios,
        fillThreshold: 0.42,
      );

      expect(eval.details[0].detectedOptions, {'C'});
      expect(eval.details[0].status, AnswerStatus.correct);
      expect(eval.details[0].needsCheck, isFalse);
      expect(eval.details[0].fillRatios['C'], closeTo(0.34, 0.001));

      expect(eval.details[1].status, AnswerStatus.needsCheck);
      expect(eval.details[1].needsCheck, isTrue);

      expect(eval.details[2].status, AnswerStatus.multiMarked);
      expect(eval.pgBiasa.multiMarked, 1);
    });
  });


  group('Deterministic OMR (Part C)', () {
    final key = AnswerKeyConfig.defaults().tipeA;
    final processor = OmrProcessorService();

    test('hysteresis: fills 0.41/0.42/0.43 stay needsCheck, 0.46 grades decisively', () {
      // Q1-Q4 of Tipe A expect C, A, E, B. A top fill within ±0.03 of
      // the 0.42 threshold is not a decisive mark — a 0.01 re-scan wobble
      // must not flip correct/wrong — so all three stay needsCheck even
      // though 0.43 is nominally above 0.42. 0.46 (>= 0.42 + 0.03) grades.
      final ratios = <int, Map<String, double>>{
        1: {'C': 0.41, 'B': 0.01, 'A': 0.01, 'D': 0.01, 'E': 0.01},
        2: {'A': 0.42, 'B': 0.01, 'C': 0.01, 'D': 0.01, 'E': 0.01},
        3: {'E': 0.43, 'B': 0.01, 'A': 0.01, 'C': 0.01, 'D': 0.01},
        4: {'B': 0.46, 'A': 0.01, 'C': 0.01, 'D': 0.01, 'E': 0.01},
      };
      final eval = processor.evaluateAnswers(
        detectedByQuestion: const {},
        answerKey: key,
        fillRatiosByQuestion: ratios,
        fillThreshold: 0.42,
      );

      expect(eval.details[0].status, AnswerStatus.needsCheck);
      expect(eval.details[0].needsCheck, isTrue);
      expect(eval.details[1].status, AnswerStatus.needsCheck);
      expect(eval.details[2].status, AnswerStatus.needsCheck);
      expect(eval.details[3].status, AnswerStatus.correct);
      expect(eval.details[3].detectedOptions, {'B'});
      expect(eval.details[3].needsCheck, isFalse);
    });

    test('hysteresis: relative delta 0.15/0.16 stays needsCheck, 0.20 wins', () {
      // Decisive relative gap is >= 0.16 + 0.03 = 0.19. Deltas of 0.15
      // and 0.16 sit inside the ±0.03 band around 0.16 and stay
      // needsCheck; a 0.20 gap wins.
      final ratios = <int, Map<String, double>>{
        1: {'C': 0.60, 'B': 0.45, 'A': 0.01, 'D': 0.01, 'E': 0.01},
        2: {'A': 0.60, 'B': 0.44, 'C': 0.01, 'D': 0.01, 'E': 0.01},
        3: {'E': 0.60, 'B': 0.40, 'A': 0.01, 'C': 0.01, 'D': 0.01},
      };
      final eval = processor.evaluateAnswers(
        detectedByQuestion: const {},
        answerKey: key,
        fillRatiosByQuestion: ratios,
        fillThreshold: 0.42,
      );

      expect(eval.details[0].status, AnswerStatus.needsCheck);
      expect(eval.details[1].status, AnswerStatus.needsCheck);
      expect(eval.details[2].status, AnswerStatus.correct);
      expect(eval.details[2].detectedOptions, {'E'});
    });

    test('relative contrast does not override the printed-letter band (0.35..0.49)', () {
      // A top fill of 0.38-0.40 with a huge gap over the other options
      // looks like a win under the old rule (top >= 0.30, delta >= 0.16),
      // but an unshaded hollow printed letter alone scores ~0.35-0.49,
      // so it stays needsCheck. A 0.34 top (below the band) still wins.
      final ratios = <int, Map<String, double>>{
        1: {'C': 0.40, 'B': 0.05, 'A': 0.02, 'D': 0.01, 'E': 0.01},
        2: {'A': 0.38, 'B': 0.02, 'C': 0.01, 'D': 0.01, 'E': 0.01},
        3: {'E': 0.34, 'B': 0.10, 'A': 0.03, 'D': 0.02, 'C': 0.01},
      };
      final eval = processor.evaluateAnswers(
        detectedByQuestion: const {},
        answerKey: key,
        fillRatiosByQuestion: ratios,
        fillThreshold: 0.42,
      );

      expect(eval.details[0].status, AnswerStatus.needsCheck);
      expect(eval.details[1].status, AnswerStatus.needsCheck);
      expect(eval.details[2].status, AnswerStatus.correct);
      expect(eval.details[2].detectedOptions, {'E'});
    });

    test('equal fill ratios resolve deterministically and never silently crown a winner', () {
      final ratios = <int, Map<String, double>>{
        // Exact tie at 0.46: ambiguous grey, not a winner.
        1: {'A': 0.46, 'B': 0.46, 'C': 0.01, 'D': 0.01, 'E': 0.01},
        // Exact tie at 0.55: two dark marks -> multiMarked, deterministically.
        2: {'A': 0.55, 'B': 0.55, 'C': 0.01, 'D': 0.01, 'E': 0.01},
      };

      OmrEvaluationResult run() => processor.evaluateAnswers(
            detectedByQuestion: const {},
            answerKey: key,
            fillRatiosByQuestion: ratios,
            fillThreshold: 0.42,
          );

      final first = run();
      final second = run();

      // Tied leaders are reported alphabetically-first (A before B);
      // the question stays needsCheck instead of guessing a winner.
      expect(first.details[0].status, AnswerStatus.needsCheck);
      expect(first.details[0].detectedOptions, {'A', 'B'});
      expect(first.details[1].status, AnswerStatus.multiMarked);
      expect(first.details[1].detectedOptions, {'A', 'B'});

      // Identical input -> byte-identical verdicts on every run.
      for (var i = 0; i < first.details.length; i++) {
        expect(second.details[i].status, first.details[i].status);
        expect(second.details[i].detectedOptions, first.details[i].detectedOptions);
        expect(second.details[i].fillRatios, first.details[i].fillRatios);
        expect(second.details[i].toJson(), first.details[i].toJson());
      }
    });

    test('same image bytes processed twice give identical details', () async {
      final layout = LayoutConfig.defaults();
      final syntheticBytes = _buildSyntheticLjkSheet(
        key: key,
        layout: layout,
        blankQuestionNumbers: {3},
        wrongOverrides: {
          1: {'E'},
          16: {'A'},
        },
      );

      final first = await processor.processImage(
        imageBytes: syntheticBytes,
        answerKey: key,
        layoutConfig: layout,
        fillThreshold: 0.42,
      );
      final second = await processor.processImage(
        imageBytes: syntheticBytes,
        answerKey: key,
        layoutConfig: layout,
        fillThreshold: 0.42,
      );

      expect(first.details.length, 35);
      expect(second.details.length, 35);
      for (var i = 0; i < first.details.length; i++) {
        final a = first.details[i];
        final b = second.details[i];
        expect(b.number, a.number);
        expect(b.status, a.status);
        expect(b.detectedOptions, a.detectedOptions);
        expect(b.fillRatios, a.fillRatios);
        expect(b.toJson(), a.toJson());
      }
      expect(second.totalBenar, first.totalBenar);
      expect(second.totalSalah, first.totalSalah);
      expect(second.cleanWarpedImageBytes, first.cleanWarpedImageBytes);
      // Same engine and warp path on both runs — no silent engine switch.
      expect(second.usedOpenCv, first.usedOpenCv);
      expect(second.warpPath, first.warpPath);
      expect(second.engineFallback, first.engineFallback);
    });

    test('engine fallback is flagged engineFallback, not silently different', () async {
      final layout = LayoutConfig.defaults();
      final syntheticBytes = _buildSyntheticLjkSheet(
        key: key,
        layout: layout,
        blankQuestionNumbers: {3},
        wrongOverrides: {
          1: {'E'},
          16: {'A'},
        },
      );

      // Forced Pure Dart run: the fallback flag must be set and the warp
      // path must say so, even though a grading is still produced.
      final fallback = await processor.processImage(
        imageBytes: syntheticBytes,
        answerKey: key,
        layoutConfig: layout,
        fillThreshold: 0.42,
        forcePureDart: true,
      );
      expect(fallback.usedOpenCv, isFalse);
      expect(fallback.engineFallback, isTrue);
      expect(fallback.warpPath, OmrProcessorService.warpPathPureDart);
      expect(fallback.details.length, 35);

      // The normal run uses OpenCV and is not flagged as a fallback.
      final normal = await processor.processImage(
        imageBytes: syntheticBytes,
        answerKey: key,
        layoutConfig: layout,
        fillThreshold: 0.42,
      );
      expect(normal.usedOpenCv, isTrue);
      expect(normal.engineFallback, isFalse);
      expect(normal.warpPath, isNot(OmrProcessorService.warpPathPureDart));
    });

    test('fillThreshold default stays 0.42 and is only adjustable between batches', () {
      expect(AnswerKeyConfig.defaultFillThreshold, 0.42);
      expect(OmrProcessorService.defaultFillThreshold, 0.42);
      expect(AnswerKeyConfig.defaults().fillThreshold, 0.42);

      final adjusted = AnswerKeyConfig.defaults().copyWith(fillThreshold: 0.5);
      expect(adjusted.fillThreshold, 0.5);
      // The default itself never moves.
      expect(AnswerKeyConfig.defaults().fillThreshold, 0.42);
    });
  });

  group('ScanResult audit fields (Part C)', () {
    test('round-trips usedOpenCv, warpPath, engineFallback, previous score/time', () {
      final scannedAt = DateTime.utc(2026, 12, 11, 10, 30);
      final previousAt = DateTime.utc(2026, 12, 11, 9, 15);
      final original = ScanResult(
        studentId: 'XE1_01',
        nama: 'Aditya Putra Pratama',
        kelas: 'X E.1',
        noAbsen: 1,
        packageType: ExamPackage.tipeA,
        pgBiasa: const SectionScore(correct: 13, wrong: 2, blank: 1),
        pgKompleks: const SectionScore(correct: 9, wrong: 1),
        benarSalah: const SectionScore(correct: 5, wrong: 0),
        menjodohkan: const SectionScore(correct: 5, wrong: 0),
        scannedAt: scannedAt,
        usedOpenCv: false,
        warpPath: OmrProcessorService.warpPathPureDart,
        engineFallback: true,
        previousScore: 30,
        previousScannedAt: previousAt,
        details: const [
          QuestionDetailResult(
            number: 1,
            type: QuestionType.pgBiasa,
            detectedOptions: {'C'},
            expectedOptions: {'C'},
            status: AnswerStatus.correct,
            fillRatios: {'C': 0.78, 'A': 0.05},
          ),
        ],
      );

      final restored = ScanResult.fromJson(original.toJson());
      expect(restored.usedOpenCv, isFalse);
      expect(restored.warpPath, OmrProcessorService.warpPathPureDart);
      expect(restored.engineFallback, isTrue);
      expect(restored.previousScore, 30);
      expect(restored.previousScannedAt, previousAt);
      expect(restored.scannedAt, scannedAt);
      expect(restored.details.first.fillRatios['C'], closeTo(0.78, 0.001));
      expect(restored.toJson(), original.toJson());
    });

    test('old JSON without the new fields still loads with safe defaults', () {
      final legacy = ScanResult.fromJson(<String, dynamic>{
        'student_id': 'XE1_01',
        'nama': 'Aditya Putra Pratama',
        'kelas': 'X E.1',
        'no_absen': 1,
        'package_type': 'A',
        'pg_biasa': const {'correct': 13, 'wrong': 2},
        'pg_kompleks': const {'correct': 9, 'wrong': 1},
        'benar_salah': const {'correct': 5, 'wrong': 0},
        'menjodohkan': const {'correct': 5, 'wrong': 0},
        'scanned_at': '2026-12-11T10:30:00.000Z',
        'ocr_confidence': 1.0,
      });
      expect(legacy.usedOpenCv, isTrue);
      expect(legacy.warpPath, 'unknown');
      expect(legacy.engineFallback, isFalse);
      expect(legacy.previousScore, isNull);
      expect(legacy.previousScannedAt, isNull);
    });

    test('QuestionDetailResult round-trips fillRatios', () {
      const detail = QuestionDetailResult(
        number: 2,
        type: QuestionType.pgBiasa,
        detectedOptions: {'A'},
        expectedOptions: {'A'},
        status: AnswerStatus.correct,
        fillRatios: {'A': 0.65, 'B': 0.12, 'C': 0.03},
      );
      final restored = QuestionDetailResult.fromJson(detail.toJson());
      expect(restored.fillRatios, detail.fillRatios);
      expect(restored.toJson(), detail.toJson());
    });
  });

  group('LjkGridLayout & Menjodohkan column alignment', () {
    test('uses LayoutConfig.menjodohkanColumnCount consistently across Tipe A and Tipe B', () {
      final defaults = AnswerKeyConfig.defaults();
      final layout6 = LayoutConfig.defaults().copyWith(menjodohkanColumnCount: 6);
      final cellsA6 = LjkGridLayout.computeCells(
        defaults.tipeA,
        1000,
        1400,
        layout: layout6,
      ).where((c) => c.questionType == QuestionType.menjodohkan).toList();
      final cellsB6 = LjkGridLayout.computeCells(
        defaults.tipeB,
        1000,
        1400,
        layout: layout6,
      ).where((c) => c.questionType == QuestionType.menjodohkan).toList();

      expect(cellsA6.length, 30); // 5 questions * 6 options
      expect(cellsB6.length, 30);
      expect(cellsA6.first.x, cellsB6.first.x);
      expect(cellsA6.last.x, cellsB6.last.x);

      final layout5 = layout6.copyWith(menjodohkanColumnCount: 5);
      final cellsA5 = LjkGridLayout.computeCells(
        defaults.tipeA,
        1000,
        1400,
        layout: layout5,
      ).where((c) => c.questionType == QuestionType.menjodohkan).toList();
      final cellsB5 = LjkGridLayout.computeCells(
        defaults.tipeB,
        1000,
        1400,
        layout: layout5,
      ).where((c) => c.questionType == QuestionType.menjodohkan).toList();

      expect(cellsA5.length, 25); // 5 questions * 5 options
      expect(cellsB5.length, 25);
    });

    test('places PG Biasa in 3 columns x 10 rows so Q11 sits to the right of Q1, and B/S & Menjodohkan fill top slots of 10-row blocks', () {
      final defaults = AnswerKeyConfig.defaults();
      final layout = LayoutConfig.defaults();
      final cells = LjkGridLayout.computeCells(
        defaults.tipeA,
        1000,
        1400,
        layout: layout,
      );

      final q1A = cells.firstWhere((c) => c.questionNumber == 1 && c.option == 'A');
      final q11A = cells.firstWhere((c) => c.questionNumber == 11 && c.option == 'A');
      final q10A = cells.firstWhere((c) => c.questionNumber == 10 && c.option == 'A');
      expect(q11A.x, greaterThan(q1A.x + 150));
      expect((q11A.y - q1A.y).abs(), lessThanOrEqualTo(2));
      expect(q10A.y, greaterThan(q1A.y + 80));

      final pgkQ16 = cells.where((c) => c.questionNumber == 16).toList();
      expect(pgkQ16.length, 6); // 6 printed bubbles A-F
    });
  });

  group('Mode B OMR Identity Grid reader', () {
    test('reads class, 2-digit absen, package A/B, and name letters from synthetic 2B bubble sheet', () async {
      final layout = LayoutConfig.defaults();
      final bytes = _buildSyntheticIdentityGridSheet(
        layout: layout,
        classIndex: 1, // X E.2
        absen: 5, // 05
        nameLetters: 'FAKHIRA',
        packageIndex: 1, // TIPE B
      );

      final processor = OmrProcessorService();
      final gridResult = await processor.readIdentityGrids(
        imageBytes: bytes,
        layoutConfig: layout,
      );

      expect(gridResult.detectedClass, 'X E.2');
      expect(gridResult.detectedAbsen, 5);
      expect(gridResult.detectedPackage, ExamPackage.tipeB);
      expect(gridResult.detectedNameLetters.startsWith('FAKHIRA'), isTrue);
    });
  });

  group('OmrProcessorService image pipeline', () {
    test('detects shaded bubbles from synthetic LJK image with shadow & returns annotated + clean warped image', () async {
      final key = AnswerKeyConfig.defaults().tipeA;
      final layout = LayoutConfig.defaults();
      final syntheticBytes = _buildSyntheticLjkSheet(
        key: key,
        layout: layout,
        blankQuestionNumbers: {3},
        wrongOverrides: {
          1: {'E'},
          16: {'A'}, // incomplete PG Kompleks
        },
      );

      final processor = OmrProcessorService();
      final result = await processor.processImage(
        imageBytes: syntheticBytes,
        answerKey: key,
        layoutConfig: layout,
        fillThreshold: 0.42,
      );

      expect(result.annotatedImageBytes.isNotEmpty, isTrue);
      expect(result.cleanWarpedImageBytes.isNotEmpty, isTrue);
      expect(result.pgBiasa.correct, 13);
      expect(result.pgBiasa.wrong, 2);
      expect(result.pgBiasa.blank, 1);
      expect(result.pgKompleks.correct, 9);
      expect(result.pgKompleks.wrong, 1);
      expect(result.benarSalah.correct, 5);
      expect(result.menjodohkan.correct, 5);
      expect(result.totalBenar, 32);
      expect(result.totalSalah, 3);
    });
  });

  group('OmrGeometryService rectification & comb registration', () {
    test('solveHomography recovers exact projective transform for >4 correspondences', () {
      final src = <(double, double)>[
        (100, 120),
        (820, 150),
        (900, 1220),
        (60, 1180),
        (460, 660),
        (640, 420),
      ];
      // Apply synthetic planar projective transform then solve inverse back.
      final dst = src.map((p) {
        final w = 1.0 + 0.00018 * p.$1 - 0.00012 * p.$2;
        final x = (0.94 * p.$1 - 0.14 * p.$2 + 180.0) / w;
        final y = (0.14 * p.$1 + 0.92 * p.$2 + 40.0) / w;
        return (x, y);
      }).toList();

      final h = OmrGeometryService.solveHomography(src, dst);
      expect(h, isNotNull);
      for (var i = 0; i < src.length; i++) {
        final p = src[i];
        final den = h![6] * p.$1 + h[7] * p.$2 + h[8];
        final px = (h[0] * p.$1 + h[1] * p.$2 + h[2]) / den;
        final py = (h[3] * p.$1 + h[4] * p.$2 + h[5]) / den;
        expect((px - dst[i].$1).abs(), lessThan(0.5));
        expect((py - dst[i].$2).abs(), lessThan(0.5));
      }
    });

    test('rectifies 13-deg rotated + keystone-tilted SMAN 4 sheet and grades 34/35', () async {
      final key = AnswerKeyConfig.defaults().tipeA;
      final layout = LayoutConfig.defaults();
      final tiltedBytes = _buildRotatedKeystoneSman4Sheet(
        key: key,
        layout: layout,
        angleDeg: 13.0,
        keystoneTopShrink: 0.12,
        wrongOverrides: {
          1: {'E'},
        },
      );

      final processor = OmrProcessorService();
      final result = await processor.processImage(
        imageBytes: tiltedBytes,
        answerKey: key,
        layoutConfig: layout,
        fillThreshold: 0.42,
      );

      expect(result.usedPerspectiveWarp, isTrue);
      expect(result.pgBiasa.correct, 14);
      expect(result.pgBiasa.wrong, 1);
      expect(result.pgKompleks.correct, 10);
      expect(result.benarSalah.correct, 5);
      expect(result.menjodohkan.correct, 5);
      expect(result.totalBenar, 34);
      expect(result.totalSalah, 1);
    });

    test('refineBlocksWithCombFilter snaps shifted lower block back onto bubble centers', () {
      final key = AnswerKeyConfig.defaults().tipeA;
      final layout = LayoutConfig.defaults();
      final uprightBytes = _buildSyntheticSman4CanonicalBytes(
        key: key,
        layout: layout,
      );
      final decoded = img.decodeImage(uprightBytes)!;
      final w = decoded.width;
      final h = decoded.height;
      final gray = OmrProcessorService.extractLuminance(decoded);
      final bin = OmrProcessorService.adaptiveThresholdMeanInv(
        gray,
        w,
        h,
        blockSize: OmrProcessorService.adaptiveThresholdBlockSize,
        c: OmrProcessorService.adaptiveThresholdC,
      );

      final shifted = layout.copyWith(
        pgKompleksRect: layout.pgKompleksRect.copyWith(
          top: layout.pgKompleksRect.top + 0.004,
        ),
      );
      final refined = OmrGeometryService.refineBlocksWithCombFilter(
        cfg: shifted,
        answerKey: key,
        binary: bin,
        w: w,
        h: h,
      );

      expect(
        (refined.pgKompleksRect.top - layout.pgKompleksRect.top).abs(),
        lessThan(0.0025),
      );
      expect(
        refined.pgKompleksRect.top,
        lessThan(shifted.pgKompleksRect.top),
      );
    });

    test('computes PG Kompleks partial match counts such as Benar 1/3', () {
      final partialKey = PackageAnswerKey(
        packageType: ExamPackage.tipeA,
        pgBiasa: const ['A'],
        pgKompleks: const [
          {'A', 'C', 'E'},
        ],
        benarSalah: const ['B'],
        menjodohkan: const ['A'],
      );
      final eval = OmrProcessorService().evaluateAnswers(
        detectedByQuestion: {
          1: {'A'},
          2: {'A', 'D'},
          3: {'B'},
          4: {'A'},
        },
        answerKey: partialKey,
      );
      final pgk = eval.details[1];
      expect(pgk.status, AnswerStatus.wrong);
      expect(pgk.matchedExpectedCount, 1);
      expect(pgk.extraSelectedCount, 1);
      expect(pgk.partialCorrectLabel, 'Benar 1/3');
    });
  });
}

/// Generates a clean synthetic LJK bitmap with a solid outer border, grid borders,
/// simulated uneven lighting/shadow gradient, and shaded bubbles matching [key].
Uint8List _buildSyntheticLjkSheet({
  required PackageAnswerKey key,
  required LayoutConfig layout,
  Set<int> blankQuestionNumbers = const {},
  Map<int, Set<String>> wrongOverrides = const {},
}) {
  const width = 1000;
  const height = 1400;
  final canvas = img.Image(width: width, height: height);

  // Fill white paper with subtle diagonal lighting shadow to test adaptive thresholding.
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final shade = 245 - ((x + y) * 35 ~/ (width + height));
      canvas.setPixelRgb(x, y, shade, shade, shade);
    }
  }

  // Draw outer thick answer box border (black) at margin 20..980, 20..1380.
  img.drawRect(
    canvas,
    x1: 20,
    y1: 20,
    x2: width - 20,
    y2: height - 20,
    color: img.ColorRgb8(15, 15, 15),
    thickness: 6,
  );

  final cells = LjkGridLayout.computeCells(key, width, height, layout: layout);

  // Build expected/selected options per question.
  final selectedByQ = <int, Set<String>>{};
  var q = 1;
  for (final ans in key.pgBiasa) {
    selectedByQ[q++] = {ans};
  }
  for (final ansSet in key.pgKompleks) {
    selectedByQ[q++] = Set<String>.from(ansSet);
  }
  for (final ans in key.benarSalah) {
    selectedByQ[q++] = {ans};
  }
  for (final ans in key.menjodohkan) {
    selectedByQ[q++] = {ans};
  }
  for (final blankQ in blankQuestionNumbers) {
    selectedByQ[blankQ] = {};
  }
  wrongOverrides.forEach((k, v) {
    selectedByQ[k] = v;
  });

  // Draw cell outlines and fill shaded bubbles.
  for (final cell in cells) {
    final x1 = cell.x;
    final y1 = cell.y;
    final x2 = cell.x + cell.width;
    final y2 = cell.y + cell.height;

    img.drawRect(
      canvas,
      x1: x1,
      y1: y1,
      x2: x2,
      y2: y2,
      color: img.ColorRgb8(120, 120, 120),
      thickness: 1,
    );

    final chosen = selectedByQ[cell.questionNumber] ?? const <String>{};
    if (chosen.contains(cell.option)) {
      final padX = (cell.width * 0.22).round();
      final padY = (cell.height * 0.22).round();
      img.fillRect(
        canvas,
        x1: x1 + padX,
        y1: y1 + padY,
        x2: x2 - padX,
        y2: y2 - padY,
        color: img.ColorRgb8(20, 20, 20),
      );
    }
  }

  return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
}

Uint8List _buildSyntheticIdentityGridSheet({
  required LayoutConfig layout,
  required int classIndex,
  required int absen,
  required String nameLetters,
  int? packageIndex,
}) {
  const width = 1000;
  const height = 1400;
  final canvas = img.Image(width: width, height: height);
  img.fill(canvas, color: img.ColorRgb8(248, 248, 248));

  void fillBoxCell(
    NormalizedRect rect,
    int rows,
    int cols,
    int r,
    int c,
  ) {
    final left = rect.left * width;
    final top = rect.top * height;
    final rw = rect.width * width;
    final rh = rect.height * height;
    final cellW = rw / cols;
    final cellH = rh / rows;
    final x1 = (left + c * cellW + cellW * 0.18).round();
    final y1 = (top + r * cellH + cellH * 0.18).round();
    final x2 = (left + (c + 1) * cellW - cellW * 0.18).round();
    final y2 = (top + (r + 1) * cellH - cellH * 0.18).round();
    img.fillRect(
      canvas,
      x1: x1,
      y1: y1,
      x2: x2,
      y2: y2,
      color: img.ColorRgb8(45, 45, 45),
    );
  }

  // Class grid: 6 rows x 1 col
  fillBoxCell(layout.identityClassGridRect, 6, 1, classIndex, 0);

  // Absen grid: 10 rows (0..9) x 2 cols
  final tens = absen ~/ 10;
  final units = absen % 10;
  fillBoxCell(layout.identityAbsenGridRect, 10, 2, tens, 0);
  fillBoxCell(layout.identityAbsenGridRect, 10, 2, units, 1);

  // Name grid: 26 rows (A..Z) x 12 cols
  for (var col = 0; col < nameLetters.length && col < 12; col++) {
    final code = nameLetters.codeUnitAt(col) - 65;
    if (code >= 0 && code < 26) {
      fillBoxCell(layout.identityNameGridRect, 26, 12, code, col);
    }
  }

  // Package grid: 1 row x 2 cols (0 = TIPE A, 1 = TIPE B)
  if (packageIndex != null && (packageIndex == 0 || packageIndex == 1)) {
    fillBoxCell(layout.identityPackageGridRect, 1, 2, 0, packageIndex);
  }

  return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
}

Uint8List _buildSyntheticSman4CanonicalBytes({
  required PackageAnswerKey key,
  required LayoutConfig layout,
  Map<int, Set<String>> wrongOverrides = const {},
}) {
  const width = 1000;
  const height = 1400;
  final canvas = img.Image(width: width, height: height);
  img.fill(canvas, color: img.ColorRgb8(246, 246, 246));

  void hLine(double yFrac, double x0Frac, double x1Frac, {int thick = 3}) {
    img.fillRect(
      canvas,
      x1: (x0Frac * width).round(),
      y1: (yFrac * height).round() - thick ~/ 2,
      x2: (x1Frac * width).round(),
      y2: (yFrac * height).round() + thick ~/ 2,
      color: img.ColorRgb8(25, 25, 25),
    );
  }

  void vLine(double xFrac, double y0Frac, double y1Frac, {int thick = 3}) {
    img.fillRect(
      canvas,
      x1: (xFrac * width).round() - thick ~/ 2,
      y1: (y0Frac * height).round(),
      x2: (xFrac * width).round() + thick ~/ 2,
      y2: (y1Frac * height).round(),
      color: img.ColorRgb8(25, 25, 25),
    );
  }

  // Printed SMAN 4 LJK table divider structure (matching canon constants).
  hLine(0.205, 0.100, 0.914); // Header bottom
  hLine(OmrGeometryService.canonPgTitleY, 0.100, 0.914);
  hLine(0.232, 0.100, 0.914); // PG title bottom
  hLine(OmrGeometryService.canonMidY, 0.100, 0.914, thick: 4);
  hLine(0.422, 0.100, 0.914); // Lower box top
  hLine(0.618, 0.100, 0.914); // Lower box bottom
  hLine(OmrGeometryService.canonUraianY, 0.100, 0.914, thick: 4);

  vLine(0.100, 0.218, 0.780, thick: 4);
  vLine(0.378, 0.422, 0.618, thick: 3); // PGK right wall
  vLine(OmrGeometryService.canonBsLeftX, 0.422, 0.618, thick: 4);
  vLine(0.594, 0.422, 0.618, thick: 3); // B/S right wall
  vLine(OmrGeometryService.canonSepX, 0.422, 0.618, thick: 4);
  vLine(0.914, 0.218, 0.780, thick: 4);

  final cells = LjkGridLayout.computeCells(key, width, height, layout: layout);
  final selectedByQ = <int, Set<String>>{};
  var q = 1;
  for (final ans in key.pgBiasa) {
    selectedByQ[q++] = {ans};
  }
  for (final ansSet in key.pgKompleks) {
    selectedByQ[q++] = ansSet;
  }
  for (final ans in key.benarSalah) {
    selectedByQ[q++] = {ans};
  }
  for (final ans in key.menjodohkan) {
    selectedByQ[q++] = {ans};
  }
  wrongOverrides.forEach((k, v) {
    selectedByQ[k] = v;
  });

  for (final cell in cells) {
    final cx = (cell.x + cell.width / 2).round();
    final cy = (cell.y + cell.height / 2).round();
    final r = math.max(4, (math.min(cell.width, cell.height) * 0.40).round());
    img.drawCircle(
      canvas,
      x: cx,
      y: cy,
      radius: r,
      color: img.ColorRgb8(85, 85, 85),
    );
    final chosen = selectedByQ[cell.questionNumber] ?? const <String>{};
    if (chosen.contains(cell.option)) {
      img.fillCircle(
        canvas,
        x: cx,
        y: cy,
        radius: math.max(3, r - 1),
        color: img.ColorRgb8(28, 28, 28),
      );
    }
  }

  return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
}

Uint8List _buildRotatedKeystoneSman4Sheet({
  required PackageAnswerKey key,
  required LayoutConfig layout,
  required double angleDeg,
  required double keystoneTopShrink,
  Map<int, Set<String>> wrongOverrides = const {},
}) {
  final upright = img.decodeImage(
    _buildSyntheticSman4CanonicalBytes(
      key: key,
      layout: layout,
      wrongOverrides: wrongOverrides,
    ),
  )!;
  final w = upright.width.toDouble();
  final h = upright.height.toDouble();
  final dstW = (w * 1.16).round();
  final dstH = (h * 1.16).round();
  final rad = angleDeg * math.pi / 180.0;
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);
  final cx = w / 2.0;
  final cy = h / 2.0;

  final srcCorners = <(double, double)>[
    (0, 0),
    (w - 1, 0),
    (w - 1, h - 1),
    (0, h - 1),
  ];
  final dstCorners = srcCorners.map((p) {
    var x = p.$1 - cx;
    var y = p.$2 - cy;
    if (y < 0) {
      x *= 1.0 - keystoneTopShrink;
      y *= 1.0 - keystoneTopShrink * 0.45;
    }
    return (
      x * cosA - y * sinA + dstW * 0.47,
      x * sinA + y * cosA + dstH * 0.52,
    );
  }).toList();

  final invH = OmrGeometryService.solveHomography(dstCorners, srcCorners)!;
  final canvas = img.Image(width: dstW, height: dstH);
  for (var y = 0; y < dstH; y++) {
    for (var x = 0; x < dstW; x++) {
      final den = invH[6] * x + invH[7] * y + invH[8];
      final sx = (invH[0] * x + invH[1] * y + invH[2]) / den;
      final sy = (invH[3] * x + invH[4] * y + invH[5]) / den;
      if (sx < 0 || sx >= w - 1 || sy < 0 || sy >= h - 1) {
        canvas.setPixelRgb(x, y, 58, 46, 38);
      } else {
        final p = upright.getPixel(sx.floor(), sy.floor());
        canvas.setPixelRgb(x, y, p.r, p.g, p.b);
      }
    }
  }
  return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
}
