import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/answer_key_model.dart';
import '../models/layout_config_model.dart';
import 'omr_processor_service.dart';

/// Result of automatic full-sheet orientation detection + 4-point perspective rectification.
///
/// Part C: [warpPath] records how this result reached canonical
/// coordinates ('homography' when rectified, 'resize' when the sheet was
/// only resized to canonical size). Labels are defined in
/// [OmrProcessorService] so every engine reports the same vocabulary.
class RectifiedSheetResult {
  const RectifiedSheetResult({
    required this.image,
    required this.gray,
    required this.binary,
    required this.wasRectified,
    required this.detectedSkewDegrees,
    this.warpPath = OmrProcessorService.warpPathResize,
  });

  final img.Image image;
  final Uint8List gray;
  final Uint8List binary;
  final bool wasRectified;
  final double detectedSkewDegrees;
  final String warpPath;
}

/// Computer-vision geometry engine for real handheld LJK photos:
/// 1) Global orientation estimation via Radon-style projection variance (-25°..+25°)
/// 2) Strip-tracked printed SMAN 4 Padang divider line fitting (H_mid, H_uraian, V_bsLeft, V_sepX, ...)
/// 3) Overdetermined 4-point/multi-point Perspective Homography warp to upright canonical (1000x1400)
/// 4) Stage-2 Self-Locking 2D Periodic Comb-Filter alignment onto actual printed bubble rings.
///
/// Part C: every warp path in this service targets the same canonical size
/// ([canonicalW] x [canonicalH], 1000x1400) — see [rectifyLjkSheet] and
/// the warp-path labels in [OmrProcessorService]. Binarisation here uses
/// the frozen [OmrProcessorService] adaptive-threshold constants, never
/// ad-hoc literals, so the Pure Dart geometry matches the OpenCV path.
class OmrGeometryService {
  static const int canonicalW = LjkGridLayout.canonicalWidth;
  static const int canonicalH = LjkGridLayout.canonicalHeight;

  // Canonical reference positions matching SMAN 4 Padang LJK LayoutConfig.defaults().
  static const double canonMidY = 0.408;
  static const double canonUraianY = 0.632;
  static const double canonPgTitleY = 0.218;
  static const double canonBsLeftX = 0.405;
  static const double canonSepX = 0.623;

  /// Finds the 8-DOF inverse homography mapping canonical `(1000x1400)` coordinates
  /// back into the input image of size `(w, h)`, plus the 4 canonical corners mapped
  /// into `(w, h)` so OpenCV (`cv.getPerspectiveTransform`) or Pure Dart can warp directly.
  static ({
    List<double> invH,
    List<(int x, int y)> srcCorners,
    double skewDegrees,
  })? findCanonicalInvHomography({
    required int w,
    required int h,
    required Uint8List binary,
  }) {
    if (w < 160 || h < 200) return null;

    final thetaRad = _estimateDominantAngleRad(binary, w, h);
    final thetaDeg = thetaRad * 180.0 / math.pi;

    // Build compact deskewed binary map once if angle != 0 (avoids cos/sin inside inner loops).
    final cx = w / 2.0;
    final cy = h / 2.0;
    final cosT = math.cos(thetaRad);
    final sinT = math.sin(thetaRad);

    final Uint8List rotBin;
    if (thetaRad.abs() < 1e-4) {
      rotBin = binary;
    } else {
      rotBin = Uint8List(w * h);
      for (var v = 0; v < h; v++) {
        final dy = v - cy;
        final offV = v * w;
        final baseX = cx - dy * sinT;
        final baseY = cy + dy * cosT;
        for (var u = 0; u < w; u++) {
          final dx = u - cx;
          final sx = (baseX + dx * cosT).round();
          final sy = (baseY + dx * sinT).round();
          if (sx >= 0 && sx < w && sy >= 0 && sy < h) {
            rotBin[offV + u] = binary[sy * w + sx];
          }
        }
      }
    }

    bool isRotatedInk(int u, int v) {
      if (u < 0 || u >= w || v < 0 || v >= h) return false;
      return rotBin[v * w + u] > 0;
    }

    (double, double) uvToSrc(double u, double v) {
      final dx = u - cx;
      final dy = v - cy;
      return (cx + dx * cosT - dy * sinT, cy + dx * sinT + dy * cosT);
    }

    final signature = _findSman4SignatureInUv(
      w: w,
      h: h,
      isInk: isRotatedInk,
    );
    if (signature == null) return null;

    final stepRadiusH = math.max(10, (h * 0.012).round());
    final uTrackStart =
        (signature.bsLeftU - 0.85 * signature.spanU).clamp(w * 0.05, w * 0.35);
    final uTrackEnd =
        (signature.sepU + 0.85 * signature.spanU).clamp(w * 0.65, w * 0.95);
    var midLine = _trackHorizontalLine(
      seedV: signature.midV,
      uStart: uTrackStart,
      uEnd: uTrackEnd,
      searchRadius: stepRadiusH,
      w: w,
      h: h,
      isInk: isRotatedInk,
      preferUpperRule: true,
    );
    var uraianLine = _trackHorizontalLine(
      seedV: signature.uraianV,
      uStart: uTrackStart,
      uEnd: uTrackEnd,
      searchRadius: stepRadiusH,
      w: w,
      h: h,
      isInk: isRotatedInk,
      preferLowerRule: true,
    );

    final lowerTopV = signature.midV + 0.10 * signature.spanV;
    final lowerBotV = signature.uraianV - 0.08 * signature.spanV;

    final bsLeftLine = _trackVerticalLine(
      seedU: signature.bsLeftU,
      vStart: lowerTopV,
      vEnd: lowerBotV,
      searchRadius: math.max(9, (w * 0.016).round()),
      isInk: isRotatedInk,
      preferRightmostCluster: true,
    );
    var sepLine = _trackVerticalLine(
      seedU: signature.sepU,
      vStart: lowerTopV,
      vEnd: lowerBotV,
      searchRadius: math.max(9, (w * 0.016).round()),
      isInk: isRotatedInk,
      preferRightmostCluster: true,
      expectedK: bsLeftLine?.k,
      kRadius: 0.065,
    );

    if (midLine == null ||
        uraianLine == null ||
        bsLeftLine == null ||
        sepLine == null) {
      return null;
    }

    // Also guard sepLine slope against extreme bubble-drift divergence vs bsLeftLine.
    if ((sepLine.k - bsLeftLine.k).abs() > 0.055) {
      final constrainedSep = _trackVerticalLine(
        seedU: signature.sepU,
        vStart: lowerTopV,
        vEnd: lowerBotV,
        searchRadius: math.max(8, (w * 0.014).round()),
        isInk: isRotatedInk,
        preferRightmostCluster: true,
        expectedK: bsLeftLine.k,
        kRadius: 0.040,
      );
      if (constrainedSep != null) {
        sepLine = constrainedSep;
      }
    }

    _LinearLineY? resolvePgTitleLine() {
      final estPgTitleV = signature.midV - 0.835 * signature.spanV;
      if (estPgTitleV <= h * 0.06) return null;
      final candLine = _trackHorizontalLine(
        seedV: estPgTitleV,
        uStart: (signature.bsLeftU - 0.70 * signature.spanU)
            .clamp(w * 0.06, w * 0.35),
        uEnd: (signature.sepU + 0.70 * signature.spanU)
            .clamp(w * 0.65, w * 0.94),
        searchRadius: math.max(16, (signature.spanV * 0.070).round()),
        w: w,
        h: h,
        isInk: isRotatedInk,
        expectedSlope: midLine!.m,
        slopeRadius: 0.032,
        minSweepDensity: 0.60,
        pickPgOuterTop: true,
      );
      if (candLine != null && (candLine.m - midLine.m).abs() <= 0.035) {
        return candLine;
      }
      return null;
    }

    var pgTitleLine = resolvePgTitleLine();

    // Horizontal slope consensus check across pgTitleLine, midLine, uraianLine:
    // If one border jumped slightly under keystone/curl while the other two agree,
    // re-lock it tightly around the consensus slope.
    if (pgTitleLine != null && (midLine.m - uraianLine.m).abs() > 0.016) {
      if ((pgTitleLine.m - uraianLine.m).abs() <= 0.018) {
        final refitMid = _trackHorizontalLine(
          seedV: signature.midV,
          uStart: uTrackStart,
          uEnd: uTrackEnd,
          searchRadius: stepRadiusH,
          w: w,
          h: h,
          isInk: isRotatedInk,
          expectedSlope: (pgTitleLine.m + uraianLine.m) * 0.5,
          slopeRadius: 0.014,
          preferUpperRule: true,
        );
        if (refitMid != null) midLine = refitMid;
      } else if ((pgTitleLine.m - midLine.m).abs() <= 0.018) {
        final targetUraM = midLine.m + (midLine.m - pgTitleLine.m);
        final refitUra = _trackHorizontalLine(
          seedV: signature.uraianV,
          uStart: uTrackStart,
          uEnd: uTrackEnd,
          searchRadius: stepRadiusH,
          w: w,
          h: h,
          isInk: isRotatedInk,
          expectedSlope: targetUraM,
          slopeRadius: 0.018,
          preferLowerRule: true,
        );
        if (refitUra != null) uraianLine = refitUra;
      }
    } else if (pgTitleLine == null && (midLine.m - uraianLine.m).abs() > 0.028) {
      final refitUra = _trackHorizontalLine(
        seedV: signature.uraianV,
        uStart: uTrackStart,
        uEnd: uTrackEnd,
        searchRadius: stepRadiusH,
        w: w,
        h: h,
        isInk: isRotatedInk,
        expectedSlope: midLine.m,
        slopeRadius: 0.022,
        preferLowerRule: true,
      );
      if (refitUra != null) uraianLine = refitUra;
    }

    // Re-fit pgTitleLine against consensus midLine if midLine changed above.
    pgTitleLine ??= resolvePgTitleLine();

    final srcPts = <(double, double)>[];
    final dstPts = <(double, double)>[];

    void addIntersection(
      _LinearLineY hLine,
      _LinearLineX vLine,
      double canonXFrac,
      double canonYFrac,
    ) {
      final ptUv = _intersectHV(hLine, vLine);
      if (ptUv == null) return;
      srcPts.add(uvToSrc(ptUv.$1, ptUv.$2));
      dstPts.add((canonXFrac * canonicalW, canonYFrac * canonicalH));
    }

    addIntersection(midLine, bsLeftLine, canonBsLeftX, canonMidY);
    addIntersection(midLine, sepLine, canonSepX, canonMidY);
    addIntersection(uraianLine, sepLine, canonSepX, canonUraianY);
    addIntersection(uraianLine, bsLeftLine, canonBsLeftX, canonUraianY);
    if (pgTitleLine != null) {
      addIntersection(pgTitleLine, bsLeftLine, canonBsLeftX, canonPgTitleY);
      addIntersection(pgTitleLine, sepLine, canonSepX, canonPgTitleY);
    }

    final dkDx = (sepLine.k - bsLeftLine.k) / (canonSepX - canonBsLeftX);
    final estLeftWallU = signature.bsLeftU - 1.399 * signature.spanU;
    if (estLeftWallU > w * 0.02) {
      final expectedLeftK =
          (bsLeftLine.k + dkDx * (0.100 - canonBsLeftX)).clamp(-0.15, 0.15);
      final leftWall = _trackVerticalLine(
        seedU: estLeftWallU,
        vStart: lowerTopV,
        vEnd: lowerBotV,
        searchRadius: (w * 0.055).round().clamp(12, 50),
        isInk: isRotatedInk,
        preferRightmostCluster: false,
        expectedK: expectedLeftK,
        kRadius: 0.045,
        minSweepDensity: 0.60,
      );
      if (leftWall != null && (leftWall.k - expectedLeftK).abs() <= 0.042) {
        addIntersection(midLine, leftWall, 0.100, canonMidY);
        addIntersection(uraianLine, leftWall, 0.100, canonUraianY);
      }
    }

    final estRightWallU = signature.sepU + 1.335 * signature.spanU;
    if (estRightWallU < w * 0.98) {
      final expectedRightK =
          (sepLine.k + dkDx * (0.914 - canonSepX)).clamp(-0.15, 0.15);
      final rightWall = _trackVerticalLine(
        seedU: estRightWallU,
        vStart: lowerTopV,
        vEnd: lowerBotV,
        searchRadius: (w * 0.055).round().clamp(12, 50),
        isInk: isRotatedInk,
        preferRightmostCluster: false,
        expectedK: expectedRightK,
        kRadius: 0.045,
        minSweepDensity: 0.60,
      );
      if (rightWall != null && (rightWall.k - expectedRightK).abs() <= 0.042) {
        addIntersection(midLine, rightWall, 0.914, canonMidY);
        addIntersection(uraianLine, rightWall, 0.914, canonUraianY);
      }
    }

    if (srcPts.length < 4) return null;

    final invH = solveHomography(dstPts, srcPts);
    if (invH == null) return null;

    final tl = _applyHomography(invH, 0, 0);
    final tr = _applyHomography(invH, canonicalW - 1.0, 0);
    final br = _applyHomography(invH, canonicalW - 1.0, canonicalH - 1.0);
    final bl = _applyHomography(invH, 0, canonicalH - 1.0);
    final spanDiag = math.sqrt(
      (br.$1 - tl.$1) * (br.$1 - tl.$1) + (br.$2 - tl.$2) * (br.$2 - tl.$2),
    );
    final antiDiag = math.sqrt(
      (bl.$1 - tr.$1) * (bl.$1 - tr.$1) + (bl.$2 - tr.$2) * (bl.$2 - tr.$2),
    );
    if (spanDiag < w * 0.40 || antiDiag < w * 0.40) return null;

    return (
      invH: invH,
      srcCorners: <(int, int)>[
        (tl.$1.round(), tl.$2.round()),
        (tr.$1.round(), tr.$2.round()),
        (br.$1.round(), br.$2.round()),
        (bl.$1.round(), bl.$2.round()),
      ],
      skewDegrees: thetaDeg,
    );
  }

  /// Attempts full-sheet deskew & perspective rectification on arbitrary camera angles.
  /// Returns the unwarped inputs unchanged when no SMAN 4 Padang table structure is present
  /// (e.g. blank sheets or synthetic unit-test sheets that already use outer border boxes).
  static RectifiedSheetResult rectifyLjkSheet({
    required img.Image decoded,
    required Uint8List gray,
    required Uint8List binary,
  }) {
    final res = findCanonicalInvHomography(
      w: decoded.width,
      h: decoded.height,
      binary: binary,
    );
    if (res == null) {
      return RectifiedSheetResult(
        image: decoded,
        gray: gray,
        binary: binary,
        wasRectified: false,
        detectedSkewDegrees: 0.0,
        warpPath: OmrProcessorService.warpPathResize,
      );
    }

    final warpedImg =
        _warpImageHomography(decoded, res.invH, canonicalW, canonicalH);
    final warpedGray = _warpGrayBilinear(
      gray,
      decoded.width,
      decoded.height,
      res.invH,
      canonicalW,
      canonicalH,
    );
    final warpedBinary = _warpBinaryNearest(
      binary,
      decoded.width,
      decoded.height,
      res.invH,
      canonicalW,
      canonicalH,
    );

    return RectifiedSheetResult(
      image: warpedImg,
      gray: warpedGray,
      binary: warpedBinary,
      wasRectified: true,
      detectedSkewDegrees: res.skewDegrees,
      warpPath: OmrProcessorService.warpPathHomography,
    );
  }

  /// Fast image-bytes wrapper for [rectifyLjkSheet], used before Mode A OCR / Mode B OMR
  /// so `Nama`, `Kelas`, and `PAKET A/B` crops also work accurately on tilted/angled photos.
  static Uint8List rectifySheetBytesIfDetected(Uint8List imageBytes) {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) return imageBytes;

    final resized = decoded.width > OmrProcessorService.maxInputWidth
        ? img.copyResize(decoded, width: OmrProcessorService.maxInputWidth)
        : decoded;
    final w = resized.width;
    final h = resized.height;
    final gray = OmrProcessorService.extractLuminance(resized);
    final clahe = OmrProcessorService.applyLocalContrastStretchClahe(gray, w, h);
    final blurred = OmrProcessorService.gaussianBlur3x3(clahe, w, h);
    final binary = OmrProcessorService.adaptiveThresholdMeanInv(
      blurred,
      w,
      h,
      blockSize: math.max(
        OmrProcessorService.adaptiveThresholdMinBlockSize,
        ((w ~/ OmrProcessorService.adaptiveThresholdBlockDivisor) | 1),
      ),
      c: OmrProcessorService.adaptiveThresholdC,
    );

    final rect = rectifyLjkSheet(
      decoded: resized,
      gray: gray,
      binary: binary,
    );
    if (!rect.wasRectified) return imageBytes;
    return Uint8List.fromList(img.encodeJpg(rect.image, quality: 92));
  }

  static Int32List _buildIntegral(Uint8List binary, int w, int h) {
    final integral = Int32List((w + 1) * (h + 1));
    for (var y = 1; y <= h; y++) {
      var rowSum = 0;
      final srcOff = (y - 1) * w;
      final dstOff = y * (w + 1);
      final prevOff = (y - 1) * (w + 1);
      for (var x = 1; x <= w; x++) {
        rowSum += binary[srcOff + (x - 1)] > 0 ? 1 : 0;
        integral[dstOff + x] = integral[prevOff + x] + rowSum;
      }
    }
    return integral;
  }

  static int _rectInk(Int32List integral, int w, int h, int x1, int y1, int x2, int y2) {
    final cx1 = x1.clamp(0, w - 1);
    final cy1 = y1.clamp(0, h - 1);
    final cx2 = x2.clamp(cx1 + 1, w);
    final cy2 = y2.clamp(cy1 + 1, h);
    return integral[cy2 * (w + 1) + cx2] -
        integral[cy1 * (w + 1) + cx2] -
        integral[cy2 * (w + 1) + cx1] +
        integral[cy1 * (w + 1) + cx1];
  }

  /// Stage-3 Exact Printed-Circle Lattice Aligner:
  /// Splits [cells] into grid blocks (`PG Col 1/2/3`, `PGK`, `B/S`, `Menjodohkan`),
  /// detects the true printed circle column/row centers via a Ring-vs-Halo matched filter,
  /// fits a linear 2D lattice `(x0 + c*pitchX, y0 + r*pitchY)` per block, and emits compact
  /// square bounding boxes fitted flush to the printed bubble diameter.
  static List<LjkBubbleCell> alignCellsToPrintedCircles({
    required List<LjkBubbleCell> cells,
    required Uint8List binary,
    required int w,
    required int h,
  }) {
    if (cells.isEmpty || w < 200 || h < 200) return cells;

    final integral = _buildIntegral(binary, w, h);

    // Partition into contiguous rectangular blocks preserving cell order.
    final blocks = <List<LjkBubbleCell>>[];
    var currentBlock = <LjkBubbleCell>[];
    var prevType = cells.first.questionType;
    var prevQTop = cells.first.y;
    var prevQNum = cells.first.questionNumber;

    for (final cell in cells) {
      final startsNewPgCol = cell.questionType == QuestionType.pgBiasa &&
          cell.questionNumber != prevQNum &&
          cell.y < prevQTop - 10;
      if (cell.questionType != prevType || startsNewPgCol) {
        if (currentBlock.isNotEmpty) blocks.add(currentBlock);
        currentBlock = <LjkBubbleCell>[];
      }
      currentBlock.add(cell);
      prevType = cell.questionType;
      if (cell.questionNumber != prevQNum) {
        prevQTop = cell.y;
        prevQNum = cell.questionNumber;
      }
    }
    if (currentBlock.isNotEmpty) blocks.add(currentBlock);

    double rectDensity(int x1, int y1, int x2, int y2) {
      final cx1 = x1.clamp(0, w - 1);
      final cy1 = y1.clamp(0, h - 1);
      final cx2 = x2.clamp(cx1 + 1, w);
      final cy2 = y2.clamp(cy1 + 1, h);
      final area = (cx2 - cx1) * (cy2 - cy1);
      if (area <= 0) return 0.0;
      return _rectInk(integral, w, h, cx1, cy1, cx2, cy2) / area;
    }

    (double intercept, double slope) fitOls(List<double> ys) {
      final n = ys.length;
      if (n <= 1) return (ys.isEmpty ? 0.0 : ys.first, 0.0);
      final mx = (n - 1) / 2.0;
      var my = 0.0;
      for (final y in ys) {
        my += y;
      }
      my /= n;
      var num = 0.0;
      var den = 0.0;
      for (var i = 0; i < n; i++) {
        final dx = i - mx;
        num += dx * (ys[i] - my);
        den += dx * dx;
      }
      final slope = den > 1e-6 ? num / den : 0.0;
      final intercept = my - slope * mx;
      return (intercept, slope);
    }

    final aligned = <LjkBubbleCell>[];

    for (final block in blocks) {
      final qOrder = <int>[];
      final optOrder = <String>[];
      for (final c in block) {
        if (!qOrder.contains(c.questionNumber)) qOrder.add(c.questionNumber);
        if (!optOrder.contains(c.option)) optOrder.add(c.option);
      }
      final rows = qOrder.length;
      final cols = optOrder.length;
      if (rows == 0 || cols == 0) {
        aligned.addAll(block);
        continue;
      }

      final qIndexMap = <int, int>{
        for (var r = 0; r < rows; r++) qOrder[r]: r,
      };
      final optIndexMap = <String, int>{
        for (var c = 0; c < cols; c++) optOrder[c]: c,
      };

      final coarseColX = List<double>.filled(cols, 0.0);
      final colCounts = List<int>.filled(cols, 0);
      final coarseRowY = List<double>.filled(rows, 0.0);
      final rowCounts = List<int>.filled(rows, 0);

      for (final cell in block) {
        final r = qIndexMap[cell.questionNumber]!;
        final c = optIndexMap[cell.option]!;
        coarseColX[c] += cell.x + cell.width / 2.0;
        colCounts[c]++;
        coarseRowY[r] += cell.y + cell.height / 2.0;
        rowCounts[r]++;
      }
      for (var c = 0; c < cols; c++) {
        coarseColX[c] /= math.max(1, colCounts[c]);
      }
      for (var r = 0; r < rows; r++) {
        coarseRowY[r] /= math.max(1, rowCounts[r]);
      }

      final coarsePitchX = cols > 1
          ? (coarseColX.last - coarseColX.first) / (cols - 1)
          : block.first.width.toDouble();
      final coarsePitchY = rows > 1
          ? (coarseRowY.last - coarseRowY.first) / (rows - 1)
          : block.first.height.toDouble();

      // Printed bubble radius (~8..9px in 1000x1400 canonical coordinates).
      final halfR = math
          .max(4, (math.min(coarsePitchX, coarsePitchY) * 0.41).round())
          .clamp(4, 11);

      // Step 1: Refine each column X via Ring-vs-Halo filter summed over all rows.
      final refinedCols = List<double>.from(coarseColX);
      for (var c = 0; c < cols; c++) {
        final cx0 = coarseColX[c];
        double evalColX(int dx) {
          final cx = (cx0 + dx).round();
          var scoreSum = 0.0;
          for (var r = 0; r < rows; r++) {
            final cy = coarseRowY[r].round();
            final inside = rectDensity(
              cx - halfR,
              cy - halfR,
              cx + halfR + 1,
              cy + halfR + 1,
            );
            final leftHalo = rectDensity(
              cx - halfR - 4,
              cy - halfR + 2,
              cx - halfR - 1,
              cy + halfR - 1,
            );
            final rightHalo = rectDensity(
              cx + halfR + 2,
              cy - halfR + 2,
              cx + halfR + 5,
              cy + halfR - 1,
            );
            scoreSum += inside - 0.85 * ((leftHalo + rightHalo) * 0.5);
          }
          return scoreSum / rows;
        }

        final baseScore = evalColX(0);
        var bestScore = baseScore;
        var bestDx = 0;
        for (var dx = -5; dx <= 5; dx++) {
          if (dx == 0) continue;
          final s = evalColX(dx);
          if (s > bestScore) {
            bestScore = s;
            bestDx = dx;
          }
        }
        if (bestScore - baseScore > 0.015) {
          refinedCols[c] = cx0 + bestDx;
        }
      }

      final fittedColX = List<double>.from(coarseColX);
      if (cols >= 2) {
        final (x0, pitch) = fitOls(refinedCols);
        final clampedPitch = pitch.clamp(
          coarsePitchX * 0.93,
          coarsePitchX * 1.07,
        );
        final meanCoarse =
            coarseColX.reduce((a, b) => a + b) / coarseColX.length;
        final meanFitted = x0 + clampedPitch * ((cols - 1) / 2.0);
        final deltaCenter = (meanFitted - meanCoarse).clamp(-5.5, 5.5);
        final baseStart =
            meanCoarse + deltaCenter - clampedPitch * ((cols - 1) / 2.0);
        for (var c = 0; c < cols; c++) {
          fittedColX[c] = baseStart + c * clampedPitch;
        }
      } else {
        fittedColX[0] = refinedCols[0];
      }

      // Step 2: Refine each row Y via Ring-vs-Halo filter summed over aligned columns.
      final refinedRows = List<double>.from(coarseRowY);
      for (var r = 0; r < rows; r++) {
        final cy0 = coarseRowY[r];
        double evalRowY(int dy) {
          final cy = (cy0 + dy).round();
          var scoreSum = 0.0;
          for (var c = 0; c < cols; c++) {
            final cx = fittedColX[c].round();
            final inside = rectDensity(
              cx - halfR,
              cy - halfR,
              cx + halfR + 1,
              cy + halfR + 1,
            );
            final topGap = rectDensity(
              cx - halfR + 2,
              cy - halfR - 3,
              cx + halfR - 1,
              cy - halfR - 1,
            );
            final botGap = rectDensity(
              cx - halfR + 2,
              cy + halfR + 2,
              cx + halfR - 1,
              cy + halfR + 4,
            );
            scoreSum += inside - 0.85 * ((topGap + botGap) * 0.5);
          }
          return scoreSum / cols;
        }

        final baseScore = evalRowY(0);
        var bestScore = baseScore;
        var bestDy = 0;
        for (var dy = -4; dy <= 4; dy++) {
          if (dy == 0) continue;
          final s = evalRowY(dy);
          if (s > bestScore) {
            bestScore = s;
            bestDy = dy;
          }
        }
        if (bestScore - baseScore > 0.015) {
          refinedRows[r] = cy0 + bestDy;
        }
      }

      final fittedRowY = List<double>.from(coarseRowY);
      final actualPitchY = rows >= 2
          ? (() {
              final (y0, pitch) = fitOls(refinedRows);
              final clampedPitch = pitch.clamp(
                coarsePitchY * 0.94,
                coarsePitchY * 1.06,
              );
              final meanCoarse =
                  coarseRowY.reduce((a, b) => a + b) / coarseRowY.length;
              final meanFitted = y0 + clampedPitch * ((rows - 1) / 2.0);
              final deltaCenter = (meanFitted - meanCoarse).clamp(-4.5, 4.5);
              final baseStart =
                  meanCoarse + deltaCenter - clampedPitch * ((rows - 1) / 2.0);
              for (var r = 0; r < rows; r++) {
                fittedRowY[r] = baseStart + r * clampedPitch;
              }
              return clampedPitch;
            })()
          : coarsePitchY;

      final actualPitchX = cols >= 2
          ? (fittedColX.last - fittedColX.first) / (cols - 1)
          : coarsePitchX;
      // Compact square bubble box sized strictly flush to the printed circle rim (~18x18 px in 1000x1400).
      final bubbleSide = math.max(
        8,
        math.min((actualPitchX * 0.82).round(), (actualPitchY * 0.84).round()),
      );

      for (final cell in block) {
        final r = qIndexMap[cell.questionNumber]!;
        final c = optIndexMap[cell.option]!;
        final cx = fittedColX[c];
        final cy = fittedRowY[r];
        aligned.add(
          LjkBubbleCell(
            questionNumber: cell.questionNumber,
            questionType: cell.questionType,
            option: cell.option,
            x: (cx - bubbleSide / 2.0).round().clamp(0, w - bubbleSide - 1),
            y: (cy - bubbleSide / 2.0).round().clamp(0, h - bubbleSide - 1),
            width: bubbleSide,
            height: bubbleSide,
          ),
        );
      }
    }

    return aligned;
  }

  /// Stage-2 per-block 2D periodic Comb-Filter Registration on already-rectified images:
  /// locks `pgBiasa`, `pgKompleks`, `benarSalah`, and `menjodohkan` directly onto
  /// printed bubble ring centers while keeping internal inter-bubble gutters ink-free.
  static LayoutConfig refineBlocksWithCombFilter({
    required LayoutConfig cfg,
    required PackageAnswerKey answerKey,
    required Uint8List binary,
    required int w,
    required int h,
  }) {
    if (w < 400 || h < 500) return cfg;

    // Integral image of binary ink map makes rectangular ink summation O(1).
    final integral = _buildIntegral(binary, w, h);

    int rectInk(int x1, int y1, int x2, int y2) =>
        _rectInk(integral, w, h, x1, y1, x2, y2);

    NormalizedRect combRefineGrid({
      required NormalizedRect base,
      required int rows,
      required int cols,
      int maxShiftX = 8,
      int maxShiftY = 6,
    }) {
      final bx = (base.left * w).round();
      final by = (base.top * h).round();
      final bw = math.max(12, (base.width * w).round());
      final bh = math.max(12, (base.height * h).round());

      var bestScore = -1e12;
      var bestDx = 0;
      var bestDy = 0;
      var bestDw = 0;
      var bestDh = 0;

      // Coarse shift + subtle scale refinement (step 2px).
      for (var dh = -4; dh <= 4; dh += 4) {
        final th = math.max(12, bh + dh);
        final cellH = th / rows;
        for (var dw = -4; dw <= 4; dw += 4) {
          final tw = math.max(12, bw + dw);
          final cellW = tw / cols;

          for (var dy = -maxShiftY; dy <= maxShiftY; dy += 2) {
            final top = by + dy;
            if (top < 2 || top + th >= h - 2) continue;

            for (var dx = -maxShiftX; dx <= maxShiftX; dx += 2) {
              final left = bx + dx;
              if (left < 2 || left + tw >= w - 2) continue;

              var bodySum = 0.0;
              var gutterSum = 0.0;

              for (var r = 0; r < rows; r++) {
                final ry1 = (top + r * cellH + cellH * 0.08).round();
                final ry2 = (top + (r + 1) * cellH - cellH * 0.08).round();
                for (var c = 0; c < cols; c++) {
                  final cx1 = (left + c * cellW + cellW * 0.08).round();
                  final cx2 = (left + (c + 1) * cellW - cellW * 0.08).round();
                  final area = math.max(1, (cx2 - cx1) * (ry2 - ry1));
                  bodySum += rectInk(cx1, ry1, cx2, ry2) / area;
                }
              }

              // Internal vertical gutters between adjacent option circles (always pure paper!).
              if (cols > 1) {
                for (var c = 1; c < cols; c++) {
                  final gxCenter = left + c * cellW;
                  final gx1 = (gxCenter - 1).round();
                  final gx2 = (gxCenter + 1).round();
                  final area = math.max(1, (gx2 - gx1) * th);
                  gutterSum += rectInk(gx1, top, gx2, top + th) / area;
                }
              }
              // Internal horizontal gutters between adjacent rows (always pure paper!).
              if (rows > 1) {
                for (var r = 1; r < rows; r++) {
                  final gyCenter = top + r * cellH;
                  final gy1 = (gyCenter - 1).round();
                  final gy2 = (gyCenter + 1).round();
                  final area = math.max(1, tw * (gy2 - gy1));
                  gutterSum += rectInk(left, gy1, left + tw, gy2) / area;
                }
              }

              final meanBody = bodySum / (rows * cols);
              final normGutters = gutterSum / math.max(1, (cols - 1) + (rows - 1));
              // Slight penalty against large scale changes unless meaningfully cleaner.
              final priorPenalty = (dx * dx + dy * dy) * 0.00025 + (dw * dw + dh * dh) * 0.0004;
              final score = meanBody - 1.45 * normGutters - priorPenalty;

              if (score > bestScore) {
                bestScore = score;
                bestDx = dx;
                bestDy = dy;
                bestDw = dw;
                bestDh = dh;
              }
            }
          }
        }
      }

      return NormalizedRect(
        left: ((bx + bestDx) / w).clamp(0.025, 0.90),
        top: ((by + bestDy) / h).clamp(0.025, 0.90),
        width: ((bw + bestDw) / w).clamp(0.04, 0.90),
        height: ((bh + bestDh) / h).clamp(0.04, 0.60),
      );
    }

    // Refine PG Biasa Col 1 (and Col 2 width scaling if 3-column), PG Kompleks, B/S, Menjodohkan.
    var refinedPg = cfg.pgBiasaRect;
    if (cfg.pgBiasaColumnCount == 3 && answerKey.pgBiasa.isNotEmpty) {
      final pgLeftPx = (cfg.pgBiasaRect.left * w).round();
      final pgTopPx = (cfg.pgBiasaRect.top * h).round();
      final pgWPx = (cfg.pgBiasaRect.width * w).round();
      final pgHPx = (cfg.pgBiasaRect.height * h).round();
      final subW = math.max(20, (pgWPx * 0.207).round());
      final col1Base = NormalizedRect(
        left: pgLeftPx / w,
        top: pgTopPx / h,
        width: subW / w,
        height: pgHPx / h,
      );
      final col1Refined = combRefineGrid(
        base: col1Base,
        rows: math.max(10, cfg.pgBiasaRowsPerColumn),
        cols: 5,
        maxShiftX: 8,
        maxShiftY: 6,
      );
      var newWidth = cfg.pgBiasaRect.width;
      if (answerKey.pgBiasa.length > cfg.pgBiasaRowsPerColumn) {
        final col2SliceRows = math.min(
          cfg.pgBiasaRowsPerColumn,
          answerKey.pgBiasa.length - cfg.pgBiasaRowsPerColumn,
        );
        final col2BaseLeftPx = pgLeftPx + pgWPx * 0.3965;
        final col2Base = NormalizedRect(
          left: col2BaseLeftPx / w,
          top: col1Refined.top,
          width: subW / w,
          height: col1Refined.height * (col2SliceRows / cfg.pgBiasaRowsPerColumn),
        );
        final col2Refined = combRefineGrid(
          base: col2Base,
          rows: col2SliceRows,
          cols: 5,
          maxShiftX: 8,
          maxShiftY: 2,
        );
        final measuredStep = col2Refined.left - col1Refined.left;
        if (measuredStep > 0.20 && measuredStep < 0.36) {
          newWidth = (measuredStep / 0.3965).clamp(0.55, 0.80);
        }
      }
      refinedPg = NormalizedRect(
        left: col1Refined.left,
        top: col1Refined.top,
        width: newWidth,
        height: col1Refined.height,
      );
    }

    final refinedPgk = combRefineGrid(
      base: cfg.pgKompleksRect,
      rows: math.max(answerKey.pgKompleks.length, cfg.pgKompleksTotalRows),
      cols: cfg.pgKompleksColumnCount,
      maxShiftX: 8,
      maxShiftY: 6,
    );

    final refinedBs = combRefineGrid(
      base: cfg.benarSalahRect,
      rows: math.max(answerKey.benarSalah.length, cfg.benarSalahTotalRows),
      cols: 2,
      maxShiftX: 6,
      maxShiftY: 6,
    );

    final refinedMatch = combRefineGrid(
      base: cfg.menjodohkanRect,
      rows: math.max(answerKey.menjodohkan.length, cfg.menjodohkanTotalRows),
      cols: cfg.menjodohkanColumnCount,
      maxShiftX: 8,
      maxShiftY: 6,
    );

    return cfg.copyWith(
      pgBiasaRect: refinedPg,
      pgKompleksRect: refinedPgk,
      benarSalahRect: refinedBs,
      menjodohkanRect: refinedMatch,
    );
  }

  /// Estimates sheet skew angle in [-25°, +25°] via coarse-to-fine row-projection variance.
  static double _estimateDominantAngleRad(Uint8List binary, int w, int h) {
    const dw = 220;
    const dh = 308;
    final ptsX = <double>[];
    final ptsY = <double>[];

    // Collect thin interior ink boundary pixels ([0.16..0.84] x [0.14..0.84]),
    // ignoring thick shadow/desk-edge blocks (>= 5px solid dark) so outer background
    // framing never biases orientation away from the printed LJK table lines.
    for (var gy = 42; gy < dh - 48; gy++) {
      final y0 = (gy * h / dh).floor();
      final y1 = math.min(h - 2, ((gy + 1) * h / dh).ceil());
      for (var gx = 34; gx < dw - 34; gx++) {
        final x0 = (gx * w / dw).floor();
        final x1 = math.min(w - 2, ((gx + 1) * w / dw).ceil());
        var hasThinLine = false;
        for (var sy = y0; sy <= y1 && !hasThinLine; sy += 2) {
          final off = sy * w;
          for (var sx = x0; sx <= x1; sx += 2) {
            if (binary[off + sx] > 0) {
              // Skip solid interior of thick blobs/desk borders: check +/-3px neighbors.
              final up = sy >= 3 ? binary[(sy - 3) * w + sx] : 255;
              final dn = sy + 3 < h ? binary[(sy + 3) * w + sx] : 255;
              final lf = sx >= 3 ? binary[off + sx - 3] : 255;
              final rt = sx + 3 < w ? binary[off + sx + 3] : 255;
              if (up == 0 || dn == 0 || lf == 0 || rt == 0) {
                hasThinLine = true;
                break;
              }
            }
          }
        }
        if (hasThinLine) {
          ptsX.add(gx - dw / 2.0);
          ptsY.add(gy - dh / 2.0);
        }
      }
    }

    if (ptsX.length < 150) return 0.0;

    final histLen = dh * 2;
    final hist = Int32List(histLen);

    double scoreAngleDeg(double deg) {
      final rad = deg * math.pi / 180.0;
      final sinT = math.sin(-rad);
      final cosT = math.cos(-rad);
      hist.fillRange(0, histLen, 0);
      for (var i = 0; i < ptsX.length; i++) {
        final v = (ptsX[i] * sinT + ptsY[i] * cosT + dh).round();
        if (v >= 0 && v < histLen) {
          hist[v]++;
        }
      }
      var energy = 0.0;
      for (var i = 0; i < histLen; i++) {
        final c = hist[i];
        if (c > 0) energy += c * c;
      }
      return energy;
    }

    var bestDeg = 0.0;
    var bestEnergy = -1.0;
    for (var deg = -24.0; deg <= 24.0; deg += 1.5) {
      final e = scoreAngleDeg(deg);
      if (e > bestEnergy) {
        bestEnergy = e;
        bestDeg = deg;
      }
    }

    var fineDeg = bestDeg;
    var fineEnergy = -1.0;
    for (var deg = bestDeg - 2.0; deg <= bestDeg + 2.0; deg += 0.25) {
      final e = scoreAngleDeg(deg);
      if (e > fineEnergy) {
        fineEnergy = e;
        fineDeg = deg;
      }
    }

    return fineDeg.abs() < 0.35 ? 0.0 : fineDeg * math.pi / 180.0;
  }

  static _Sman4Signature? _findSman4SignatureInUv({
    required int w,
    required int h,
    required bool Function(int u, int v) isInk,
  }) {
    // Detect horizontal line candidates across narrow center bands (works even if slightly skewed!).
    final bandStartU = (w * 0.15).round();
    final bandEndU = (w * 0.85).round();
    final rowScores = List<double>.filled(h, 0.0);

    // Split [bandStartU .. bandEndU] into 9 short overlapping sub-bands (~45-55px each)
    // so horizontal table rules angled up to +/-6° still score >= 0.65 per band.
    // Also record medianBandScores (full-width continuity) to distinguish real printed
    // table dividers from partial rows of shaded circles.
    const subBands = 9;
    final subW = math.max(8, (bandEndU - bandStartU) ~/ subBands);
    final medianRowScores = List<double>.filled(h, 0.0);
    final bandVals = List<double>.filled(subBands, 0.0);
    for (var v = 12; v < h - 12; v++) {
      var bestBandD = 0.0;
      for (var b = 0; b < subBands; b++) {
        final x0 = bandStartU + b * subW;
        final x1 = math.min(bandEndU, x0 + subW);
        var hits = 0;
        var tot = 0;
        for (var u = x0; u < x1; u += 2) {
          tot++;
          if (isInk(u, v) || isInk(u, v - 1) || isInk(u, v + 1)) hits++;
        }
        final d = tot > 0 ? hits / tot : 0.0;
        bandVals[b] = d;
        if (d > bestBandD) bestBandD = d;
      }
      rowScores[v] = bestBandD;
      final sortedBands = List<double>.from(bandVals)..sort();
      medianRowScores[v] = sortedBands[subBands ~/ 2];
    }

    // Collect top NMS thin horizontal line candidates (density >= 0.50), suppressing
    // thick >= 8px solid desk/paper-edge bands where rowScores stay high +/-5px away.
    final rawCandidates = <(int v, double score)>[];
    for (var v = 18; v < h - 18; v++) {
      if (rowScores[v] >= 0.50) {
        final isThickBlob = rowScores[v - 5] >= 0.82 && rowScores[v + 5] >= 0.82;
        if (!isThickBlob) {
          rawCandidates.add((v, rowScores[v]));
        }
      }
    }
    rawCandidates.sort((a, b) => b.$2.compareTo(a.$2));

    final hLines = <(int v, double score)>[];
    for (final c in rawCandidates) {
      if (hLines.every((kept) => (kept.$1 - c.$1).abs() >= 10)) {
        hLines.add(c);
        if (hLines.length >= 22) break;
      }
    }
    if (hLines.length < 2) return null;

    // Evaluate pairs (vMid, vUraian) matching SMAN 4 Padang LJK geometry:
    // - vUraian - vMid in [0.13*h .. 0.34*h]
    // - Inside [vMid .. vUraian], two strong vertical dividers V_bsLeft & V_sepX exist
    //   with spanU = sepU - bsLeftU and aspect spanU / spanV ~ 0.90..1.18 (at 1000x1400).
    _Sman4Signature? bestSig;
    var bestQuality = -1.0;

    for (final midCand in hLines) {
      for (final uraCand in hLines) {
        final spanV = (uraCand.$1 - midCand.$1).toDouble();
        if (spanV < h * 0.13 || spanV > h * 0.34) continue;

        final vStart = (midCand.$1 + 0.10 * spanV).round();
        final vEnd = (uraCand.$1 - 0.08 * spanV).round();
        if (vEnd <= vStart + 8) continue;

        // Divide [vStart..vEnd] into 4 sub-segments (~45-60px tall) and allow small per-segment
        // keystone shift (+/-6px/step) so walls tilted up to +/-7° remain >= 0.72 continuous,
        // while still rejecting dashed bubble columns.
        const numSegs = 4;
        final segBounds = <(int y0, int y1)>[];
        for (var s = 0; s < numSegs; s++) {
          final y0 = vStart + ((vEnd - vStart) * s) ~/ numSegs;
          final y1 = vStart + ((vEnd - vStart) * (s + 1)) ~/ numSegs;
          segBounds.add((y0, math.max(y0 + 2, y1)));
        }
        final segStepDrift = math.max(5, ((vEnd - vStart) * 0.052).round());

        double verticalSegmentDensity(int uCenter, int y0, int y1) {
          var hits = 0;
          var tot = 0;
          for (var v = y0; v <= y1; v++) {
            tot++;
            var found = false;
            for (var du = -1; du <= 1; du++) {
              if (isInk(uCenter + du, v)) {
                found = true;
                break;
              }
            }
            if (found) hits++;
          }
          return tot > 0 ? hits / tot : 0.0;
        }

        final clusters = <(double centerU, double peakD)>[];
        var inCluster = false;
        var cStart = 0;
        var cPeak = 0.0;
        final uLo = (w * 0.12).round();
        final uHi = (w * 0.88).round();
        final padMax = segStepDrift * (numSegs - 1);
        final padLo = math.max(1, uLo - padMax);
        final padHi = math.min(w - 2, uHi + padMax);

        final segDens = List<Float64List>.generate(
          numSegs,
          (_) => Float64List(w),
        );
        for (var s = 0; s < numSegs; s++) {
          final (y0, y1) = segBounds[s];
          for (var u = padLo; u <= padHi; u++) {
            segDens[s][u] = verticalSegmentDensity(u, y0, y1);
          }
        }

        for (var u = uLo; u <= uHi; u++) {
          // Track best small-slope continuity across the 4 vertical sub-segments.
          var curU = u;
          var minSeg = segDens[0][curU];
          var sumSeg = minSeg;
          for (var s = 1; s < numSegs; s++) {
            var bestNextU = curU;
            var bestNextD = -1.0;
            for (var du = -segStepDrift; du <= segStepDrift; du++) {
              final nu = (curU + du).clamp(padLo, padHi);
              final d = segDens[s][nu];
              if (d > bestNextD) {
                bestNextD = d;
                bestNextU = nu;
              }
            }
            curU = bestNextU;
            if (bestNextD < minSeg) minSeg = bestNextD;
            sumSeg += bestNextD;
          }
          final avgD = sumSeg / numSegs;
          if (minSeg >= 0.50 && avgD >= 0.66) {
            if (!inCluster) {
              inCluster = true;
              cStart = u;
              cPeak = avgD;
            } else if (avgD > cPeak) {
              cPeak = avgD;
            }
          } else if (inCluster) {
            clusters.add(((cStart + u - 1) / 2.0, cPeak));
            inCluster = false;
          }
        }
        if (inCluster) {
          clusters.add(((cStart + uHi) / 2.0, cPeak));
        }

        if (clusters.length < 4) continue;

        double hExtentDensity(int vSeed, double x0Frac, double x1Frac) {
          final x0 = x0Frac.round().clamp(1, w - 2);
          final x1 = x1Frac.round().clamp(x0 + 6, w - 1);
          const strips = 3;
          final sw = math.max(4, (x1 - x0) ~/ strips);
          var stripSum = 0.0;
          var validStrips = 0;
          for (var s = 0; s < strips; s++) {
            final sx0 = x0 + s * sw;
            final sx1 = s == strips - 1 ? x1 : math.min(x1, sx0 + sw);
            var bestStripD = 0.0;
            for (var dv = -18; dv <= 18; dv += 2) {
              final vv = (vSeed + dv).clamp(1, h - 2);
              var hits = 0;
              var tot = 0;
              for (var x = sx0; x <= sx1; x += 2) {
                tot++;
                if (isInk(x, vv) || isInk(x, vv - 1) || isInk(x, vv + 1)) hits++;
              }
              final d = tot > 0 ? hits / tot : 0.0;
              if (d > bestStripD) bestStripD = d;
            }
            if (bestStripD > 0) {
              stripSum += bestStripD;
              validStrips++;
            }
          }
          return validStrips > 0 ? stripSum / validStrips : 0.0;
        }

        // Match ANY twin-gutter pair (w1, w2) + (w3, w4), ignoring shaded bubble columns
        // like 0.521 inside Benar/Salah that may sit between w2 and w3!
        for (var i = 0; i < clusters.length - 1; i++) {
          final w1 = clusters[i];
          final w2 = clusters[i + 1];
          final gLeft = w2.$1 - w1.$1;
          if (gLeft < w * 0.012 || gLeft > w * 0.055) continue;

          for (var j = i + 2; j < clusters.length - 1; j++) {
            final w3 = clusters[j];
            final w4 = clusters[j + 1];
            final gRight = w4.$1 - w3.$1;
            if (gRight < w * 0.012 || gRight > w * 0.060) continue;

            final spanU = w4.$1 - w2.$1;
            if (spanU <= 25) continue;

            final leftGutter = gLeft / spanU;
            final bsBox = (w3.$1 - w2.$1) / spanU;
            final rightGutter = gRight / spanU;
            final pixelAspect = spanU / spanV;

            if (leftGutter < 0.06 || leftGutter > 0.20) continue;
            if (bsBox < 0.70 || bsBox > 0.96) continue;
            if (rightGutter < 0.07 || rightGutter > 0.22) continue;
            if (pixelAspect < 0.44 || pixelAspect > 1.05) continue;
            // Reject false desk-border tuples pinned near the far edges of the frame.
            if (w1.$1 - spanU * 0.70 < 0 || w4.$1 + spanU * 0.70 >= w) continue;

            final extLeft = hExtentDensity(midCand.$1, w1.$1 - spanU * 0.95, w1.$1 - 4);
            final extRight = hExtentDensity(midCand.$1, w4.$1 + 4, w4.$1 + spanU * 0.95);
            if (extLeft < 0.42 || extRight < 0.42) continue;

            final lowerTopV = (midCand.$1 + 0.08 * spanV).round().clamp(1, h - 2);
            var hasLowerTop = false;
            for (var dv = -4; dv <= 4; dv++) {
              final vv = (lowerTopV + dv).clamp(1, h - 2);
              if (rowScores[vv] >= 0.62) {
                hasLowerTop = true;
                break;
              }
            }

            // Penalize if another full-width horizontal rule sits 0.048..0.105*spanV ABOVE midCand
            // (which indicates midCand is H_lowerTop rather than PG_bot).
            var hasFullLineAbove = false;
            final aboveLo = (midCand.$1 - 0.105 * spanV).round().clamp(2, h - 3);
            final aboveHi = (midCand.$1 - 0.048 * spanV).round().clamp(2, h - 3);
            for (var vv = aboveLo; vv <= aboveHi; vv++) {
              if (medianRowScores[vv] >= 0.55) {
                hasFullLineAbove = true;
                break;
              }
            }

            final pgTopEst = (midCand.$1 - 0.85 * spanV).round();
            var hasPgTop = false;
            if (pgTopEst > 8) {
              for (var dv = -18; dv <= 18; dv++) {
                final vv = pgTopEst + dv;
                if (vv > 2 && vv < h - 2 && rowScores[vv] >= 0.55) {
                  hasPgTop = true;
                  break;
                }
              }
            }

            final quality = midCand.$2 +
                uraCand.$2 +
                (w1.$2 + w2.$2 + w3.$2 + w4.$2) * 1.4 -
                (bsBox - 0.87).abs() * 2.5 +
                extLeft * 0.6 +
                extRight * 0.6 +
                (hasLowerTop ? 1.2 : 0.0) +
                (hasFullLineAbove ? -1.4 : 0.0) +
                (hasPgTop ? 1.0 : 0.0);

            if (quality > bestQuality) {
              bestQuality = quality;
              bestSig = _Sman4Signature(
                midV: midCand.$1.toDouble(),
                uraianV: uraCand.$1.toDouble(),
                bsLeftU: w2.$1,
                sepU: w4.$1,
              );
            }
          }
        }
      }
    }

    if (bestSig == null || bestQuality < 3.4) return null;

    // Normalize uraianV cleanly to the outer URAIAN top border when the lower box bottom border
    // (0.045..0.10*spanV above URAIAN top) was ranked slightly denser in raw row scores.
    var resolvedUraV = bestSig.uraianV;
    final uLo = (bestSig.uraianV + 0.045 * bestSig.spanV).round().clamp(2, h - 3);
    final uHi = (bestSig.uraianV + 0.110 * bestSig.spanV).round().clamp(3, h - 2);
    var bestLowerUra = -1;
    var bestLowerUraD = 0.0;
    for (var vv = uLo; vv <= uHi; vv++) {
      if (rowScores[vv] >= 0.55 && rowScores[vv] > bestLowerUraD) {
        bestLowerUraD = rowScores[vv];
        bestLowerUra = vv;
      }
    }
    if (bestLowerUra >= 0) {
      resolvedUraV = bestLowerUra.toDouble();
    }

    return _Sman4Signature(
      midV: bestSig.midV,
      uraianV: resolvedUraV,
      bsLeftU: bestSig.bsLeftU,
      sepU: bestSig.sepU,
    );
  }

  static _LinearLineY? _trackHorizontalLine({
    required double seedV,
    required double uStart,
    required double uEnd,
    required int searchRadius,
    required int w,
    required int h,
    required bool Function(int u, int v) isInk,
    double? expectedSlope,
    double slopeRadius = 0.065,
    double minSweepDensity = 0.58,
    bool preferUpperRule = false,
    bool preferLowerRule = false,
    bool pickPgOuterTop = false,
  }) {
    final totalU = uEnd - uStart;
    if (totalU < 40) return null;
    final centerU = (uStart + uEnd) * 0.5;

    // Stage 1: Straight-line 2D (offset, slope) sweep across 41 full-width samples.
    // Prevents stair-stepping across nearby parallel horizontal borders (~10px apart).
    const sweepSamples = 41;
    final sampleU = List<int>.generate(
      sweepSamples,
      (k) => (uStart + totalU * k / (sweepSamples - 1)).round().clamp(1, w - 2),
      growable: false,
    );
    final thirdEnd = sweepSamples ~/ 3;
    final twoThirdEnd = (2 * sweepSamples) ~/ 3;

    final mMin = expectedSlope != null ? expectedSlope - slopeRadius : -0.068;
    final mMax = expectedSlope != null ? expectedSlope + slopeRadius : 0.068;
    const mStep = 0.004;

    final bMin = (seedV - searchRadius).round().clamp(2, h - 3);
    final bMax = (seedV + searchRadius).round().clamp(bMin, h - 3);

    final rowBestScore = <int, (double score, double m)>{};
    var maxScore = 0.0;

    for (var b0 = bMin; b0 <= bMax; b0++) {
      var bestRowScore = 0.0;
      var bestRowM = expectedSlope ?? 0.0;
      for (var m = mMin; m <= mMax + 1e-6; m += mStep) {
        var hits1 = 0;
        var hits2 = 0;
        var hits3 = 0;
        for (var s = 0; s < sweepSamples; s++) {
          final u = sampleU[s];
          final v = (b0 + m * (u - centerU)).round();
          if (v < 1 || v >= h - 1) continue;
          if (isInk(u, v) || isInk(u, v - 1) || isInk(u, v + 1)) {
            if (s < thirdEnd) {
              hits1++;
            } else if (s < twoThirdEnd) {
              hits2++;
            } else {
              hits3++;
            }
          }
        }
        final d1 = hits1 / thirdEnd;
        final d2 = hits2 / (twoThirdEnd - thirdEnd);
        final d3 = hits3 / (sweepSamples - twoThirdEnd);
        final minThird = math.min(d1, math.min(d2, d3));
        if (minThird < 0.42) continue;
        final totalD = (hits1 + hits2 + hits3) / sweepSamples;
        if (totalD > bestRowScore) {
          bestRowScore = totalD;
          bestRowM = m;
        }
      }
      if (bestRowScore >= minSweepDensity) {
        rowBestScore[b0] = (bestRowScore, bestRowM);
        if (bestRowScore > maxScore) maxScore = bestRowScore;
      }
    }

    if (rowBestScore.isEmpty) return null;

    var chosenB0 = bMin;
    var chosenM = expectedSlope ?? 0.0;
    final qualThreshold = math.max(minSweepDensity, maxScore - 0.14);
    final sortedRows = rowBestScore.keys.toList()..sort();

    if (pickPgOuterTop) {
      // Around PG outer top there can be up to 3 parallel borders (~10-18px apart):
      // [Header bottom, PG outer top, PG title bottom]. Extract NMS cluster peaks and
      // pick PG outer top reliably (middle of 3, or lower of 2 close top rules).
      final peaks = <(int b0, double score, double m)>[];
      var cStart = -1;
      var cBestB = -1;
      var cBestS = -1.0;
      var cBestM = 0.0;
      for (final b0 in sortedRows) {
        final entry = rowBestScore[b0]!;
        if (cStart < 0 || b0 - cStart > 5) {
          if (cBestB >= 0) peaks.add((cBestB, cBestS, cBestM));
          cStart = b0;
          cBestB = b0;
          cBestS = entry.$1;
          cBestM = entry.$2;
        } else {
          cStart = b0;
          if (entry.$1 > cBestS) {
            cBestS = entry.$1;
            cBestB = b0;
            cBestM = entry.$2;
          }
        }
      }
      if (cBestB >= 0) peaks.add((cBestB, cBestS, cBestM));

      if (peaks.length >= 3) {
        // Choose the middle peak of the triplet HeaderBot / PgOuterTop / PgTitleBot.
        chosenB0 = peaks[1].$1;
        chosenM = peaks[1].$3;
      } else if (peaks.length == 2) {
        final gap = peaks[1].$1 - peaks[0].$1;
        // If two tight rules (~7..14px apart) vs title box (~15..24px apart):
        // check if a third rule (PG title bottom) sits ~11..24px below peaks[1].
        var hasThirdBelow = false;
        if (gap <= 15) {
          for (var probeB = peaks[1].$1 + 10; probeB <= peaks[1].$1 + 24; probeB++) {
            if (probeB >= h - 2) break;
            var hits = 0;
            for (var s = 0; s < sweepSamples; s++) {
              final u = sampleU[s];
              final v = (probeB + peaks[1].$3 * (u - centerU)).round();
              if (v > 0 && v < h - 1 && (isInk(u, v) || isInk(u, v - 1) || isInk(u, v + 1))) {
                hits++;
              }
            }
            if (hits / sweepSamples >= minSweepDensity) {
              hasThirdBelow = true;
              break;
            }
          }
        }
        final idx = hasThirdBelow ? 1 : 0;
        chosenB0 = peaks[idx].$1;
        chosenM = peaks[idx].$3;
      } else if (peaks.length == 1) {
        chosenB0 = peaks[0].$1;
        chosenM = peaks[0].$3;
      }
    } else if (preferUpperRule) {
      // Pick the center of the uppermost strong cluster of rows.
      var clusterStart = -1;
      var bestInClusterScore = -1.0;
      for (final b0 in sortedRows) {
        final entry = rowBestScore[b0]!;
        if (entry.$1 < qualThreshold) continue;
        if (clusterStart < 0) clusterStart = b0;
        if (b0 - clusterStart > 4) break;
        if (entry.$1 > bestInClusterScore) {
          bestInClusterScore = entry.$1;
          chosenB0 = b0;
          chosenM = entry.$2;
        }
      }
      if (bestInClusterScore < 0) {
        // Fallback to overall peak.
        for (final entry in rowBestScore.entries) {
          if (entry.value.$1 == maxScore) {
            chosenB0 = entry.key;
            chosenM = entry.value.$2;
            break;
          }
        }
      }
    } else if (preferLowerRule) {
      var clusterEnd = -1;
      var bestInClusterScore = -1.0;
      for (final b0 in sortedRows.reversed) {
        final entry = rowBestScore[b0]!;
        if (entry.$1 < qualThreshold) continue;
        if (clusterEnd < 0) clusterEnd = b0;
        if (clusterEnd - b0 > 4) break;
        if (entry.$1 > bestInClusterScore) {
          bestInClusterScore = entry.$1;
          chosenB0 = b0;
          chosenM = entry.$2;
        }
      }
      if (bestInClusterScore < 0) {
        for (final entry in rowBestScore.entries) {
          if (entry.value.$1 == maxScore) {
            chosenB0 = entry.key;
            chosenM = entry.value.$2;
            break;
          }
        }
      }
    } else {
      for (final entry in rowBestScore.entries) {
        if (entry.value.$1 > -1 && entry.value.$1 >= maxScore - 1e-6) {
          chosenB0 = entry.key;
          chosenM = entry.value.$2;
          break;
        }
      }
    }

    // Stage 2: Tighten strip peaks within +-3px of the winning straight line.
    const stripCount = 7;
    final stripW = totalU / stripCount;
    final pts = <(double u, double v)>[];
    for (var idx = 0; idx < stripCount; idx++) {
      final x0 = (uStart + idx * stripW).round().clamp(1, w - 2);
      final x1 = (uStart + (idx + 1) * stripW).round().clamp(x0 + 2, w - 1);
      final su = (x0 + x1) * 0.5;
      final expectedV = chosenB0 + chosenM * (su - centerU);
      final vLo = (expectedV - 3).round().clamp(1, h - 2);
      final vHi = (expectedV + 3).round().clamp(vLo + 1, h - 1);
      var bestV = -1;
      var bestD = 0.0;
      for (var v = vLo; v <= vHi; v++) {
        var hits = 0;
        var tot = 0;
        for (var u = x0; u <= x1; u += 2) {
          tot++;
          if (isInk(u, v) || isInk(u, v - 1) || isInk(u, v + 1)) hits++;
        }
        final d = tot > 0 ? hits / tot : 0.0;
        if (d > bestD) {
          bestD = d;
          bestV = v;
        }
      }
      if (bestD >= 0.48 && bestV >= 0) {
        pts.add((su, bestV.toDouble()));
      }
    }

    if (pts.length >= 4) {
      return _fitTheilSenY(pts);
    }
    return _LinearLineY(
      m: chosenM,
      b: chosenB0.toDouble() - chosenM * centerU,
    );
  }

  static _LinearLineX? _trackVerticalLine({
    required double seedU,
    required double vStart,
    required double vEnd,
    required int searchRadius,
    required bool Function(int u, int v) isInk,
    required bool preferRightmostCluster,
    double? expectedK,
    double kRadius = 0.095,
    double minSweepDensity = 0.56,
  }) {
    final totalV = vEnd - vStart;
    if (totalV < 25) return null;
    final midV = (vStart + vEnd) * 0.5;

    // Stage 1: Straight-line 2D (offset, slope) sweep across 33 vertical samples.
    // Ignores circular bubble columns which lack full vertical continuity.
    const sweepSamples = 33;
    final sampleV = List<int>.generate(
      sweepSamples,
      (i) => (vStart + totalV * i / (sweepSamples - 1)).round(),
      growable: false,
    );

    final kMin = expectedK != null ? expectedK - kRadius : -0.10;
    final kMax = expectedK != null ? expectedK + kRadius : 0.10;
    const kStep = 0.005;

    final cMin = (seedU - searchRadius).round();
    final cMax = (seedU + searchRadius).round();

    var bestScore = 0.0;
    var bestC0 = seedU.round();
    var bestK = expectedK ?? 0.0;
    final colScores = <int, (double score, double k)>{};

    for (var c0 = cMin; c0 <= cMax; c0++) {
      var bestColScore = 0.0;
      var bestColK = expectedK ?? 0.0;
      for (var k = kMin; k <= kMax + 1e-6; k += kStep) {
        var topHits = 0;
        var botHits = 0;
        final half = sweepSamples ~/ 2;
        for (var s = 0; s < sweepSamples; s++) {
          final v = sampleV[s];
          final u = (c0 + k * (v - midV)).round();
          if (isInk(u, v) || isInk(u - 1, v) || isInk(u + 1, v)) {
            if (s < half) {
              topHits++;
            } else {
              botHits++;
            }
          }
        }
        final topD = topHits / half;
        final botD = botHits / (sweepSamples - half);
        if (topD < 0.45 || botD < 0.45) continue;
        final totalD = (topHits + botHits) / sweepSamples;
        if (totalD > bestColScore) {
          bestColScore = totalD;
          bestColK = k;
        }
      }
      if (bestColScore >= minSweepDensity) {
        colScores[c0] = (bestColScore, bestColK);
        if (bestColScore > bestScore) {
          bestScore = bestColScore;
          bestC0 = c0;
          bestK = bestColK;
        }
      }
    }

    if (colScores.isEmpty) return null;

    if (preferRightmostCluster) {
      final qualThreshold = math.max(minSweepDensity, bestScore - 0.10);
      var cStart = -1;
      var cEnd = -1;
      var bestInCluster = -1.0;
      final sortedCols = colScores.keys.toList()..sort();
      for (final c0 in sortedCols) {
        final s = colScores[c0]!;
        if (s.$1 >= qualThreshold) {
          if (cStart < 0 || c0 - cEnd > 2) {
            cStart = c0;
            bestInCluster = s.$1;
            bestC0 = c0;
            bestK = s.$2;
          }
          cEnd = c0;
          if (s.$1 >= bestInCluster) {
            bestInCluster = s.$1;
            bestC0 = c0;
            bestK = s.$2;
          }
        }
      }
      if (cStart >= 0) {
        bestC0 = ((cStart + cEnd) / 2.0).round();
        bestK = colScores[bestC0]?.$2 ?? bestK;
      }
    }

    // Stage 2: Tighten 5 strips within +-2px around the winning straight vertical rule.
    const stripCount = 5;
    final stripH = totalV / stripCount;
    final pts = <(double u, double v)>[];
    for (var idx = 0; idx < stripCount; idx++) {
      final y0 = (vStart + idx * stripH).round();
      final y1 = (vStart + (idx + 1) * stripH).round();
      final sv = (y0 + y1) * 0.5;
      final expectedU = bestC0 + bestK * (sv - midV);
      final uLo = (expectedU - 2).round();
      final uHi = (expectedU + 2).round();
      var bestU = -1;
      var bestD = 0.0;
      for (var u = uLo; u <= uHi; u++) {
        var hits = 0;
        var tot = 0;
        for (var v = y0; v <= y1; v += 2) {
          tot++;
          if (isInk(u, v) || isInk(u - 1, v) || isInk(u + 1, v)) hits++;
        }
        final d = tot > 0 ? hits / tot : 0.0;
        if (d > bestD) {
          bestD = d;
          bestU = u;
        }
      }
      if (bestD >= 0.45 && bestU >= 0) {
        pts.add((bestU.toDouble(), sv));
      }
    }

    if (pts.length >= 3) {
      return _fitTheilSenX(pts);
    }
    return _LinearLineX(
      k: bestK,
      c: bestC0.toDouble() - bestK * midV,
    );
  }

  static _LinearLineY _fitTheilSenY(List<(double u, double v)> pts) {
    final slopes = <double>[];
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final du = pts[j].$1 - pts[i].$1;
        if (du.abs() > 1e-3) {
          slopes.add((pts[j].$2 - pts[i].$2) / du);
        }
      }
    }
    slopes.sort();
    final m = slopes.isEmpty ? 0.0 : slopes[slopes.length ~/ 2];
    final intercepts = pts.map((p) => p.$2 - m * p.$1).toList()..sort();
    final b = intercepts[intercepts.length ~/ 2];
    return _LinearLineY(m: m, b: b);
  }

  static _LinearLineX _fitTheilSenX(List<(double u, double v)> pts) {
    final slopes = <double>[];
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final dv = pts[j].$2 - pts[i].$2;
        if (dv.abs() > 1e-3) {
          slopes.add((pts[j].$1 - pts[i].$1) / dv);
        }
      }
    }
    slopes.sort();
    final k = slopes.isEmpty ? 0.0 : slopes[slopes.length ~/ 2];
    final intercepts = pts.map((p) => p.$1 - k * p.$2).toList()..sort();
    final c = intercepts[intercepts.length ~/ 2];
    return _LinearLineX(k: k, c: c);
  }

  static (double, double)? _intersectHV(_LinearLineY hLine, _LinearLineX vLine) {
    // v = m * u + b, u = k * v + c => u * (1 - k * m) = k * b + c
    final denom = 1.0 - vLine.k * hLine.m;
    if (denom.abs() < 1e-4) return null;
    final u = (vLine.k * hLine.b + vLine.c) / denom;
    final v = hLine.m * u + hLine.b;
    return (u, v);
  }

  /// Solves 8-DOF planar homography (mapping `srcPts[i]` -> `dstPts[i]`) using DLT
  /// least-squares normal equations (`A^T A h = A^T b`) so 4 or more correspondences work identically.
  static List<double>? solveHomography(
    List<(double x, double y)> srcPts,
    List<(double x, double y)> dstPts,
  ) {
    if (srcPts.length < 4 || srcPts.length != dstPts.length) return null;
    final n = srcPts.length;
    final ata = List<List<double>>.generate(8, (_) => List<double>.filled(9, 0.0));

    void addRow(List<double> row, double rhs) {
      for (var r = 0; r < 8; r++) {
        final ar = row[r];
        if (ar == 0.0) continue;
        for (var c = 0; c < 8; c++) {
          ata[r][c] += ar * row[c];
        }
        ata[r][8] += ar * rhs;
      }
    }

    for (var i = 0; i < n; i++) {
      final (x, y) = srcPts[i];
      final (u, v) = dstPts[i];
      addRow(<double>[x, y, 1.0, 0.0, 0.0, 0.0, -u * x, -u * y], u);
      addRow(<double>[0.0, 0.0, 0.0, x, y, 1.0, -v * x, -v * y], v);
    }

    // Gaussian elimination with partial pivoting on 8x9 augmented matrix.
    for (var col = 0; col < 8; col++) {
      var pivot = col;
      var maxVal = ata[col][col].abs();
      for (var r = col + 1; r < 8; r++) {
        final v = ata[r][col].abs();
        if (v > maxVal) {
          maxVal = v;
          pivot = r;
        }
      }
      if (maxVal < 1e-10) return null;
      if (pivot != col) {
        final tmp = ata[col];
        ata[col] = ata[pivot];
        ata[pivot] = tmp;
      }

      final div = ata[col][col];
      for (var c = col; c < 9; c++) {
        ata[col][c] /= div;
      }
      for (var r = 0; r < 8; r++) {
        if (r == col) continue;
        final factor = ata[r][col];
        if (factor == 0.0) continue;
        for (var c = col; c < 9; c++) {
          ata[r][c] -= factor * ata[col][c];
        }
      }
    }

    return <double>[
      ata[0][8],
      ata[1][8],
      ata[2][8],
      ata[3][8],
      ata[4][8],
      ata[5][8],
      ata[6][8],
      ata[7][8],
      1.0,
    ];
  }

  static (double, double) _applyHomography(List<double> h, double x, double y) {
    final w = h[6] * x + h[7] * y + h[8];
    if (w.abs() < 1e-8) return (x, y);
    return (
      (h[0] * x + h[1] * y + h[2]) / w,
      (h[3] * x + h[4] * y + h[5]) / w,
    );
  }

  static img.Image _warpImageHomography(
    img.Image src,
    List<double> invH,
    int dstW,
    int dstH,
  ) {
    final out = img.Image(width: dstW, height: dstH);
    final maxX = src.width - 1;
    final maxY = src.height - 1;
    final h0 = invH[0], h1 = invH[1], h2 = invH[2];
    final h3 = invH[3], h4 = invH[4], h5 = invH[5];
    final h6 = invH[6], h7 = invH[7], h8 = invH[8];

    for (var y = 0; y < dstH; y++) {
      final yTermX = h1 * y + h2;
      final yTermY = h4 * y + h5;
      final yTermW = h7 * y + h8;
      for (var x = 0; x < dstW; x++) {
        final denom = h6 * x + yTermW;
        if (denom.abs() < 1e-8) continue;
        final sx = (h0 * x + yTermX) / denom;
        final sy = (h3 * x + yTermY) / denom;
        if (sx < 0 || sx >= maxX || sy < 0 || sy >= maxY) {
          out.setPixelRgb(x, y, 245, 245, 245);
          continue;
        }
        final ix = sx.floor();
        final iy = sy.floor();
        final fx = sx - ix;
        final fy = sy - iy;
        final p00 = src.getPixel(ix, iy);
        final p10 = src.getPixel(ix + 1, iy);
        final p01 = src.getPixel(ix, iy + 1);
        final p11 = src.getPixel(ix + 1, iy + 1);

        final w00 = (1 - fx) * (1 - fy);
        final w10 = fx * (1 - fy);
        final w01 = (1 - fx) * fy;
        final w11 = fx * fy;

        final r = (p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11).round();
        final g = (p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11).round();
        final b = (p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11).round();
        out.setPixelRgb(x, y, r, g, b);
      }
    }
    return out;
  }

  static Uint8List _warpGrayBilinear(
    Uint8List src,
    int srcW,
    int srcH,
    List<double> invH,
    int dstW,
    int dstH,
  ) {
    final out = Uint8List(dstW * dstH);
    final maxX = srcW - 1;
    final maxY = srcH - 1;
    final h0 = invH[0], h1 = invH[1], h2 = invH[2];
    final h3 = invH[3], h4 = invH[4], h5 = invH[5];
    final h6 = invH[6], h7 = invH[7], h8 = invH[8];

    for (var y = 0; y < dstH; y++) {
      final yTermX = h1 * y + h2;
      final yTermY = h4 * y + h5;
      final yTermW = h7 * y + h8;
      final rowOff = y * dstW;
      for (var x = 0; x < dstW; x++) {
        final denom = h6 * x + yTermW;
        if (denom.abs() < 1e-8) {
          out[rowOff + x] = 245;
          continue;
        }
        final sx = (h0 * x + yTermX) / denom;
        final sy = (h3 * x + yTermY) / denom;
        if (sx < 0 || sx >= maxX || sy < 0 || sy >= maxY) {
          out[rowOff + x] = 245;
          continue;
        }
        final ix = sx.floor();
        final iy = sy.floor();
        final fx = sx - ix;
        final fy = sy - iy;
        final off0 = iy * srcW + ix;
        final v = src[off0] * (1 - fx) * (1 - fy) +
            src[off0 + 1] * fx * (1 - fy) +
            src[off0 + srcW] * (1 - fx) * fy +
            src[off0 + srcW + 1] * fx * fy;
        out[rowOff + x] = v.round().clamp(0, 255);
      }
    }
    return out;
  }

  static Uint8List _warpBinaryNearest(
    Uint8List src,
    int srcW,
    int srcH,
    List<double> invH,
    int dstW,
    int dstH,
  ) {
    final out = Uint8List(dstW * dstH);
    final h0 = invH[0], h1 = invH[1], h2 = invH[2];
    final h3 = invH[3], h4 = invH[4], h5 = invH[5];
    final h6 = invH[6], h7 = invH[7], h8 = invH[8];

    for (var y = 0; y < dstH; y++) {
      final yTermX = h1 * y + h2;
      final yTermY = h4 * y + h5;
      final yTermW = h7 * y + h8;
      final rowOff = y * dstW;
      for (var x = 0; x < dstW; x++) {
        final denom = h6 * x + yTermW;
        if (denom.abs() < 1e-8) continue;
        final sx = ((h0 * x + yTermX) / denom).round();
        final sy = ((h3 * x + yTermY) / denom).round();
        if (sx < 0 || sx >= srcW || sy < 0 || sy >= srcH) continue;
        out[rowOff + x] = src[sy * srcW + sx];
      }
    }
    return out;
  }
}

class _Sman4Signature {
  const _Sman4Signature({
    required this.midV,
    required this.uraianV,
    required this.bsLeftU,
    required this.sepU,
  });

  final double midV;
  final double uraianV;
  final double bsLeftU;
  final double sepU;

  double get spanV => uraianV - midV;
  double get spanU => sepU - bsLeftU;
}

class _LinearLineY {
  const _LinearLineY({required this.m, required this.b});
  final double m;
  final double b;
}

class _LinearLineX {
  const _LinearLineX({required this.k, required this.c});
  final double k;
  final double c;
}
