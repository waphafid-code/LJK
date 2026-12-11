import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:opencv_dart/opencv.dart' as cv;

import '../models/answer_key_model.dart';
import '../models/layout_config_model.dart';
import '../models/scan_result_model.dart';
import '../models/student_model.dart';
import 'omr_geometry_service.dart';

/// Represents a single option bubble cell in canonical warped coordinates.
class LjkBubbleCell {
  const LjkBubbleCell({
    required this.questionNumber,
    required this.questionType,
    required this.option,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final int questionNumber;
  final QuestionType questionType;
  final String option;
  final int x;
  final int y;
  final int width;
  final int height;
}

/// Output of Mode B OMR identity bubble grid reading (`Kelas`, `No. Absen`, `Huruf Nama`, `Paket`).
class IdentityGridReadResult {
  const IdentityGridReadResult({
    required this.detectedClass,
    required this.detectedAbsen,
    required this.detectedNameLetters,
    this.detectedPackage,
    this.engineFallback = false,
  });

  final String? detectedClass;
  final int? detectedAbsen;
  final String detectedNameLetters;
  final ExamPackage? detectedPackage;

  /// Part C: true when the OpenCV identity reader failed and this result
  /// came from the Pure Dart reader instead. Callers must surface this
  /// (flag for review) rather than treat the two engines' geometry as
  /// silently interchangeable.
  final bool engineFallback;

  IdentityGridReadResult copyWith({bool? engineFallback}) {
    return IdentityGridReadResult(
      detectedClass: detectedClass,
      detectedAbsen: detectedAbsen,
      detectedNameLetters: detectedNameLetters,
      detectedPackage: detectedPackage,
      engineFallback: engineFallback ?? this.engineFallback,
    );
  }

  String get summaryText {
    final parts = <String>[
      if (detectedPackage != null) detectedPackage!.label,
      if (detectedClass != null) 'Kelas: $detectedClass',
      if (detectedAbsen != null) 'Absen: ${detectedAbsen.toString().padLeft(2, '0')}',
      if (detectedNameLetters.isNotEmpty) 'Nama OMR: $detectedNameLetters',
    ];
    return parts.isEmpty ? '(Grid OMR tidak terbaca)' : parts.join(' | ');
  }
}

/// Deterministic layout mapping for the canonical `1000 x 1400` warped LJK answer box.
class LjkGridLayout {
  static const int canonicalWidth = 1000;
  static const int canonicalHeight = 1400;

  /// Computes all bubble bounding boxes for [key] scaled to [width] x [height]
  /// using calibrated [layout] bounding boxes (defaulting to SMAN 4 Padang LJK geometry).
  static List<LjkBubbleCell> computeCells(
    PackageAnswerKey key,
    int width,
    int height, {
    LayoutConfig? layout,
  }) {
    final cfg = layout ?? LayoutConfig.defaults();
    final cells = <LjkBubbleCell>[];
    var qNum = 1;

    qNum = _appendPgBiasaGrid(
      target: cells,
      startQuestionNumber: qNum,
      count: key.pgBiasa.length,
      colGroups: cfg.pgBiasaColumnCount,
      rowsPerGroup: cfg.pgBiasaRowsPerColumn,
      left: (width * cfg.pgBiasaRect.left).round(),
      top: (height * cfg.pgBiasaRect.top).round(),
      sectionWidth: (width * cfg.pgBiasaRect.width).round(),
      sectionHeight: (height * cfg.pgBiasaRect.height).round(),
    );

    final pgkOptions = cfg.pgKompleksColumnCount == 6
        ? const ['A', 'B', 'C', 'D', 'E', 'F']
        : const ['A', 'B', 'C', 'D', 'E'];
    qNum = _appendGridSection(
      target: cells,
      startQuestionNumber: qNum,
      count: key.pgKompleks.length,
      totalPrintedRows: math.max(key.pgKompleks.length, cfg.pgKompleksTotalRows),
      options: pgkOptions,
      type: QuestionType.pgKompleks,
      left: (width * cfg.pgKompleksRect.left).round(),
      top: (height * cfg.pgKompleksRect.top).round(),
      sectionWidth: (width * cfg.pgKompleksRect.width).round(),
      sectionHeight: (height * cfg.pgKompleksRect.height).round(),
    );

    qNum = _appendGridSection(
      target: cells,
      startQuestionNumber: qNum,
      count: key.benarSalah.length,
      totalPrintedRows: math.max(key.benarSalah.length, cfg.benarSalahTotalRows),
      options: const ['B', 'S'],
      type: QuestionType.benarSalah,
      left: (width * cfg.benarSalahRect.left).round(),
      top: (height * cfg.benarSalahRect.top).round(),
      sectionWidth: (width * cfg.benarSalahRect.width).round(),
      sectionHeight: (height * cfg.benarSalahRect.height).round(),
    );

    final matchOptions = cfg.menjodohkanColumnCount == 6
        ? const ['A', 'B', 'C', 'D', 'E', 'F']
        : const ['A', 'B', 'C', 'D', 'E'];
    _appendGridSection(
      target: cells,
      startQuestionNumber: qNum,
      count: key.menjodohkan.length,
      totalPrintedRows:
          math.max(key.menjodohkan.length, cfg.menjodohkanTotalRows),
      options: matchOptions,
      type: QuestionType.menjodohkan,
      left: (width * cfg.menjodohkanRect.left).round(),
      top: (height * cfg.menjodohkanRect.top).round(),
      sectionWidth: (width * cfg.menjodohkanRect.width).round(),
      sectionHeight: (height * cfg.menjodohkanRect.height).round(),
    );

    return cells;
  }

  static int _appendPgBiasaGrid({
    required List<LjkBubbleCell> target,
    required int startQuestionNumber,
    required int count,
    required int colGroups,
    required int rowsPerGroup,
    required int left,
    required int top,
    required int sectionWidth,
    required int sectionHeight,
  }) {
    if (count <= 0) return startQuestionNumber;
    if (colGroups <= 1) {
      return _appendGridSection(
        target: target,
        startQuestionNumber: startQuestionNumber,
        count: count,
        totalPrintedRows: math.max(count, rowsPerGroup),
        options: const ['A', 'B', 'C', 'D', 'E'],
        type: QuestionType.pgBiasa,
        left: left,
        top: top,
        sectionWidth: sectionWidth,
        sectionHeight: sectionHeight,
      );
    }

    // SMAN 4 Padang LJK 3-column PG Biasa layout: each bubble cluster occupies ~20.7%
    // of total PG area width with printed item numbers sitting in the gaps.
    final clusterRatio = colGroups == 3 ? 0.207 : 0.34;
    final subWidth = math.max(20, (sectionWidth * clusterRatio).round());
    final step = (sectionWidth - subWidth) / (colGroups - 1);

    var remaining = count;
    var qNum = startQuestionNumber;
    for (var g = 0; g < colGroups && remaining > 0; g++) {
      final sliceCount = math.min(rowsPerGroup, remaining);
      final subLeft = (left + g * step).round();
      qNum = _appendGridSection(
        target: target,
        startQuestionNumber: qNum,
        count: sliceCount,
        totalPrintedRows: rowsPerGroup,
        options: const ['A', 'B', 'C', 'D', 'E'],
        type: QuestionType.pgBiasa,
        left: subLeft,
        top: top,
        sectionWidth: subWidth,
        sectionHeight: sectionHeight,
      );
      remaining -= sliceCount;
    }
    return qNum;
  }

  static int _appendGridSection({
    required List<LjkBubbleCell> target,
    required int startQuestionNumber,
    required int count,
    required int totalPrintedRows,
    required List<String> options,
    required QuestionType type,
    required int left,
    required int top,
    required int sectionWidth,
    required int sectionHeight,
  }) {
    if (count <= 0) return startQuestionNumber;
    final effectiveRows = math.max(count, totalPrintedRows);
    final rowH = sectionHeight / effectiveRows;
    final colW = sectionWidth / options.length;
    // Printed LJK bubbles are circular (diameter ~ min(colW, rowH) * 0.86): keep
    // each bounding box square and tightly centered so highlights never overhang left/right.
    final bubbleSide = math.max(
      8,
      math.min((colW * 0.84).round(), (rowH * 0.86).round()),
    );

    for (var r = 0; r < count; r++) {
      final qNum = startQuestionNumber + r;
      final centerY = top + (r + 0.5) * rowH;
      final cy = (centerY - bubbleSide / 2.0).round();
      for (var c = 0; c < options.length; c++) {
        final centerX = left + (c + 0.5) * colW;
        final cx = (centerX - bubbleSide / 2.0).round();
        target.add(
          LjkBubbleCell(
            questionNumber: qNum,
            questionType: type,
            option: options[c],
            x: cx,
            y: cy,
            width: bubbleSide,
            height: bubbleSide,
          ),
        );
      }
    }
    return startQuestionNumber + count;
  }
}

/// Pure grading breakdown produced from detected bubble options.
class OmrEvaluationResult {
  const OmrEvaluationResult({
    required this.pgBiasa,
    required this.pgKompleks,
    required this.benarSalah,
    required this.menjodohkan,
    required this.details,
  });

  final SectionScore pgBiasa;
  final SectionScore pgKompleks;
  final SectionScore benarSalah;
  final SectionScore menjodohkan;
  final List<QuestionDetailResult> details;

  int get totalBenar =>
      pgBiasa.correct +
      pgKompleks.correct +
      benarSalah.correct +
      menjodohkan.correct;

  int get totalSalah =>
      pgBiasa.wrong +
      pgKompleks.wrong +
      benarSalah.wrong +
      menjodohkan.wrong;

  int get totalNeedsCheck =>
      pgBiasa.needsCheck +
      pgKompleks.needsCheck +
      benarSalah.needsCheck +
      menjodohkan.needsCheck;
}

/// Complete output of OMR processing, including clean & annotated warped preview bytes.
///
/// Part C audit trail: [warpPath] records which warp produced the canonical
/// image ('perspective' | 'homography' | 'resize' | 'pure-dart' | 'unknown')
/// and [engineFallback] records whether the Pure Dart engine graded the
/// sheet because OpenCV failed (or was forced off). A fallback result is
/// still a usable grading, but it must be flagged for review — never
/// silently treated as identical to an OpenCV result.
class OmrProcessingResult {
  const OmrProcessingResult({
    required this.evaluation,
    required this.annotatedImageBytes,
    required this.cleanWarpedImageBytes,
    required this.usedPerspectiveWarp,
    required this.usedOpenCv,
    this.warpPath = 'unknown',
    this.engineFallback = false,
    this.effectiveLayout,
    this.alignedCells,
  });

  final OmrEvaluationResult evaluation;
  final Uint8List annotatedImageBytes;
  final Uint8List cleanWarpedImageBytes;
  final bool usedPerspectiveWarp;
  final bool usedOpenCv;
  final String warpPath;
  final bool engineFallback;
  final LayoutConfig? effectiveLayout;
  final List<LjkBubbleCell>? alignedCells;

  SectionScore get pgBiasa => evaluation.pgBiasa;
  SectionScore get pgKompleks => evaluation.pgKompleks;
  SectionScore get benarSalah => evaluation.benarSalah;
  SectionScore get menjodohkan => evaluation.menjodohkan;
  List<QuestionDetailResult> get details => evaluation.details;
  int get totalBenar => evaluation.totalBenar;
  int get totalSalah => evaluation.totalSalah;
  int get totalNeedsCheck => evaluation.totalNeedsCheck;
}

/// Offline 2B-pencil OMR processor running CLAHE + adaptiveThreshold +
/// Relative Contrast Scoring inside `Isolate.run()`.
///
/// Part C: the image pipeline parameters below are FROZEN named constants.
/// The OpenCV and Pure Dart engines must binarise the same sheet the same
/// way, and every warp/resize path targets the same canonical size
/// (`LjkGridLayout.canonicalWidth` x `LjkGridLayout.canonicalHeight`,
/// 1000x1400). Change a constant only deliberately, with the boundary
/// tests in test/omr_processor_service_test.dart updated to match.
class OmrProcessorService {
  static const int maxInputWidth = 1600;
  static const double innerCellMarginRatio = 0.19;

  // --- Frozen 2B-pencil pipeline parameters (Part C) ---
  // CLAHE clip limit / tile grid and Gaussian blur kernel, shared by the
  // OpenCV paths. The Pure Dart equivalent is the tile-based local
  // contrast stretch in [applyLocalContrastStretchClahe] (same 8x8 tiles).
  static const double claheClipLimit = 2.5;
  static const int claheTileGridSize = 8;
  static const int gaussianBlurKernelSize = 5;
  // Adaptive-threshold parameters. The main pipeline scales the block
  // size as max(adaptiveThresholdMinBlockSize, width ~/ divisor | 1);
  // the identity-grid reader uses the fixed [adaptiveThresholdBlockSize].
  // (An older comment said C=13; the code always used C=12 — frozen at 12.)
  static const int adaptiveThresholdBlockSize = 31;
  static const int adaptiveThresholdC = 12;
  static const int adaptiveThresholdBlockDivisor = 20;
  static const int adaptiveThresholdMinBlockSize = 25;

  /// Default fill threshold. Frozen — see
  /// [AnswerKeyConfig.defaultFillThreshold]. Kept in sync with it; the
  /// value must not change mid-batch (see [AnswerKeyConfig.fillThreshold]).
  static const double defaultFillThreshold = 0.42;

  /// Hysteresis half-width around the 0.42 / 0.30 / 0.16 decision
  /// thresholds. A fill-ratio change of 0.01 (one re-photography wobble)
  /// must never flip a verdict: values within ±[hysteresis] of a
  /// threshold stay [AnswerStatus.needsCheck] instead of grading.
  static const double hysteresis = 0.03;

  static const double grayZoneMinRatio = 0.25;

  /// Top of the gray zone: a top fill below this is ambiguous 2B grey,
  /// never a decisive mark. Equals [defaultFillThreshold].
  static const double grayZoneMaxRatio = defaultFillThreshold;
  static const double relativeWinMinFill = 0.30;
  static const double relativeWinMinDelta = 0.16;
  static const double doubleDarkSecondFill = 0.32;

  /// Fill ratios produced by unshaded hollow printed option letters
  /// ('A'..'F' printed on the sheet score ~0.35..0.49 with no pencil at
  /// all). A top fill inside this band is NOT a decisive mark on its own:
  /// the relative-contrast rule must not override the gray zone for it.
  static const double printedLetterBandMin = 0.35;
  static const double printedLetterBandMax = 0.49;

  /// Warp-path labels persisted on [OmrProcessingResult.warpPath] and
  /// [ScanResult.warpPath] (see scan_result_model.dart).
  static const String warpPathPerspective = 'perspective';
  static const String warpPathHomography = 'homography';
  static const String warpPathResize = 'resize';
  static const String warpPathPureDart = 'pure-dart';
  static const String warpPathUnknown = 'unknown';

  /// Rectifies rotated/keystone-tilted LJK photos onto upright canonical coordinates
  /// before OCR header cropping so `Nama`, `Kelas`, and `PAKET A/B` read reliably.
  Future<Uint8List> rectifySheetForOcr(Uint8List imageBytes) {
    return Isolate.run(
      () => OmrGeometryService.rectifySheetBytesIfDetected(imageBytes),
    );
  }

  /// Processes answer area of [imageBytes] in a background isolate.
  ///
  /// [fillThreshold] must be the same value for every scan in a batch
  /// (see [AnswerKeyConfig.fillThreshold]). [forcePureDart] is a
  /// diagnostic/test hook: when true the OpenCV engine is skipped and the
  /// Pure Dart engine runs instead, flagged with `engineFallback: true`
  /// on the result — the same flag a real OpenCV failure produces.
  Future<OmrProcessingResult> processImage({
    required Uint8List imageBytes,
    required PackageAnswerKey answerKey,
    LayoutConfig? layoutConfig,
    double fillThreshold = defaultFillThreshold,
    bool forcePureDart = false,
  }) {
    final keyJson = answerKey.toJson();
    final pkg = answerKey.packageType;
    final layoutJson = (layoutConfig ?? LayoutConfig.defaults()).toJson();
    return Isolate.run(
      () => _processInIsolate(
        imageBytes: imageBytes,
        answerKeyJson: keyJson,
        packageType: pkg,
        layoutJson: layoutJson,
        fillThreshold: fillThreshold,
        forcePureDart: forcePureDart,
      ),
    );
  }

  /// Mode B: Reads Class (`X E.1`..`X E.6`), 2-digit Absen (`01`..`36`), and Name letter bubbles (`A`..`Z`).
  Future<IdentityGridReadResult> readIdentityGrids({
    required Uint8List imageBytes,
    required LayoutConfig layoutConfig,
  }) {
    final layoutJson = layoutConfig.toJson();
    return Isolate.run(
      () => _readIdentityGridsInIsolate(
        imageBytes: imageBytes,
        layoutJson: layoutJson,
      ),
    );
  }

  /// Re-evaluates manual question overrides and redraws green/red/orange boxes on [cleanWarpedImageBytes].
  OmrProcessingResult reannotateManualEdits({
    required Uint8List cleanWarpedImageBytes,
    required PackageAnswerKey answerKey,
    required LayoutConfig layoutConfig,
    required Map<int, Set<String>> selectedByQuestion,
    required Set<int> remainingNeedsCheckNumbers,
    required bool usedPerspectiveWarp,
    required bool usedOpenCv,
    String warpPath = warpPathUnknown,
    bool engineFallback = false,
    Map<int, Map<String, double>>? existingFillRatios,
    List<LjkBubbleCell>? alignedCells,
  }) {
    final rawEval = evaluateAnswers(
      detectedByQuestion: selectedByQuestion,
      answerKey: answerKey,
    );

    final updatedDetails = rawEval.details.map((d) {
      final preservedRatios = existingFillRatios?[d.number] ?? d.fillRatios;
      if (remainingNeedsCheckNumbers.contains(d.number) &&
          d.status != AnswerStatus.correct) {
        return d.copyWith(
          status: AnswerStatus.needsCheck,
          needsCheck: true,
          fillRatios: preservedRatios,
        );
      }
      return d.copyWith(fillRatios: preservedRatios);
    }).toList();

    final recomputed = _summarizeFromDetails(updatedDetails);
    final decoded = img.decodeImage(cleanWarpedImageBytes);
    final Uint8List annotatedBytes;
    List<LjkBubbleCell>? resolvedCells = alignedCells;
    if (decoded != null) {
      if (resolvedCells == null) {
        final dw = decoded.width;
        final dh = decoded.height;
        final gray = extractLuminance(decoded);
        final bin = adaptiveThresholdMeanInv(
          gaussianBlur3x3(applyLocalContrastStretchClahe(gray, dw, dh), dw, dh),
          dw,
          dh,
          blockSize: math.max(
            adaptiveThresholdMinBlockSize,
            ((dw ~/ adaptiveThresholdBlockDivisor) | 1),
          ),
          c: adaptiveThresholdC,
        );
        final rawCells = LjkGridLayout.computeCells(
          answerKey,
          dw,
          dh,
          layout: layoutConfig,
        );
        resolvedCells = OmrGeometryService.alignCellsToPrintedCircles(
          cells: rawCells,
          binary: bin,
          w: dw,
          h: dh,
        );
      }
      _drawAnnotationsPureDart(decoded, resolvedCells, recomputed.details);
      annotatedBytes = Uint8List.fromList(img.encodeJpg(decoded, quality: 88));
    } else {
      annotatedBytes = cleanWarpedImageBytes;
    }

    return OmrProcessingResult(
      evaluation: recomputed,
      annotatedImageBytes: annotatedBytes,
      cleanWarpedImageBytes: cleanWarpedImageBytes,
      usedPerspectiveWarp: usedPerspectiveWarp,
      usedOpenCv: usedOpenCv,
      warpPath: warpPath,
      engineFallback: engineFallback,
      effectiveLayout: layoutConfig,
      alignedCells: resolvedCells,
    );
  }

  /// Evaluates answers using 2B-pencil Relative Contrast Scoring when [fillRatiosByQuestion]
  /// is supplied, or direct [detectedByQuestion] sets otherwise.
  OmrEvaluationResult evaluateAnswers({
    required Map<int, Set<String>> detectedByQuestion,
    required PackageAnswerKey answerKey,
    Map<int, Map<String, double>>? fillRatiosByQuestion,
    double fillThreshold = defaultFillThreshold,
  }) {
    final details = <QuestionDetailResult>[];
    var qNum = 1;

    for (final expected in answerKey.pgBiasa) {
      details.add(
        _evaluateSingleChoiceQuestion(
          qNum: qNum++,
          type: QuestionType.pgBiasa,
          expected: expected.trim().toUpperCase(),
          detectedOverride: detectedByQuestion[qNum - 1],
          ratios: fillRatiosByQuestion?[qNum - 1],
          fillThreshold: fillThreshold,
        ),
      );
    }

    for (final expectedRaw in answerKey.pgKompleks) {
      final ratios = fillRatiosByQuestion?[qNum];
      final expectedSet = expectedRaw.map((e) => e.trim().toUpperCase()).toSet();
      final Set<String> detected;
      bool hasGrayZone = false;

      if (ratios != null && ratios.isNotEmpty) {
        final rowMin = ratios.values.reduce(math.min);
        final rowMax = ratios.values.reduce(math.max);
        // Clamp row baseline at >= 0.18 so an extra blank column (e.g. 'F' = 0.04)
        // never makes ordinary unshaded printed letters (0.25-0.32) look dark.
        final baseline = math.max(rowMin, 0.18);
        final spanAboveBaseline = math.max(0.0, rowMax - baseline);
        final relGapRequired = math.max(0.14, spanAboveBaseline * 0.38);
        detected = <String>{};
        // Deterministic order (fill desc, option letter asc) so the
        // detected set never depends on map-insertion order.
        final sortedRatios = ratios.entries.toList()
          ..sort(_compareFillEntries);
        for (final entry in sortedRatios) {
          // Only grade options within allowedPgOptions (e.g., A-E); pre-printed
          // extra column 'F' still serves as unshaded row baseline reference.
          if (!PackageAnswerKey.allowedPgOptions.contains(entry.key) &&
              !expectedSet.contains(entry.key)) {
            continue;
          }
          // Relative-contrast win must not fire for a value inside the
          // printed-letter band when the row baseline is itself printed
          // ink: such a value is a hollow letter, not a 2B mark.
          final inPrintedBand = entry.value >= printedLetterBandMin &&
              entry.value <= printedLetterBandMax;
          final isRelativeStrong = baseline <= 0.34 &&
              entry.value >= 0.34 &&
              spanAboveBaseline >= relativeWinMinDelta &&
              (entry.value - baseline) >= relGapRequired &&
              !(inPrintedBand && baseline >= grayZoneMinRatio);
          if (entry.value >= fillThreshold || isRelativeStrong) {
            detected.add(entry.key);
          } else if (entry.value >= fillThreshold - hysteresis &&
              (entry.value - baseline) >= relativeWinMinDelta &&
              (rowMax - entry.value) <= 0.48) {
            // Gray-zone candidate within ±hysteresis below the threshold:
            // ambiguous 2B grey, not a decisive mark (was a 0.385 literal).
            hasGrayZone = true;
          }
        }
      } else {
        detected = _normalizedSet(detectedByQuestion[qNum]);
      }

      final AnswerStatus status;
      if (hasGrayZone && !_setEquals(detected, expectedSet)) {
        status = AnswerStatus.needsCheck;
      } else if (detected.isEmpty) {
        status = AnswerStatus.blank;
      } else if (_setEquals(detected, expectedSet)) {
        status = AnswerStatus.correct;
      } else {
        status = AnswerStatus.wrong;
      }

      details.add(
        QuestionDetailResult(
          number: qNum++,
          type: QuestionType.pgKompleks,
          detectedOptions: detected,
          expectedOptions: expectedSet,
          status: status,
          needsCheck: status == AnswerStatus.needsCheck,
          fillRatios: ratios == null
              ? const <String, double>{}
              : Map<String, double>.unmodifiable(ratios),
        ),
      );
    }

    for (final expected in answerKey.benarSalah) {
      details.add(
        _evaluateSingleChoiceQuestion(
          qNum: qNum++,
          type: QuestionType.benarSalah,
          expected: expected.trim().toUpperCase(),
          detectedOverride: detectedByQuestion[qNum - 1],
          ratios: fillRatiosByQuestion?[qNum - 1],
          fillThreshold: fillThreshold,
        ),
      );
    }

    for (final expected in answerKey.menjodohkan) {
      details.add(
        _evaluateSingleChoiceQuestion(
          qNum: qNum++,
          type: QuestionType.menjodohkan,
          expected: expected.trim().toUpperCase(),
          detectedOverride: detectedByQuestion[qNum - 1],
          ratios: fillRatiosByQuestion?[qNum - 1],
          fillThreshold: fillThreshold,
        ),
      );
    }

    return _summarizeFromDetails(details);
  }

  static QuestionDetailResult _evaluateSingleChoiceQuestion({
    required int qNum,
    required QuestionType type,
    required String expected,
    required Set<String>? detectedOverride,
    required Map<String, double>? ratios,
    required double fillThreshold,
  }) {
    final expectedSet = <String>{expected};

    final ratioCopy = ratios == null
        ? const <String, double>{}
        : Map<String, double>.unmodifiable(ratios);

    // Shared needsCheck construction for every ambiguous branch below.
    QuestionDetailResult needsCheckResult(Set<String> detected) {
      return QuestionDetailResult(
        number: qNum,
        type: type,
        detectedOptions: detected,
        expectedOptions: expectedSet,
        status: AnswerStatus.needsCheck,
        needsCheck: true,
        fillRatios: ratioCopy,
      );
    }

    if (ratios != null && ratios.isNotEmpty) {
      // Deterministic order: darkest first; exact ties break
      // alphabetically (A before B ...) so the same ratios always pick
      // the same leading option, never map-insertion order.
      final sorted = ratios.entries.toList()..sort(_compareFillEntries);
      final top = sorted.first;
      final second = sorted.length > 1
          ? sorted[1]
          : MapEntry<String, double>('', 0.0);
      final delta = top.value - second.value;
      // A fill inside the printed-letter band (hollow printed option
      // letters alone score ~0.35..0.49) is not a decisive 2B mark.
      final inPrintedBand = top.value >= printedLetterBandMin &&
          top.value <= printedLetterBandMax;
      // A relative gap within ±hysteresis of 0.16 is ambiguous: a 0.01
      // re-scan wobble must not flip correct/wrong.
      final decisiveDelta = delta >= relativeWinMinDelta + hysteresis;
      final ambiguousDelta = delta >= relativeWinMinDelta - hysteresis &&
          delta < relativeWinMinDelta + hysteresis;

      // 1) Two options both clearly dark AND close together -> Jawaban Ganda (Wrong).
      // A gap inside the hysteresis band around 0.16 is ambiguous, not a
      // double mark; a decisive gap falls through to the relative winner.
      final multiThresh = math.max(fillThreshold, 0.48);
      if (top.value >= multiThresh && second.value >= multiThresh) {
        if (delta < relativeWinMinDelta - hysteresis) {
          final multi = sorted
              .where((e) => e.value >= multiThresh)
              .map((e) => e.key)
              .toSet();
          return QuestionDetailResult(
            number: qNum,
            type: type,
            detectedOptions: multi,
            expectedOptions: expectedSet,
            status: AnswerStatus.multiMarked,
            needsCheck: false,
            fillRatios: ratioCopy,
          );
        }
        if (ambiguousDelta) {
          return needsCheckResult(<String>{top.key, second.key});
        }
      }

      // 2) Ambiguous relative gap (within ±hysteresis of 0.16): neither a
      // clear winner nor a clear double mark -> needsCheck. Checked before
      // the relative win and the absolute threshold so a 0.01 fill wobble
      // cannot flip the verdict.
      if (top.value >= relativeWinMinFill && ambiguousDelta) {
        return needsCheckResult(<String>{top.key, second.key});
      }

      // 3) Relative contrast winner for 2B pencil: maxFill >= 0.30 & a
      // decisive delta >= 0.16 + hysteresis (0.19). It must NOT override
      // the gray zone when the top fill sits in the printed-letter band
      // (~0.35-0.49): a hollow printed letter alone scores there.
      // Checked BEFORE doubleDarkSecondFill so a clear shaded bubble
      // (e.g. 0.78 - 0.47 = 0.31) is never overridden by printed letters.
      if (!inPrintedBand &&
          top.value >= relativeWinMinFill + hysteresis &&
          decisiveDelta) {
        final chosen = <String>{top.key};
        final isCorrect = top.key == expected;
        return QuestionDetailResult(
          number: qNum,
          type: type,
          detectedOptions: chosen,
          expectedOptions: expectedSet,
          status: isCorrect ? AnswerStatus.correct : AnswerStatus.wrong,
          needsCheck: false,
          fillRatios: ratioCopy,
        );
      }

      // 4) Exact tie on the leading fill: never silently crown a winner.
      // The deterministic sort already puts the alphabetically-first tied
      // option first, so reporting is stable; the question stays
      // needsCheck instead of guessing between the tied options.
      if (second.key.isNotEmpty &&
          top.value == second.value &&
          top.value >= grayZoneMinRatio) {
        return needsCheckResult(<String>{top.key, second.key});
      }

      // 5) Second darkest option >= 0.32 with narrow gap -> Perlu Cek (ambiguous/heavy erasure)
      if (second.value >= doubleDarkSecondFill) {
        return needsCheckResult(<String>{top.key, second.key});
      }

      // 6) Standard threshold, with hysteresis: only a fill at least 0.03
      // above the threshold is a decisive mark. A fill inside the
      // ±0.03 band around the threshold falls through to the gray zone.
      if (top.value >= fillThreshold + hysteresis) {
        final chosen = <String>{top.key};
        final isCorrect = top.key == expected;
        return QuestionDetailResult(
          number: qNum,
          type: type,
          detectedOptions: chosen,
          expectedOptions: expectedSet,
          status: isCorrect ? AnswerStatus.correct : AnswerStatus.wrong,
          needsCheck: false,
          fillRatios: ratioCopy,
        );
      }

      // 7) Gray-zone ambiguous mark (0.25 .. fillThreshold + hysteresis,
      // including the ±0.03 band around the threshold) without a clear
      // relative gap -> needsCheck, never a silent correct/wrong.
      if (top.value >= grayZoneMinRatio) {
        return needsCheckResult(const <String>{});
      }

      // 8) Blank
      return QuestionDetailResult(
        number: qNum,
        type: type,
        detectedOptions: const <String>{},
        expectedOptions: expectedSet,
        status: AnswerStatus.blank,
        needsCheck: false,
        fillRatios: ratioCopy,
      );
    }

    // Direct set evaluation (used for manual edits / unit tests without ratios)
    final detected = _normalizedSet(detectedOverride);
    final status = _gradeSingleChoice(detected, expected);
    return QuestionDetailResult(
      number: qNum,
      type: type,
      detectedOptions: detected,
      expectedOptions: expectedSet,
      status: status,
      needsCheck: false,
      fillRatios: ratioCopy,
    );
  }

  static OmrEvaluationResult _summarizeFromDetails(
    List<QuestionDetailResult> details,
  ) {
    SectionScore scoreFor(QuestionType type) {
      var correct = 0;
      var wrong = 0;
      var blank = 0;
      var multi = 0;
      var needsCheck = 0;
      for (final d in details.where((item) => item.type == type)) {
        if (d.status == AnswerStatus.correct) {
          correct++;
        } else {
          wrong++;
          if (d.status == AnswerStatus.blank) blank++;
          if (d.status == AnswerStatus.multiMarked) multi++;
          if (d.needsCheck || d.status == AnswerStatus.needsCheck) {
            needsCheck++;
          }
        }
      }
      return SectionScore(
        correct: correct,
        wrong: wrong,
        blank: blank,
        multiMarked: multi,
        needsCheck: needsCheck,
      );
    }

    return OmrEvaluationResult(
      pgBiasa: scoreFor(QuestionType.pgBiasa),
      pgKompleks: scoreFor(QuestionType.pgKompleks),
      benarSalah: scoreFor(QuestionType.benarSalah),
      menjodohkan: scoreFor(QuestionType.menjodohkan),
      details: details,
    );
  }

  /// Deterministic fill ordering: darkest first, exact ties broken by
  /// option letter (A before B ...) so equal ratios never depend on
  /// map-insertion order.
  static int _compareFillEntries(
    MapEntry<String, double> a,
    MapEntry<String, double> b,
  ) {
    final byValue = b.value.compareTo(a.value);
    if (byValue != 0) return byValue;
    return a.key.compareTo(b.key);
  }

  static AnswerStatus _gradeSingleChoice(
    Set<String> detected,
    String expected,
  ) {
    if (detected.isEmpty) return AnswerStatus.blank;
    if (detected.length > 1) return AnswerStatus.multiMarked;
    return detected.first == expected ? AnswerStatus.correct : AnswerStatus.wrong;
  }

  static Set<String> _normalizedSet(Set<String>? raw) {
    if (raw == null || raw.isEmpty) return <String>{};
    return raw
        .map((e) => e.trim().toUpperCase())
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  static bool _setEquals(Set<String> a, Set<String> b) {
    if (a.length != b.length) return false;
    return a.containsAll(b);
  }

  static OmrProcessingResult _processInIsolate({
    required Uint8List imageBytes,
    required Map<String, dynamic> answerKeyJson,
    required ExamPackage packageType,
    required Map<String, dynamic> layoutJson,
    required double fillThreshold,
    bool forcePureDart = false,
  }) {
    final answerKey = PackageAnswerKey.fromJson(
      answerKeyJson,
      fallbackPackage: packageType,
    );
    final layoutConfig = LayoutConfig.fromJson(layoutJson);

    // Part C: never silently fall back OpenCV -> Pure Dart. The two
    // engines produce different geometry, so a failed OpenCV run is
    // reported with engineFallback=true (and warpPath 'pure-dart') on the
    // result. The UI/storage layer must flag such scans for review
    // instead of treating them as identical to an OpenCV scan.
    // If the Pure Dart engine also fails, the error propagates: no
    // result is silently fabricated.
    if (!forcePureDart) {
      try {
        return _processWithOpenCv(
          imageBytes: imageBytes,
          answerKey: answerKey,
          layoutConfig: layoutConfig,
          fillThreshold: fillThreshold,
        );
      } catch (_) {
        // Fall through to the flagged Pure Dart run below.
      }
    }
    return _processWithPureDart(
      imageBytes: imageBytes,
      answerKey: answerKey,
      layoutConfig: layoutConfig,
      fillThreshold: fillThreshold,
      engineFallback: true,
    );
  }

  static IdentityGridReadResult _readIdentityGridsInIsolate({
    required Uint8List imageBytes,
    required Map<String, dynamic> layoutJson,
  }) {
    final layout = LayoutConfig.fromJson(layoutJson);
    try {
      return _readIdentityGridsOpenCv(imageBytes: imageBytes, layout: layout);
    } catch (_) {
      // Part C: flag the engine switch instead of silently returning a
      // Pure Dart reading as if it came from OpenCV.
      return _readIdentityGridsPureDart(
        imageBytes: imageBytes,
        layout: layout,
      ).copyWith(engineFallback: true);
    }
  }

  static IdentityGridReadResult _readIdentityGridsOpenCv({
    required Uint8List imageBytes,
    required LayoutConfig layout,
  }) {
    final rawMat = cv.imdecode(imageBytes, cv.IMREAD_COLOR);
    if (rawMat.isEmpty) {
      rawMat.dispose();
      throw StateError('Failed to decode image');
    }

    cv.Mat? resized;
    cv.Mat? gray;
    cv.Mat? claheMat;
    cv.Mat? blurred;
    cv.Mat? thresh;
    cv.CLAHE? clahe;

    try {
      if (rawMat.cols > maxInputWidth) {
        final targetH = math.max(
          1,
          (rawMat.rows * maxInputWidth / rawMat.cols).round(),
        );
        resized = cv.resize(rawMat, (maxInputWidth, targetH));
      } else {
        resized = rawMat.clone();
      }

      gray = cv.cvtColor(resized, cv.COLOR_BGR2GRAY);
      clahe = cv.CLAHE.create(
        claheClipLimit,
        (claheTileGridSize, claheTileGridSize),
      );
      claheMat = clahe.apply(gray);
      blurred = cv.gaussianBlur(
        claheMat,
        (gaussianBlurKernelSize, gaussianBlurKernelSize),
        0,
      );
      thresh = cv.adaptiveThreshold(
        blurred,
        255,
        cv.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv.THRESH_BINARY_INV,
        adaptiveThresholdBlockSize,
        adaptiveThresholdC.toDouble(),
      );

      final w = thresh.cols;
      final h = thresh.rows;

      double ratioAt(int rx, int ry, int rw, int rh) {
        final roi = thresh!.region(cv.Rect(rx, ry, rw, rh));
        final nz = cv.countNonZero(roi);
        roi.dispose();
        return nz / (rw * rh);
      }

      return _extractIdentityGridValues(
        w: w,
        h: h,
        layout: layout,
        measureCell: ratioAt,
      );
    } finally {
      rawMat.dispose();
      resized?.dispose();
      gray?.dispose();
      claheMat?.dispose();
      blurred?.dispose();
      thresh?.dispose();
      clahe?.dispose();
    }
  }

  static IdentityGridReadResult _readIdentityGridsPureDart({
    required Uint8List imageBytes,
    required LayoutConfig layout,
  }) {
    var decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      return const IdentityGridReadResult(
        detectedClass: null,
        detectedAbsen: null,
        detectedNameLetters: '',
      );
    }
    if (decoded.width > maxInputWidth) {
      decoded = img.copyResize(decoded, width: maxInputWidth);
    }
    final w = decoded.width;
    final h = decoded.height;
    final gray = extractLuminance(decoded);
    final stretched = applyLocalContrastStretchClahe(gray, w, h);
    final blurred = gaussianBlur3x3(stretched, w, h);
    final binary = adaptiveThresholdMeanInv(
      blurred,
      w,
      h,
      blockSize: adaptiveThresholdBlockSize,
      c: adaptiveThresholdC,
    );

    double ratioAt(int rx, int ry, int rw, int rh) {
      var dark = 0;
      for (var yy = ry; yy < ry + rh; yy++) {
        final off = yy * w;
        for (var xx = rx; xx < rx + rw; xx++) {
          if (binary[off + xx] > 0) dark++;
        }
      }
      return dark / (rw * rh);
    }

    return _extractIdentityGridValues(
      w: w,
      h: h,
      layout: layout,
      measureCell: ratioAt,
    );
  }

  static int? _pickBestCellIndex({
    required NormalizedRect rect,
    required int w,
    required int h,
    required int rows,
    required int cols,
    required int fixedIndex,
    required bool alongRows,
    required double Function(int rx, int ry, int rw, int rh) measureCell,
  }) {
    final bx = rect.left * w;
    final by = rect.top * h;
    final cellW = (rect.width * w) / cols;
    final cellH = (rect.height * h) / rows;
    final count = alongRows ? rows : cols;

    var bestIdx = -1;
    var bestVal = 0.0;
    var secondVal = 0.0;

    for (var i = 0; i < count; i++) {
      final r = alongRows ? i : fixedIndex;
      final c = alongRows ? fixedIndex : i;
      final rx = (bx + c * cellW + cellW * 0.20).round().clamp(0, w - 2);
      final ry = (by + r * cellH + cellH * 0.20).round().clamp(0, h - 2);
      final rw = math.max(1, math.min((cellW * 0.60).round(), w - rx));
      final rh = math.max(1, math.min((cellH * 0.60).round(), h - ry));
      final val = measureCell(rx, ry, rw, rh);
      if (val > bestVal) {
        secondVal = bestVal;
        bestVal = val;
        bestIdx = i;
      } else if (val > secondVal) {
        secondVal = val;
      }
    }

    if (bestVal >= 0.28 && (bestVal - secondVal) >= 0.12) {
      return bestIdx;
    }
    return null;
  }

  static IdentityGridReadResult _extractIdentityGridValues({
    required int w,
    required int h,
    required LayoutConfig layout,
    required double Function(int rx, int ry, int rw, int rh) measureCell,
  }) {
    final classIdx = _pickBestCellIndex(
      rect: layout.identityClassGridRect,
      w: w,
      h: h,
      rows: 6,
      cols: 1,
      fixedIndex: 0,
      alongRows: true,
      measureCell: measureCell,
    );
    final detectedClass =
        (classIdx != null && classIdx >= 0 && classIdx < kAllClasses.length)
            ? kAllClasses[classIdx]
            : null;

    final tens = _pickBestCellIndex(
      rect: layout.identityAbsenGridRect,
      w: w,
      h: h,
      rows: 10,
      cols: 2,
      fixedIndex: 0,
      alongRows: true,
      measureCell: measureCell,
    );
    final units = _pickBestCellIndex(
      rect: layout.identityAbsenGridRect,
      w: w,
      h: h,
      rows: 10,
      cols: 2,
      fixedIndex: 1,
      alongRows: true,
      measureCell: measureCell,
    );
    int? detectedAbsen;
    if (tens != null && units != null) {
      final combined = tens * 10 + units;
      if (combined >= 1 && combined <= 36) {
        detectedAbsen = combined;
      }
    } else if (units != null && units >= 1 && units <= 9) {
      detectedAbsen = units;
    }

    final nameBuffer = StringBuffer();
    const maxNameCols = 12;
    for (var col = 0; col < maxNameCols; col++) {
      final letterIdx = _pickBestCellIndex(
        rect: layout.identityNameGridRect,
        w: w,
        h: h,
        rows: 26,
        cols: maxNameCols,
        fixedIndex: col,
        alongRows: true,
        measureCell: measureCell,
      );
      if (letterIdx != null && letterIdx >= 0 && letterIdx < 26) {
        nameBuffer.writeCharCode(65 + letterIdx);
      } else {
        nameBuffer.write(' ');
      }
    }

    final pkgIdx = _pickBestCellIndex(
      rect: layout.identityPackageGridRect,
      w: w,
      h: h,
      rows: 1,
      cols: 2,
      fixedIndex: 0,
      alongRows: false,
      measureCell: measureCell,
    );
    final detectedPackage = pkgIdx == 0
        ? ExamPackage.tipeA
        : (pkgIdx == 1 ? ExamPackage.tipeB : null);

    return IdentityGridReadResult(
      detectedClass: detectedClass,
      detectedAbsen: detectedAbsen,
      detectedNameLetters: nameBuffer.toString().trim().replaceAll(RegExp(r'\s+'), ' '),
      detectedPackage: detectedPackage,
    );
  }

  /// Automatically aligns default SMAN 4 Padang OMR zones to the sheet's actual printed
  /// horizontal divider (`midY`) and outer vertical walls (`leftWall` / `rightWall`)
  /// so hand-held vertical framing and zoom differences never misalign bubble centers.
  static LayoutConfig _snapSman4Layout({
    required LayoutConfig cfg,
    required int w,
    required int h,
    required bool Function(int x, int y) isDarkPixel,
    bool isRectified = false,
  }) {
    if (!cfg.usesDefaultSman4AnswerBoxes || w < 100 || h < 140) {
      return cfg;
    }

    double rowLineDensity(int y, int xStart, int xEnd) {
      var hits = 0;
      var total = 0;
      final yLo = math.max(0, y - 2);
      final yHi = math.min(h - 1, y + 2);
      for (var x = xStart; x < xEnd; x += 2) {
        total++;
        for (var yy = yLo; yy <= yHi; yy++) {
          if (isDarkPixel(x, yy)) {
            hits++;
            break;
          }
        }
      }
      return total > 0 ? hits / total : 0.0;
    }

    double colLineDensity(int x, int yStart, int yEnd) {
      var hits = 0;
      var total = 0;
      final xLo = math.max(0, x - 2);
      final xHi = math.min(w - 1, x + 2);
      for (var y = yStart; y < yEnd; y += 2) {
        total++;
        for (var xx = xLo; xx <= xHi; xx++) {
          if (isDarkPixel(xx, y)) {
            hits++;
            break;
          }
        }
      }
      return total > 0 ? hits / total : 0.0;
    }

    final hxStart = (w * 0.25).round();
    final hxEnd = (w * 0.75).round();

    final midScanLo = isRectified ? (h * 0.392).round() : (h * 0.34).round();
    final midScanHi = isRectified ? (h * 0.415).round() : (h * 0.54).round();
    final earlyStopDensity = isRectified ? 0.56 : 0.68;

    var bestMidY = -1;
    var bestMidDensity = 0.0;
    for (var y = midScanLo; y <= midScanHi; y++) {
      final d = rowLineDensity(y, hxStart, hxEnd);
      if (d > bestMidDensity) {
        bestMidDensity = d;
        bestMidY = y;
      }
      // Prefer the upper PG-bottom horizontal divider once we find a strong
      // line so double borders don't pull midNorm downward.
      if (d >= earlyStopDensity && bestMidY >= 0 && (y - bestMidY) <= 3) {
        bestMidY = y;
        bestMidDensity = d;
        break;
      }
    }
    if (bestMidY < 0 || bestMidDensity < 0.48) {
      return isRectified ? LayoutConfig.defaults() : cfg;
    }

    final midNorm = bestMidY / h;

    // Locate lower horizontal divider of "URAIAN" (~0.221..0.258 below midNorm),
    // skipping the PGK/BS/Match box bottom line (~0.211..0.219) so both photos scale cleanly.
    var bestBotY = -1;
    var bestBotDensity = 0.0;
    final botLo = math.min(h - 2, (h * (midNorm + 0.221)).round());
    final botHi = math.min(h - 1, (h * (midNorm + 0.258)).round());
    for (var y = botLo; y <= botHi; y++) {
      final d = rowLineDensity(y, hxStart, hxEnd);
      if (d > bestBotDensity) {
        bestBotDensity = d;
        bestBotY = y;
      }
    }

    if (bestBotY < 0 || bestBotDensity < 0.45) {
      return cfg;
    }

    // Locate internal vertical dividers in the lower answer half:
    // Taking the center of the RIGHTMOST contiguous wall (density >= 0.55) avoids
    // grabbing the adjacent gutter wall (pgkRight sits 0.024 left of bsLeft;
    // bsRight sits 0.028 left of sepX) and prevents line-thickness rightward bias.
    final bsStart = math.min(h - 2, (h * (midNorm + 0.02)).round());
    final bsEnd = math.min(h - 1, (h * (midNorm + 0.19)).round());

    double findRightmostWall(double xLoFrac, double xHiFrac, double fallback) {
      final xStart = (w * xLoFrac).round();
      final xEnd = (w * xHiFrac).round();
      var clusterStart = -1;
      var clusterEnd = -1;
      var inCluster = false;
      for (var x = xStart; x <= xEnd; x++) {
        if (colLineDensity(x, bsStart, bsEnd) >= 0.55) {
          if (!inCluster) {
            clusterStart = x;
            inCluster = true;
          }
          clusterEnd = x;
        } else {
          inCluster = false;
        }
      }
      if (clusterStart < 0) return fallback;
      return ((clusterStart + clusterEnd) / 2.0) / w;
    }

    final bsLeft = isRectified
        ? findRightmostWall(0.392, 0.418, 0.405)
        : findRightmostWall(0.385, 0.445, 0.405);
    final sepX = isRectified
        ? findRightmostWall(0.610, 0.636, 0.623)
        : findRightmostWall(0.600, 0.675, 0.623);
    final span = (sepX - bsLeft).clamp(0.19, 0.26);
    final scaleX = (span / 0.218).clamp(0.95, 1.08);

    final botSpan = (bestBotY / h - midNorm).clamp(0.215, 0.260);
    final scaleY = (botSpan / 0.224).clamp(0.95, 1.07);

    return cfg.copyWith(
      pgBiasaRect: NormalizedRect(
        left: (bsLeft - 0.225).clamp(0.05, 0.40),
        top: (midNorm - 0.152 * scaleY).clamp(0.05, 0.80),
        width: 0.692,
        height: (0.150 * scaleY).clamp(0.08, 0.28),
      ),
      pgKompleksRect: NormalizedRect(
        left: (bsLeft - 0.233 * (1.0 + 0.45 * (scaleX - 1.0))).clamp(0.05, 0.40),
        top: (midNorm + 0.048 * scaleY).clamp(0.10, 0.82),
        width: (0.183 * scaleX).clamp(0.10, 0.35),
        height: (0.151 * scaleY).clamp(0.08, 0.28),
      ),
      benarSalahRect: NormalizedRect(
        left: (bsLeft + 0.077).clamp(0.35, 0.65),
        top: (midNorm + 0.048 * scaleY).clamp(0.10, 0.82),
        width: (0.072 * scaleX).clamp(0.04, 0.16),
        height: (0.151 * scaleY).clamp(0.08, 0.28),
      ),
      menjodohkanRect: NormalizedRect(
        left: (sepX + 0.072).clamp(0.55, 0.85),
        top: (midNorm + 0.048 * scaleY).clamp(0.10, 0.82),
        width: (0.195 * scaleX).clamp(0.10, 0.32),
        height: (0.151 * scaleY).clamp(0.08, 0.28),
      ),
    );
  }

  static OmrProcessingResult _processWithOpenCv({
    required Uint8List imageBytes,
    required PackageAnswerKey answerKey,
    required LayoutConfig layoutConfig,
    required double fillThreshold,
  }) {
    final rawMat = cv.imdecode(imageBytes, cv.IMREAD_COLOR);
    if (rawMat.isEmpty) {
      rawMat.dispose();
      throw StateError('Failed to decode image with OpenCV');
    }

    cv.Mat? resized;
    cv.Mat? gray;
    cv.Mat? claheMat;
    cv.Mat? blurred;
    cv.Mat? thresh;
    cv.Mat? warpedColor;
    cv.Mat? warpedThresh;
    cv.Mat? warpedGrayMat;
    cv.CLAHE? clahe;

    try {
      if (rawMat.cols > maxInputWidth) {
        final targetH = math.max(
          1,
          (rawMat.rows * maxInputWidth / rawMat.cols).round(),
        );
        resized = cv.resize(rawMat, (maxInputWidth, targetH));
      } else {
        resized = rawMat.clone();
      }

      // 2B Pencil Pipeline (frozen Part C constants): Grayscale -> CLAHE
      // -> GaussianBlur -> AdaptiveThreshold(block ~ w/20, C=12).
      // Every path below warps/resizes to the same canonical
      // 1000x1400 (dstW x dstH) before any bubble is scored.
      final blockSize = math.max(
        adaptiveThresholdMinBlockSize,
        ((resized.cols ~/ adaptiveThresholdBlockDivisor) | 1),
      );
      gray = cv.cvtColor(resized, cv.COLOR_BGR2GRAY);
      clahe = cv.CLAHE.create(
        claheClipLimit,
        (claheTileGridSize, claheTileGridSize),
      );
      claheMat = clahe.apply(gray);
      blurred = cv.gaussianBlur(
        claheMat,
        (gaussianBlurKernelSize, gaussianBlurKernelSize),
        0,
      );
      thresh = cv.adaptiveThreshold(
        blurred,
        255,
        cv.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv.THRESH_BINARY_INV,
        blockSize,
        adaptiveThresholdC.toDouble(),
      );

      const dstW = LjkGridLayout.canonicalWidth;
      const dstH = LjkGridLayout.canonicalHeight;

      final quad = _findAnswerBoxQuadOpenCv(thresh, resized.cols, resized.rows);
      var usedContourWarp = false;
      var usedSheetRectify = false;

      if (quad != null) {
        final ordered = _orderCorners(quad);
        final srcVec = cv.VecPoint.fromList(ordered);
        final dstVec = cv.VecPoint.fromList(<cv.Point>[
          cv.Point(0, 0),
          cv.Point(dstW - 1, 0),
          cv.Point(dstW - 1, dstH - 1),
          cv.Point(0, dstH - 1),
        ]);
        final matrix = cv.getPerspectiveTransform(srcVec, dstVec);
        warpedColor = cv.warpPerspective(resized, matrix, (dstW, dstH));
        warpedThresh = cv.warpPerspective(
          thresh,
          matrix,
          (dstW, dstH),
          flags: cv.INTER_NEAREST,
        );
        srcVec.dispose();
        dstVec.dispose();
        matrix.dispose();
        usedContourWarp = true;
      } else {
        final threshBytes = thresh.isContinuous
            ? thresh.data
            : Uint8List.fromList(<int>[
                for (var y = 0; y < thresh.rows; y++)
                  for (var x = 0; x < thresh.cols; x++)
                    thresh.at<int>(y, x),
              ]);
        final rectInfo = OmrGeometryService.findCanonicalInvHomography(
          w: resized.cols,
          h: resized.rows,
          binary: threshBytes,
        );
        if (rectInfo != null) {
          final srcVec = cv.VecPoint.fromList(<cv.Point>[
            for (final pt in rectInfo.srcCorners) cv.Point(pt.$1, pt.$2),
          ]);
          final dstVec = cv.VecPoint.fromList(<cv.Point>[
            cv.Point(0, 0),
            cv.Point(dstW - 1, 0),
            cv.Point(dstW - 1, dstH - 1),
            cv.Point(0, dstH - 1),
          ]);
          final matrix = cv.getPerspectiveTransform(srcVec, dstVec);
          warpedColor = cv.warpPerspective(resized, matrix, (dstW, dstH));
          warpedThresh = cv.warpPerspective(
            thresh,
            matrix,
            (dstW, dstH),
            flags: cv.INTER_NEAREST,
          );
          srcVec.dispose();
          dstVec.dispose();
          matrix.dispose();
          usedSheetRectify = true;
        } else {
          warpedColor = cv.resize(resized, (dstW, dstH));
          warpedThresh = cv.resize(
            thresh,
            (dstW, dstH),
            interpolation: cv.INTER_NEAREST,
          );
        }
      }

      final (_, cleanWarpedBytes) = cv.imencode('.jpg', warpedColor);

      LayoutConfig effectiveLayout;
      if (usedContourWarp) {
        effectiveLayout = layoutConfig;
      } else {
        final snapped = _snapSman4Layout(
          cfg: layoutConfig,
          w: dstW,
          h: dstH,
          isDarkPixel: (x, y) => warpedThresh!.at<int>(y, x) > 0,
          isRectified: usedSheetRectify,
        );
        if (layoutConfig.usesDefaultSman4AnswerBoxes) {
          final warpedBinBytes = warpedThresh.isContinuous
              ? warpedThresh.data
              : Uint8List.fromList(<int>[
                  for (var y = 0; y < dstH; y++)
                    for (var x = 0; x < dstW; x++)
                      warpedThresh.at<int>(y, x),
                ]);
          effectiveLayout = OmrGeometryService.refineBlocksWithCombFilter(
            cfg: snapped,
            answerKey: answerKey,
            binary: warpedBinBytes,
            w: dstW,
            h: dstH,
          );
        } else {
          effectiveLayout = snapped;
        }
      }
      final usedWarp = usedContourWarp || usedSheetRectify;

      final rawCells = LjkGridLayout.computeCells(
        answerKey,
        dstW,
        dstH,
        layout: effectiveLayout,
      );
      final warpedBinBytes = warpedThresh.isContinuous
          ? warpedThresh.data
          : Uint8List.fromList(<int>[
              for (var y = 0; y < dstH; y++)
                for (var x = 0; x < dstW; x++) warpedThresh.at<int>(y, x),
            ]);
      warpedGrayMat = cv.cvtColor(warpedColor, cv.COLOR_BGR2GRAY);
      final warpedGrayBytes = warpedGrayMat.isContinuous
          ? warpedGrayMat.data
          : Uint8List.fromList(<int>[
              for (var y = 0; y < dstH; y++)
                for (var x = 0; x < dstW; x++) warpedGrayMat.at<int>(y, x),
            ]);

      final cells = OmrGeometryService.alignCellsToPrintedCircles(
        cells: rawCells,
        binary: warpedBinBytes,
        w: dstW,
        h: dstH,
      );
      final fillRatiosByQuestion = _scoreAlignedCircularCells(
        cells: cells,
        binary: warpedBinBytes,
        gray: warpedGrayBytes,
        w: dstW,
        h: dstH,
      );

      final evaluation = OmrProcessorService().evaluateAnswers(
        detectedByQuestion: const <int, Set<String>>{},
        answerKey: answerKey,
        fillRatiosByQuestion: fillRatiosByQuestion,
        fillThreshold: fillThreshold,
      );

      final detailMap = <int, QuestionDetailResult>{
        for (final d in evaluation.details) d.number: d,
      };

      for (final cell in cells) {
        final detail = detailMap[cell.questionNumber];
        if (detail == null) continue;
        final cx = (cell.x + cell.width / 2.0).round();
        final cy = (cell.y + cell.height / 2.0).round();
        final radius = math.max(
          4,
          (math.min(cell.width, cell.height) * 0.48).round(),
        );
        final center = cv.Point(cx, cy);
        final isSelected = detail.detectedOptions.contains(cell.option);
        final isExpected = detail.expectedOptions.contains(cell.option);

        if (detail.status == AnswerStatus.correct && isSelected) {
          cv.circle(
            warpedColor,
            center,
            radius,
            cv.Scalar(129, 185, 16, 255),
            thickness: 2,
          );
        } else if (detail.status == AnswerStatus.needsCheck || detail.needsCheck) {
          if (isSelected || isExpected) {
            cv.circle(
              warpedColor,
              center,
              radius,
              cv.Scalar(11, 158, 245, 255),
              thickness: 2,
            );
          }
        } else if (detail.status == AnswerStatus.blank && isExpected) {
          cv.circle(
            warpedColor,
            center,
            radius,
            cv.Scalar(11, 158, 245, 255),
            thickness: 2,
          );
        } else if (detail.status != AnswerStatus.correct) {
          if (isSelected) {
            cv.circle(
              warpedColor,
              center,
              radius,
              cv.Scalar(68, 68, 239, 255),
              thickness: 2,
            );
          } else if (isExpected) {
            cv.circle(
              warpedColor,
              center,
              radius,
              cv.Scalar(129, 185, 16, 255),
              thickness: 2,
            );
          }
        }
      }

      final (_, annotatedBytes) = cv.imencode('.jpg', warpedColor);
      final warpPath = usedContourWarp
          ? warpPathPerspective
          : (usedSheetRectify ? warpPathHomography : warpPathResize);
      return OmrProcessingResult(
        evaluation: evaluation,
        annotatedImageBytes: annotatedBytes,
        cleanWarpedImageBytes: cleanWarpedBytes,
        usedPerspectiveWarp: usedWarp,
        usedOpenCv: true,
        warpPath: warpPath,
        engineFallback: false,
        effectiveLayout: effectiveLayout,
        alignedCells: cells,
      );
    } finally {
      rawMat.dispose();
      resized?.dispose();
      gray?.dispose();
      claheMat?.dispose();
      blurred?.dispose();
      thresh?.dispose();
      warpedColor?.dispose();
      warpedThresh?.dispose();
      warpedGrayMat?.dispose();
      clahe?.dispose();
    }
  }

  static List<cv.Point>? _findAnswerBoxQuadOpenCv(
    cv.Mat thresh,
    int imgW,
    int imgH,
  ) {
    final (contours, hierarchy) = cv.findContours(
      thresh,
      cv.RETR_EXTERNAL,
      cv.CHAIN_APPROX_SIMPLE,
    );
    try {
      // Only warp on full-sheet / synthetic outer borders (>=70% area),
      // so camera framing relies consistently on _snapSman4Layout anchors.
      final minArea = imgW * imgH * 0.70;
      var bestArea = 0.0;
      List<cv.Point>? bestQuad;

      for (var i = 0; i < contours.length; i++) {
        final contour = contours[i];
        final area = cv.contourArea(contour);
        if (area < minArea || area <= bestArea) continue;

        final peri = cv.arcLength(contour, true);
        final approx = cv.approxPolyDP(contour, 0.02 * peri, true);
        if (approx.length == 4) {
          final pts = <cv.Point>[
            for (var j = 0; j < 4; j++) cv.Point(approx[j].x, approx[j].y),
          ];
          final minX = pts.map((p) => p.x).reduce(math.min);
          final maxX = pts.map((p) => p.x).reduce(math.max);
          final minY = pts.map((p) => p.y).reduce(math.min);
          final maxY = pts.map((p) => p.y).reduce(math.max);
          if ((maxX - minX) >= imgW * 0.55 && (maxY - minY) >= imgH * 0.45) {
            bestArea = area;
            bestQuad = pts;
          }
        }
        approx.dispose();
      }
      return bestQuad;
    } finally {
      contours.dispose();
      hierarchy.dispose();
    }
  }

  static List<cv.Point> _orderCorners(List<cv.Point> pts) {
    final sortedBySum = List<cv.Point>.from(pts)
      ..sort((a, b) => (a.x + a.y).compareTo(b.x + b.y));
    final tl = sortedBySum.first;
    final br = sortedBySum.last;

    final remaining = pts.where((p) => p != tl && p != br).toList();
    if (remaining.length < 2) {
      return <cv.Point>[pts[0], pts[1], pts[2], pts[3]];
    }
    remaining.sort((a, b) => (a.y - a.x).compareTo(b.y - b.x));
    final tr = remaining.first;
    final bl = remaining.last;
    return <cv.Point>[tl, tr, br, bl];
  }

  static OmrProcessingResult _processWithPureDart({
    required Uint8List imageBytes,
    required PackageAnswerKey answerKey,
    required LayoutConfig layoutConfig,
    required double fillThreshold,
    bool engineFallback = false,
  }) {
    var decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      throw StateError('Failed to decode image bytes');
    }

    if (decoded.width > maxInputWidth) {
      decoded = img.copyResize(decoded, width: maxInputWidth);
    }

    final w = decoded.width;
    final h = decoded.height;

    // 2B Pencil Pipeline (frozen Part C constants): Grayscale -> Local
    // CLAHE contrast stretch -> Blur -> AdaptiveThreshold(block ~ w/20,
    // C=12). Warps/resizes to the same canonical 1000x1400 (dstW x dstH)
    // as the OpenCV path before any bubble is scored.
    final blockSize = math.max(
      adaptiveThresholdMinBlockSize,
      ((w ~/ adaptiveThresholdBlockDivisor) | 1),
    );
    final gray = extractLuminance(decoded);
    final stretched = applyLocalContrastStretchClahe(gray, w, h);
    final blurred = gaussianBlur3x3(stretched, w, h);
    final binary = adaptiveThresholdMeanInv(
      blurred,
      w,
      h,
      blockSize: blockSize,
      c: adaptiveThresholdC,
    );

    const dstW = LjkGridLayout.canonicalWidth;
    const dstH = LjkGridLayout.canonicalHeight;

    final rectResult = OmrGeometryService.rectifyLjkSheet(
      decoded: decoded,
      gray: gray,
      binary: binary,
    );

    final img.Image warpedColor;
    final Uint8List warpedGray;
    final Uint8List warpedBinary;
    final bool usedBoxCrop = rectResult.wasRectified;

    if (rectResult.wasRectified) {
      warpedColor = rectResult.image;
      warpedGray = rectResult.gray;
      warpedBinary = rectResult.binary;
    } else {
      warpedColor = img.copyResize(decoded, width: dstW, height: dstH);
      warpedGray = _resizeGrayBilinear(gray, w, h, dstW, dstH);
      warpedBinary = _resizeBinaryNearest(
        binary,
        w,
        h,
        0,
        0,
        w,
        h,
        dstW,
        dstH,
      );
    }

    final cleanWarpedBytes = Uint8List.fromList(
      img.encodeJpg(warpedColor, quality: 88),
    );

    final snappedLayout = _snapSman4Layout(
      cfg: layoutConfig,
      w: dstW,
      h: dstH,
      isDarkPixel: (x, y) => warpedBinary[y * dstW + x] > 0,
      isRectified: usedBoxCrop,
    );
    final effectiveLayout = layoutConfig.usesDefaultSman4AnswerBoxes
        ? OmrGeometryService.refineBlocksWithCombFilter(
            cfg: snappedLayout,
            answerKey: answerKey,
            binary: warpedBinary,
            w: dstW,
            h: dstH,
          )
        : snappedLayout;

    final rawCells = LjkGridLayout.computeCells(
      answerKey,
      dstW,
      dstH,
      layout: effectiveLayout,
    );
    final cells = OmrGeometryService.alignCellsToPrintedCircles(
      cells: rawCells,
      binary: warpedBinary,
      w: dstW,
      h: dstH,
    );
    final fillRatiosByQuestion = _scoreAlignedCircularCells(
      cells: cells,
      binary: warpedBinary,
      gray: warpedGray,
      w: dstW,
      h: dstH,
    );

    final evaluation = OmrProcessorService().evaluateAnswers(
      detectedByQuestion: const <int, Set<String>>{},
      answerKey: answerKey,
      fillRatiosByQuestion: fillRatiosByQuestion,
      fillThreshold: fillThreshold,
    );

    _drawAnnotationsPureDart(warpedColor, cells, evaluation.details);

    return OmrProcessingResult(
      evaluation: evaluation,
      annotatedImageBytes: Uint8List.fromList(
        img.encodeJpg(warpedColor, quality: 88),
      ),
      cleanWarpedImageBytes: cleanWarpedBytes,
      usedPerspectiveWarp: usedBoxCrop,
      usedOpenCv: false,
      warpPath: warpPathPureDart,
      engineFallback: engineFallback,
      effectiveLayout: effectiveLayout,
      alignedCells: cells,
    );
  }

  /// Evaluates each aligned bubble cell inside its inner circular core (`r <= 0.60 * R`,
  /// avoiding printed outer circle rims) against its own immediate outer paper annulus (`localBg`),
  /// blending binary ink with median + 75th-percentile core darkness so shadows and hollow printed
  /// letters ('A'..'F') do not produce false positives.
  static Map<int, Map<String, double>> _scoreAlignedCircularCells({
    required List<LjkBubbleCell> cells,
    required Uint8List binary,
    required Uint8List gray,
    required int w,
    required int h,
  }) {
    final fillRatiosByQuestion = <int, Map<String, double>>{};
    final bsGlareMeta = <int, Map<String, ({int ex75, int ex95, int p95})>>{};

    for (final cell in cells) {
      final cx = cell.x + cell.width / 2.0;
      final cy = cell.y + cell.height / 2.0;
      final rCell = math.min(cell.width, cell.height) / 2.0;
      final rCore = math.max(3, (rCell * 0.62).round());
      final rCore2 = rCore * rCore;
      final rOutLo = (rCell + 1.0).round();
      final rOutHi = (rCell + 3.0).round();
      final rOutLo2 = rOutLo * rOutLo;
      final rOutHi2 = rOutHi * rOutHi;

      // Sample immediate paper annulus around this specific bubble to eliminate room shadow gradients.
      final bgVals = <int>[];
      for (var dy = -rOutHi; dy <= rOutHi; dy += 2) {
        final py = (cy + dy).round();
        if (py < 0 || py >= h) continue;
        final off = py * w;
        for (var dx = -rOutHi; dx <= rOutHi; dx += 2) {
          final d2 = dx * dx + dy * dy;
          if (d2 < rOutLo2 || d2 > rOutHi2) continue;
          final px = (cx + dx).round();
          if (px < 0 || px >= w) continue;
          bgVals.add(gray[off + px]);
        }
      }
      bgVals.sort();
      final localBg = bgVals.isEmpty
          ? 145
          : math.max(90, bgVals[(bgVals.length * 0.85).floor()]);

      // Sample interior circular core (excluding printed outer ring).
      var total = 0;
      var binHits = 0;
      final coreVals = <int>[];
      for (var dy = -rCore; dy <= rCore; dy++) {
        final py = (cy + dy).round();
        if (py < 0 || py >= h) continue;
        final off = py * w;
        for (var dx = -rCore; dx <= rCore; dx++) {
          if (dx * dx + dy * dy > rCore2) continue;
          final px = (cx + dx).round();
          if (px < 0 || px >= w) continue;
          total++;
          if (binary[off + px] > 0) binHits++;
          coreVals.add(gray[off + px]);
        }
      }

      if (total == 0) {
        fillRatiosByQuestion.putIfAbsent(
          cell.questionNumber,
          () => <String, double>{},
        )[cell.option] = 0.0;
        continue;
      }

      coreVals.sort();
      final bCore = binHits / total;
      final p50 = coreVals[coreVals.length ~/ 2];
      final p75 = coreVals[(coreVals.length * 0.75).floor()];
      final p95 = coreVals[(coreVals.length * 0.95).floor()];

      final medDrop = (localBg - p50).toDouble();
      final q75Drop = (localBg - p75).toDouble();
      final ex75 = p75 - localBg;
      final ex95 = p95 - localBg;

      final medNorm = ((medDrop - 4.0) / 40.0).clamp(0.0, 1.0);
      final q75Norm = ((q75Drop - 3.0) / 28.0).clamp(0.0, 1.0);
      final blended = 0.28 * bCore + 0.36 * medNorm + 0.36 * q75Norm;

      // Specular metallic glare recovery:
      // Requires BOTH p75 and p95 to exceed local matte paper significantly,
      // which eliminates paper-speckle false positives on blank bubbles (max ex75 <= 6).
      final glareScore = (ex75 >= 9 && ex95 >= 24)
          ? ((ex75 - 4.0) / 14.0).clamp(0.0, 0.72)
          : 0.0;

      final score = math.max(blended, glareScore).clamp(0.0, 1.0);
      fillRatiosByQuestion.putIfAbsent(
        cell.questionNumber,
        () => <String, double>{},
      )[cell.option] = score;
      if (cell.option == 'B' || cell.option == 'S') {
        bsGlareMeta.putIfAbsent(
          cell.questionNumber,
          () => <String, ({int ex75, int ex95, int p95})>{},
        )[cell.option] = (ex75: ex75, ex95: ex95, p95: p95);
      }
    }

    // Paired 2-option Benar/Salah glare check for milder specular reflection on shiny 2B lead
    // when one option sparkles noticeably brighter than its matte blank sibling.
    for (final entry in bsGlareMeta.entries) {
      final qNum = entry.key;
      final bMeta = entry.value['B'];
      final sMeta = entry.value['S'];
      final qScores = fillRatiosByQuestion[qNum];
      if (bMeta == null || sMeta == null || qScores == null) continue;
      if ((bMeta.ex95 >= 14 && bMeta.ex75 >= 0 && (bMeta.p95 - sMeta.p95) >= 10) &&
          (qScores['S'] ?? 0) < 0.32) {
        qScores['B'] = math.max(qScores['B'] ?? 0, 0.46);
      } else if ((sMeta.ex95 >= 14 &&
              sMeta.ex75 >= 0 &&
              (sMeta.p95 - bMeta.p95) >= 10) &&
          (qScores['B'] ?? 0) < 0.32) {
        qScores['S'] = math.max(qScores['S'] ?? 0, 0.46);
      }
    }

    return fillRatiosByQuestion;
  }

  static Uint8List extractLuminance(img.Image image) {
    final w = image.width;
    final h = image.height;
    final gray = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final p = image.getPixel(x, y);
        gray[y * w + x] =
            img.getLuminanceRgb(p.r, p.g, p.b).round().clamp(0, 255);
      }
    }
    return gray;
  }

  /// Tile-based local contrast stretching (CLAHE-style) to separate shiny/light 2B pencil graphite from paper.
  static Uint8List applyLocalContrastStretchClahe(
    Uint8List gray,
    int w,
    int h, {
    int tilesX = claheTileGridSize,
    int tilesY = claheTileGridSize,
  }) {
    final out = Uint8List(gray.length);
    final tileW = math.max(1, (w / tilesX).ceil());
    final tileH = math.max(1, (h / tilesY).ceil());

    final tileMin = List<int>.filled(tilesX * tilesY, 255);
    final tileMax = List<int>.filled(tilesX * tilesY, 0);

    for (var ty = 0; ty < tilesY; ty++) {
      final yStart = ty * tileH;
      final yEnd = math.min(h, yStart + tileH);
      for (var tx = 0; tx < tilesX; tx++) {
        final xStart = tx * tileW;
        final xEnd = math.min(w, xStart + tileW);
        var minV = 255;
        var maxV = 0;
        for (var y = yStart; y < yEnd; y++) {
          final off = y * w;
          for (var x = xStart; x < xEnd; x++) {
            final v = gray[off + x];
            if (v < minV) minV = v;
            if (v > maxV) maxV = v;
          }
        }
        final idx = ty * tilesX + tx;
        tileMin[idx] = minV;
        tileMax[idx] = maxV;
      }
    }

    for (var y = 0; y < h; y++) {
      final ty = (y ~/ tileH).clamp(0, tilesY - 1);
      final off = y * w;
      for (var x = 0; x < w; x++) {
        final tx = (x ~/ tileW).clamp(0, tilesX - 1);
        final idx = ty * tilesX + tx;
        final minV = tileMin[idx];
        final maxV = tileMax[idx];
        final rawSpan = maxV - minV;
        if (rawSpan < 18) {
          out[off + x] = gray[off + x];
        } else {
          // Contrast-limited slope (CLAHE): prevent empty tiles from over-stretching printed letters
          final limitedSpan = math.max(100, rawSpan);
          final stretched = ((gray[off + x] - minV) * 255) ~/ limitedSpan;
          out[off + x] = ((gray[off + x] + stretched) ~/ 2).clamp(0, 255);
        }
      }
    }
    return out;
  }

  static void _drawCircleRing(
    img.Image canvas, {
    required int cx,
    required int cy,
    required int radius,
    required img.Color color,
  }) {
    img.drawCircle(
      canvas,
      x: cx,
      y: cy,
      radius: radius,
      color: color,
      antialias: true,
    );
    if (radius > 4) {
      img.drawCircle(
        canvas,
        x: cx,
        y: cy,
        radius: radius - 1,
        color: color,
        antialias: true,
      );
    }
  }

  static void _drawAnnotationsPureDart(
    img.Image canvas,
    List<LjkBubbleCell> cells,
    List<QuestionDetailResult> details,
  ) {
    final detailMap = <int, QuestionDetailResult>{
      for (final d in details) d.number: d,
    };

    for (final cell in cells) {
      final detail = detailMap[cell.questionNumber];
      if (detail == null) continue;
      final cx = (cell.x + cell.width / 2.0).round();
      final cy = (cell.y + cell.height / 2.0).round();
      final radius = math.max(
        4,
        (math.min(cell.width, cell.height) * 0.48).round(),
      );
      final isSelected = detail.detectedOptions.contains(cell.option);
      final isExpected = detail.expectedOptions.contains(cell.option);

      if (detail.status == AnswerStatus.correct && isSelected) {
        _drawCircleRing(
          canvas,
          cx: cx,
          cy: cy,
          radius: radius,
          color: img.ColorRgb8(16, 185, 129),
        );
      } else if (detail.status == AnswerStatus.needsCheck || detail.needsCheck) {
        if (isSelected || isExpected) {
          _drawCircleRing(
            canvas,
            cx: cx,
            cy: cy,
            radius: radius,
            color: img.ColorRgb8(245, 158, 11),
          );
        }
      } else if (detail.status == AnswerStatus.blank && isExpected) {
        _drawCircleRing(
          canvas,
          cx: cx,
          cy: cy,
          radius: radius,
          color: img.ColorRgb8(245, 158, 11),
        );
      } else if (detail.status != AnswerStatus.correct) {
        if (isSelected) {
          _drawCircleRing(
            canvas,
            cx: cx,
            cy: cy,
            radius: radius,
            color: img.ColorRgb8(239, 68, 68),
          );
        } else if (isExpected) {
          _drawCircleRing(
            canvas,
            cx: cx,
            cy: cy,
            radius: radius,
            color: img.ColorRgb8(16, 185, 129),
          );
        }
      }
    }
  }

  static Uint8List gaussianBlur3x3(Uint8List src, int w, int h) {
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final ym = math.max(0, y - 1);
      final yp = math.min(h - 1, y + 1);
      for (var x = 0; x < w; x++) {
        final xm = math.max(0, x - 1);
        final xp = math.min(w - 1, x + 1);
        final sum =
            src[ym * w + xm] +
            src[ym * w + x] * 2 +
            src[ym * w + xp] +
            src[y * w + xm] * 2 +
            src[y * w + x] * 4 +
            src[y * w + xp] * 2 +
            src[yp * w + xm] +
            src[yp * w + x] * 2 +
            src[yp * w + xp];
        out[y * w + x] = (sum >> 4).clamp(0, 255);
      }
    }
    return out;
  }

  static Uint8List adaptiveThresholdMeanInv(
    Uint8List gray,
    int w,
    int h, {
    int blockSize = adaptiveThresholdBlockSize,
    int c = adaptiveThresholdC,
  }) {
    final integral = Int32List((w + 1) * (h + 1));
    for (var y = 1; y <= h; y++) {
      var rowSum = 0;
      for (var x = 1; x <= w; x++) {
        rowSum += gray[(y - 1) * w + (x - 1)];
        integral[y * (w + 1) + x] = integral[(y - 1) * (w + 1) + x] + rowSum;
      }
    }

    final radius = blockSize ~/ 2;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final y1 = math.max(0, y - radius);
      final y2 = math.min(h - 1, y + radius);
      for (var x = 0; x < w; x++) {
        final x1 = math.max(0, x - radius);
        final x2 = math.min(w - 1, x + radius);
        final count = (x2 - x1 + 1) * (y2 - y1 + 1);
        final sum =
            integral[(y2 + 1) * (w + 1) + (x2 + 1)] -
            integral[y1 * (w + 1) + (x2 + 1)] -
            integral[(y2 + 1) * (w + 1) + x1] +
            integral[y1 * (w + 1) + x1];
        final mean = sum / count;
        out[y * w + x] = gray[y * w + x] < (mean - c) ? 255 : 0;
      }
    }
    return out;
  }

  static Uint8List _resizeGrayBilinear(
    Uint8List src,
    int srcW,
    int srcH,
    int dstW,
    int dstH,
  ) {
    final out = Uint8List(dstW * dstH);
    for (var y = 0; y < dstH; y++) {
      final sy = ((y * srcH) / dstH).clamp(0.0, srcH - 1.001);
      final iy = sy.floor();
      final fy = sy - iy;
      final rowOff = y * dstW;
      final sOff = iy * srcW;
      for (var x = 0; x < dstW; x++) {
        final sx = ((x * srcW) / dstW).clamp(0.0, srcW - 1.001);
        final ix = sx.floor();
        final fx = sx - ix;
        final v = src[sOff + ix] * (1 - fx) * (1 - fy) +
            src[sOff + ix + 1] * fx * (1 - fy) +
            src[sOff + srcW + ix] * (1 - fx) * fy +
            src[sOff + srcW + ix + 1] * fx * fy;
        out[rowOff + x] = v.round().clamp(0, 255);
      }
    }
    return out;
  }

  static Uint8List _resizeBinaryNearest(
    Uint8List src,
    int srcW,
    int srcH,
    int cropX,
    int cropY,
    int cropW,
    int cropH,
    int dstW,
    int dstH,
  ) {
    final out = Uint8List(dstW * dstH);
    for (var y = 0; y < dstH; y++) {
      final sy = (cropY + (y * cropH) ~/ dstH).clamp(0, srcH - 1);
      for (var x = 0; x < dstW; x++) {
        final sx = (cropX + (x * cropW) ~/ dstW).clamp(0, srcW - 1);
        out[y * dstW + x] = src[sy * srcW + sx];
      }
    }
    return out;
  }
}
