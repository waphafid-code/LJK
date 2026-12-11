import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;

import '../models/answer_key_model.dart';
import '../models/layout_config_model.dart';
import '../models/student_model.dart';
import 'omr_processor_service.dart';
import 'storage_service.dart';

/// Hasil pencocokan identitas siswa (Mode A tulisan tangan 2B atau Mode B grid OMR).
///
/// Sejak Part A, [matchedStudent] hanya terisi bila pencocokan lolos
/// acceptance gate (skor >= 0.68, margin >= 0.08, token gate lolos);
/// bila tidak lolos, nilainya null dan guru diminta konfirmasi manual
/// dari [topCandidates]. Tidak ada lagi fallback ke siswa pertama.
class OcrMatchResult {
  const OcrMatchResult({
    required this.matchedStudent,
    required this.detectedClass,
    required this.detectedPackage,
    required this.confidence,
    required this.rawOcrText,
    required this.topCandidates,
    this.candidateScores = const <String, double>{},
    this.classConfidence,
    this.margin = 0.0,
  });

  final Student? matchedStudent;
  final String? detectedClass;
  final ExamPackage? detectedPackage;
  final double confidence;
  final String rawOcrText;
  final List<Student> topCandidates;
  final Map<String, double> candidateScores;

  /// Confidence deteksi kelas saja (pangsa vote mayoritas di
  /// recognizeAndMatch; 1.0 untuk satu deteksi eksplisit; null bila
  /// tidak ada kelas terdeteksi). Terpisah dari [confidence], yaitu
  /// confidence terhadap kecocokan siswanya.
  final double? classConfidence;

  /// Selisih skor kandidat terbaik dan kedua (0.0 bila tidak ada
  /// kandidat kedua yang bisa dipakai).
  final double margin;

  bool get isHighConfidence => matchedStudent != null && confidence >= 0.68;

  /// True bila tidak ada siswa yang cocok otomatis (perlu konfirmasi guru).
  bool get isUnknown => matchedStudent == null;
}

class OcrMatcherService {
  /// Acceptance gates untuk auto-match (Part A, smart identity).
  static const double kAcceptScore = 0.68;
  static const double kMinMargin = 0.08;
  static const double kMinTokenCoverage = 0.60;
  static const int kMinMatchedTokens = 2;

  /// [StorageService] opsional untuk persistensi koreksi yang dipelajari.
  /// Bila null, koreksi hanya hidup di memori selama sesi (perilaku lama).
  OcrMatcherService({StorageService? storageService})
      : _storageService = storageService;

  final StorageService? _storageService;

  static final RegExp _classRegex = RegExp(
    r'(?:10|X)[\s\-\.]*E[\.\-\s:]*([1-6Il\|ZSGBbAQ])(?:\b|(?=\s|$))',
    caseSensitive: false,
  );

  static final RegExp _packageRegex = RegExp(
    r'\b(?:(?:TIPE|PAKET)\s*(?:SOAL)?|SOAL\s*(?:TIPE|PAKET)?)\s*[:\-\.\[\]\(\)\s]*([AB])[\.\]\)\s]*(?:\b|$)',
    caseSensitive: false,
  );

  static final RegExp _isolatedPackageLetterRegex = RegExp(
    r'^[\s\.\[\(\)\:\-_]*([AB])[\s\.\]\)\:\-_]*$',
    caseSensitive: false,
  );

  static const Set<String> _headerStopWords = <String>{
    'SMAN',
    'SMA',
    'NEGERI',
    'PADANG',
    'PEMERINTAH',
    'DINAS',
    'PENDIDIKAN',
    'SUMATERA',
    'BARAT',
    'LEMBAR',
    'JAWABAN',
    'KOMPUTER',
    'LJK',
    'UAS',
    'ASAS',
    'GANJIL',
    'GENAP',
    'SEMESTER',
    'SUMATIF',
    'AKHIR',
    'ASESMEN',
    'TAHUN',
    'INFORMATIKA',
    'MATA',
    'PELAJARAN',
    'KELAS',
    'FASE',
    'NAMA',
    'SISWA',
    'PESERTA',
    'DIDIK',
    'ABSEN',
    'PAKET',
    'TIPE',
    'SOAL',
    'NOMOR',
    'UJIAN',
    'HARI',
    'TANGGAL',
    'SENIN',
    'SELASA',
    'RABU',
    'KAMIS',
    'JUMAT',
    'SABTU',
    'MINGGU',
    'JANUARI',
    'FEBRUARI',
    'MARET',
    'APRIL',
    'MEI',
    'JUNI',
    'JULI',
    'AGUSTUS',
    'SEPTEMBER',
    'OKTOBER',
    'NOVEMBER',
    'DESEMBER',
    'DESEMBAR',
  };

  /// Menyimpan koreksi manual guru (teks OCR -> studentId).
  /// Kunci adalah teks OCR yang dinormalisasi; hanya kunci dengan
  /// >= 3 token yang disimpan/dihormati (kunci pendek terlalu ambigu
  /// untuk mengesampingkan pencocokan fuzzy).
  /// Salinan in-memory dipakai pencocokan sinkron; bila service ini
  /// dibuat dengan [StorageService], koreksi juga dipersistensikan lewat
  /// [StorageService.loadLearnedCorrections] /
  /// [StorageService.saveLearnedCorrections] (ditambahkan di
  /// `lib/services/storage_service.dart`) sehingga bertahan antar sesi.
  final Map<String, String> _learnedCorrections = <String, String>{};

  /// Salinan read-only koreksi yang dipelajari sesi ini (untuk tes/debug).
  Map<String, String> get learnedCorrections =>
      Map<String, String>.unmodifiable(_learnedCorrections);

  void learnManualCorrection(String rawOcrText, String studentId) {
    final key = _normalizeOcrNameTokens(rawOcrText.toUpperCase());
    final tokenCount = key.split(' ').where((t) => t.isNotEmpty).length;
    if (tokenCount >= 3) {
      _learnedCorrections[key] = studentId;
      // Fire-and-forget: kegagalan persist tidak boleh menggagalkan scan.
      unawaited(_persistLearnedCorrections());
    }
  }

  /// Memuat koreksi tersimpan ke memori (dipanggil di awal
  /// [recognizeAndMatch]; no-op bila tidak ada [StorageService]).
  Future<void> loadLearnedCorrectionsFromStorage() async {
    final storage = _storageService;
    if (storage == null) return;
    try {
      final loaded = await storage.loadLearnedCorrections();
      for (final entry in loaded.entries) {
        final tokenCount =
            entry.key.split(' ').where((t) => t.isNotEmpty).length;
        if (tokenCount >= 3 && entry.value.isNotEmpty) {
          _learnedCorrections[entry.key] = entry.value;
        }
      }
    } catch (_) {
      // Koreksi tersimpan bersifat bonus; abaikan bila belum tersedia.
    }
  }

  Future<void> _persistLearnedCorrections() async {
    final storage = _storageService;
    if (storage == null) return;
    try {
      await storage.saveLearnedCorrections(
        Map<String, String>.of(_learnedCorrections),
      );
    } catch (_) {
      // Kegagalan persist tidak boleh menggagalkan pencocokan.
    }
  }

  /// Mode A Utama: Crop area identitas LJK, jalankan 3 varian peningkatan citra +
  /// pemisahan baris spasial (`boundingBox`), lalu pilih siswa terbaik otomatis.
  Future<OcrMatchResult> recognizeAndMatch({
    required Uint8List imageBytes,
    required List<Student> students,
    LayoutConfig? layoutConfig,
    Set<String> alreadyScannedIds = const <String>{},
  }) async {
    // Muat koreksi yang dipelajari di sesi sebelumnya sebelum OCR,
    // agar koreksi guru langsung berlaku pada scan pertama sesi ini.
    await loadLearnedCorrectionsFromStorage();

    final cfg = layoutConfig ?? LayoutConfig.defaults();
    final namePasses = <String>[];
    final classPasses = <String>[];
    String packageText = '';
    final tempFiles = <File>[];
    TextRecognizer? recognizer;

    try {
      final decoded = img.decodeImage(imageBytes);
      if (decoded != null) {
        // Gabungkan area Nama + Kelas menjadi satu kotak identitas utuh
        // agar posisi baris Nama vs Kelas bisa dipisahkan secara spasial (boundingBox Y)
        final idLeft = math.min(cfg.headerRect.left, cfg.classBoxRect.left);
        final idTop = math.min(cfg.headerRect.top, cfg.classBoxRect.top);
        final idRight = math.max(cfg.headerRect.right, cfg.classBoxRect.right);
        final idBottom = math.max(cfg.headerRect.bottom, cfg.classBoxRect.bottom);
        final combinedIdentityRect = NormalizedRect(
          left: (idLeft - 0.02).clamp(0.0, 0.90),
          top: (idTop - 0.008).clamp(0.0, 0.90),
          width: (idRight - idLeft + 0.05).clamp(0.10, 1.0 - idLeft),
          height: (idBottom - idTop + 0.015).clamp(0.05, 0.30),
        );

        final focusedPackageRect = cfg.packageBoxRect.copyWith(
          height: (cfg.packageBoxRect.height * 0.65).clamp(0.03, 0.22),
        );

        final rawIdentityCrop = _cropNormalized(decoded, combinedIdentityRect);
        final rawPackageCrop = _cropNormalized(decoded, focusedPackageRect);

        // 3 Varian preprocessing untuk mengatasi pensil 2B tipis, bayangan, & garis titik-titik LJK
        final variantSoft = enhancePencilSoftBytes(rawIdentityCrop);
        final variantAdaptive = _enhanceAdaptiveThickBinary(rawIdentityCrop);
        final variantLineSuppressed = _suppressHorizontalBaselines(variantAdaptive);
        final packageEnhanced = enhancePencilSoftBytes(rawPackageCrop);

        final stamp = DateTime.now().microsecondsSinceEpoch;
        final fSoft = _tempFile('ljk_id_soft_$stamp.jpg');
        final fAdapt = _tempFile('ljk_id_adapt_$stamp.jpg');
        final fLine = _tempFile('ljk_id_line_$stamp.jpg');
        final fPkg = _tempFile('ljk_pkg_$stamp.jpg');
        tempFiles.addAll([fSoft, fAdapt, fLine, fPkg]);

        await Future.wait([
          fSoft.writeAsBytes(img.encodeJpg(variantSoft, quality: 92), flush: true),
          fAdapt.writeAsBytes(img.encodeJpg(variantAdaptive, quality: 92), flush: true),
          fLine.writeAsBytes(img.encodeJpg(variantLineSuppressed, quality: 92), flush: true),
          fPkg.writeAsBytes(img.encodeJpg(packageEnhanced, quality: 92), flush: true),
        ]);

        recognizer = TextRecognizer(script: TextRecognitionScript.latin);

        // Jalankan OCR & pisahkan baris Nama vs Kelas berdasarkan koordinat vertikal
        final spatial1 = await _extractSpatialIdentity(
          recognizer,
          fSoft.path,
          variantSoft.width.toDouble(),
          variantSoft.height.toDouble(),
        );
        final spatial2 = await _extractSpatialIdentity(
          recognizer,
          fAdapt.path,
          variantAdaptive.width.toDouble(),
          variantAdaptive.height.toDouble(),
        );
        final spatial3 = await _extractSpatialIdentity(
          recognizer,
          fLine.path,
          variantLineSuppressed.width.toDouble(),
          variantLineSuppressed.height.toDouble(),
        );

        for (final sp in [spatial1, spatial2, spatial3]) {
          if (sp.nameText.trim().isNotEmpty) namePasses.add(sp.nameText.trim());
          if (sp.classText.trim().isNotEmpty) classPasses.add(sp.classText.trim());
        }

        packageText = (await recognizer.processImage(
          InputImage.fromFilePath(fPkg.path),
        )).text;

        if (detectPackageFromDedicatedBox(packageText) == null) {
          final fbPkgImg = enhancePencilCropBytes(
            _cropNormalized(decoded, cfg.packageBoxRect),
          );
          final fPkgFb = _tempFile('ljk_pkg_fb_$stamp.jpg');
          tempFiles.add(fPkgFb);
          await fPkgFb.writeAsBytes(
            img.encodeJpg(fbPkgImg, quality: 92),
            flush: true,
          );
          final fbPkgText = (await recognizer.processImage(
            InputImage.fromFilePath(fPkgFb.path),
          )).text;
          if (fbPkgText.trim().isNotEmpty) {
            packageText = '$packageText\n$fbPkgText';
          }
        }

        // Broad upper-banner fallback if tight header crops missed both name and class.
        if (namePasses.isEmpty && classPasses.isEmpty) {
          final broadBanner = enhancePencilSoftBytes(
            _cropNormalized(
              decoded,
              const NormalizedRect(
                left: 0.05,
                top: 0.04,
                width: 0.90,
                height: 0.22,
              ),
            ),
          );
          final fBanner = _tempFile('ljk_banner_fb_$stamp.jpg');
          tempFiles.add(fBanner);
          await fBanner.writeAsBytes(
            img.encodeJpg(broadBanner, quality: 92),
            flush: true,
          );
          final spBanner = await _extractSpatialIdentity(
            recognizer,
            fBanner.path,
            broadBanner.width.toDouble(),
            broadBanner.height.toDouble(),
          );
          if (spBanner.nameText.trim().isNotEmpty) {
            namePasses.add(spBanner.nameText.trim());
          }
          if (spBanner.classText.trim().isNotEmpty) {
            classPasses.add(spBanner.classText.trim());
          }
        }
      }
    } catch (_) {
      // Tetap lanjutkan ke fallback matcher agar aplikasi tidak crash
    } finally {
      try {
        await recognizer?.close();
      } catch (_) {}
      for (final f in tempFiles) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }

    // Deteksi kelas dari semua pass (voting mayoritas). Confidence kelas
    // adalah pangsa vote mayoritas; vote terbelah (<= 0.5) berarti kelas
    // tidak yakin dan hard filter tidak diterapkan (lihat
    // _matchEnsembleInternal).
    final classVotes = <String>[];
    for (final cText in [...classPasses, ...namePasses]) {
      final cls = detectClass(cText);
      if (cls != null) classVotes.add(cls);
    }
    final classVote = _majorityVote(classVotes);
    final detectedClass = classVote.detectedClass;
    final classConfidence = classVote.confidence;

    final detectedPackage =
        detectPackageFromDedicatedBox(packageText) ??
        detectPackage(classPasses.join(' ')) ??
        detectPackage(namePasses.join(' '));

    final primaryRawName = namePasses.isNotEmpty ? namePasses.first : '';
    final combinedRaw = [
      if (primaryRawName.isNotEmpty) primaryRawName,
      ?detectedClass,
      if (packageText.trim().isNotEmpty) packageText.trim(),
    ].join('\n');

    return _matchEnsembleInternal(
      rawOcrText: combinedRaw,
      namePasses: namePasses.isNotEmpty ? namePasses : classPasses,
      detectedClass: detectedClass,
      detectedPackage: detectedPackage,
      students: students,
      alreadyScannedIds: alreadyScannedIds,
      classConfidence: classConfidence,
    );
  }

  /// Crops the bottom `URAIAN` region (Essay No. 36-40) and extracts handwritten lines via ML Kit OCR.
  Future<List<String>> recognizeEssayUraian(Uint8List imageBytes) async {
    File? tempFile;
    TextRecognizer? recognizer;
    try {
      final decoded = img.decodeImage(imageBytes);
      if (decoded == null) return const <String>[];
      final crop = _cropNormalized(
        decoded,
        const NormalizedRect(left: 0.05, top: 0.65, width: 0.90, height: 0.29),
      );
      final enhanced = enhancePencilSoftBytes(crop);
      tempFile = _tempFile(
        'ljk_essay_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await tempFile.writeAsBytes(
        img.encodeJpg(enhanced, quality: 90),
        flush: true,
      );
      recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final recognized = await recognizer.processImage(
        InputImage.fromFilePath(tempFile.path),
      );
      final lines = recognized.text
          .split(RegExp(r'\r?\n'))
          .map((l) => l.trim())
          .where(
            (l) =>
                l.length >= 2 &&
                l.toUpperCase() != 'URAIAN',
          )
          .toList();
      return lines;
    } catch (_) {
      return const <String>[];
    } finally {
      try {
        await recognizer?.close();
      } catch (_) {}
      try {
        if (tempFile != null && await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
    }
  }

  File _tempFile(String name) {
    return File('${Directory.systemTemp.path}${Platform.pathSeparator}$name');
  }

  /// Memisahkan baris Nama, baris Kelas, dan mengabaikan baris Hari/Tanggal via boundingBox
  Future<_SpatialFields> _extractSpatialIdentity(
    TextRecognizer recognizer,
    String imagePath,
    double imgWidth,
    double imgHeight,
  ) async {
    final recognized = await recognizer.processImage(
      InputImage.fromFilePath(imagePath),
    );
    final nameLines = <String>[];
    final classLines = <String>[];

    // Cari posisi label "NAMA" atau "KELAS" sebagai patokan koordinat X & Y
    double? namaRightX;
    double? kelasTopY;
    double? hariTopY;

    for (final block in recognized.blocks) {
      for (final line in block.lines) {
        final up = line.text.toUpperCase();
        if (up.contains('NAMA')) {
          namaRightX = line.boundingBox.right;
        }
        if (up.contains('KELAS')) {
          kelasTopY = line.boundingBox.top;
        }
        if (up.contains('HARI') || up.contains('TANGGAL')) {
          hariTopY = line.boundingBox.top;
        }
      }
    }

    final splitY = kelasTopY != null
        ? (kelasTopY - 4.0)
        : (imgHeight * 0.48);
    final cutoffY = hariTopY != null
        ? (hariTopY - 2.0)
        : (imgHeight * 0.86);

    for (final block in recognized.blocks) {
      for (final line in block.lines) {
        final box = line.boundingBox;
        // Buang baris Hari/Tanggal di bagian paling bawah kotak header
        if (box.center.dy > cutoffY) continue;

        var text = line.text.trim();
        if (text.isEmpty) continue;

        // Jika baris berada di sebelah kiri label "Nama :", abaikan labelnya
        if (namaRightX != null && box.right <= namaRightX + 6) {
          continue;
        }

        if (box.center.dy < splitY) {
          nameLines.add(text);
        } else {
          classLines.add(text);
        }
      }
    }

    return _SpatialFields(
      nameText: nameLines.join(' '),
      classText: classLines.join(' '),
    );
  }

  /// Voting mayoritas kelas beserta confidence-nya (pangsa vote pemenang).
  ({String? detectedClass, double? confidence}) _majorityVote(
    List<String> votes,
  ) {
    if (votes.isEmpty) {
      return (detectedClass: null, confidence: null);
    }
    final counts = <String, int>{};
    for (final v in votes) {
      counts[v] = (counts[v] ?? 0) + 1;
    }
    final winner = counts.entries.reduce(
      (a, b) => a.value >= b.value ? a : b,
    );
    return (
      detectedClass: winner.key,
      confidence: winner.value / votes.length,
    );
  }

  /// Varian 1: Soft 2.2x upscale + contrast stretch (optimal untuk tulisan pulpen/pensil tegas)
  img.Image enhancePencilSoftBytes(img.Image source) {
    final w = source.width;
    final h = source.height;
    final gray = Uint8List(w * h);
    var minV = 255;
    var maxV = 0;

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final p = source.getPixel(x, y);
        final lum = img.getLuminanceRgb(p.r, p.g, p.b).round().clamp(0, 255);
        gray[y * w + x] = lum;
        if (lum < minV) minV = lum;
        if (lum > maxV) maxV = lum;
      }
    }

    final span = math.max(1, maxV - minV);
    final stretched = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = ((gray[y * w + x] - minV) * 255 / span).round().clamp(0, 255);
        final adjusted = v < 205 ? (v * 0.85).round().clamp(0, 255) : 255;
        stretched.setPixelRgb(x, y, adjusted, adjusted, adjusted);
      }
    }

    final upW = math.max(1, (w * 2.2).round());
    final upH = math.max(1, (h * 2.2).round());
    return img.copyResize(
      stretched,
      width: upW,
      height: upH,
      interpolation: img.Interpolation.cubic,
    );
  }

  /// Varian 2: Integral Adaptive Threshold + Penebalan Goresan 2B Tipis
  img.Image _enhanceAdaptiveThickBinary(img.Image source) {
    final upW = math.max(1, (source.width * 2.2).round());
    final upH = math.max(1, (source.height * 2.2).round());
    final upscaled = img.copyResize(
      source,
      width: upW,
      height: upH,
      interpolation: img.Interpolation.cubic,
    );

    final gray = Uint8List(upW * upH);
    for (var y = 0; y < upH; y++) {
      for (var x = 0; x < upW; x++) {
        final p = upscaled.getPixel(x, y);
        gray[y * upW + x] =
            img.getLuminanceRgb(p.r, p.g, p.b).round().clamp(0, 255);
      }
    }

    // Integral image untuk rata-rata lokal cepat (tahan bayangan tidak merata)
    final integral = Int32List((upW + 1) * (upH + 1));
    final stride = upW + 1;
    for (var y = 0; y < upH; y++) {
      var rowSum = 0;
      for (var x = 0; x < upW; x++) {
        rowSum += gray[y * upW + x];
        integral[(y + 1) * stride + (x + 1)] =
            integral[y * stride + (x + 1)] + rowSum;
      }
    }

    const radius = 15;
    const offsetC = 13;
    final binary = img.Image(width: upW, height: upH);
    for (var y = 0; y < upH; y++) {
      final y1 = math.max(0, y - radius);
      final y2 = math.min(upH - 1, y + radius);
      for (var x = 0; x < upW; x++) {
        final x1 = math.max(0, x - radius);
        final x2 = math.min(upW - 1, x + radius);
        final count = (x2 - x1 + 1) * (y2 - y1 + 1);
        final sum = integral[(y2 + 1) * stride + (x2 + 1)] -
            integral[y1 * stride + (x2 + 1)] -
            integral[(y2 + 1) * stride + x1] +
            integral[y1 * stride + x1];
        final localMean = sum / count;
        final v = gray[y * upW + x] < (localMean - offsetC) ? 0 : 255;
        binary.setPixelRgb(x, y, v, v, v);
      }
    }

    // Penebalan ringan 3x3 (erode dark) agar goresan pensil 2B tidak terputus
    return _morph3x3(binary, takeMin: true);
  }

  /// Varian 3: Menghapus garis horizontal / garis titik bawah kolom Nama LJK
  img.Image _suppressHorizontalBaselines(img.Image binarySrc) {
    final out = img.Image.from(binarySrc);
    final w = out.width;
    final h = out.height;
    const minRun = 50;

    for (var y = 0; y < h; y++) {
      var runStart = -1;
      for (var x = 0; x <= w; x++) {
        final isDark = x < w && out.getPixel(x, y).r.toInt() < 128;
        if (isDark) {
          if (runStart == -1) runStart = x;
        } else {
          if (runStart != -1 && (x - runStart) >= minRun) {
            for (var lx = runStart; lx < x; lx++) {
              out.setPixelRgb(lx, y, 255, 255, 255);
            }
          }
          runStart = -1;
        }
      }
    }
    return out;
  }

  /// Fallback enhancement dengan morphological closing.
  img.Image enhancePencilCropBytes(img.Image source) {
    final w = source.width;
    final h = source.height;
    final gray = Uint8List(w * h);
    var minV = 255;
    var maxV = 0;

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final p = source.getPixel(x, y);
        final lum = img.getLuminanceRgb(p.r, p.g, p.b).round().clamp(0, 255);
        gray[y * w + x] = lum;
        if (lum < minV) minV = lum;
        if (lum > maxV) maxV = lum;
      }
    }

    final span = math.max(1, maxV - minV);
    final stretched = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = ((gray[y * w + x] - minV) * 255 / span).round().clamp(0, 255);
        final adjusted = v < 190 ? (v * 0.78).round().clamp(0, 255) : 255;
        stretched.setPixelRgb(x, y, adjusted, adjusted, adjusted);
      }
    }

    final upW = math.max(1, (w * 1.5).round());
    final upH = math.max(1, (h * 1.5).round());
    final upscaled = img.copyResize(
      stretched,
      width: upW,
      height: upH,
      interpolation: img.Interpolation.cubic,
    );

    final eroded = _morph3x3(upscaled, takeMin: true);
    return _morph3x3(eroded, takeMin: false);
  }

  img.Image _morph3x3(img.Image src, {required bool takeMin}) {
    final w = src.width;
    final h = src.height;
    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      final ym = math.max(0, y - 1);
      final yp = math.min(h - 1, y + 1);
      for (var x = 0; x < w; x++) {
        final xm = math.max(0, x - 1);
        final xp = math.min(w - 1, x + 1);
        var best = takeMin ? 255 : 0;
        for (var yy = ym; yy <= yp; yy++) {
          for (var xx = xm; xx <= xp; xx++) {
            final v = src.getPixel(xx, yy).r.toInt();
            if (takeMin ? v < best : v > best) {
              best = v;
            }
          }
        }
        out.setPixelRgb(x, y, best, best, best);
      }
    }
    return out;
  }

  img.Image _cropNormalized(img.Image source, NormalizedRect rect) {
    final x = (source.width * rect.left).round().clamp(0, source.width - 1);
    final y = (source.height * rect.top).round().clamp(0, source.height - 1);
    final w = math.max(
      1,
      math.min((source.width * rect.width).round(), source.width - x),
    );
    final h = math.max(
      1,
      math.min((source.height * rect.height).round(), source.height - y),
    );
    return img.copyCrop(source, x: x, y: y, width: w, height: h);
  }

  /// Ekstrak kode kelas (`X E.1`..`X E.6`) dari teks OCR tulisan tangan.
  String? detectClass(String ocrText) {
    final match = _classRegex.firstMatch(ocrText);
    if (match == null) return null;
    final rawChar = match.group(1)?.toUpperCase();
    if (rawChar == null) return null;

    final digit = switch (rawChar) {
      '1' || 'I' || 'L' || '|' => '1',
      '2' || 'Z' => '2',
      '3' => '3',
      '4' || 'A' || 'Q' => '4',
      '5' || 'S' => '5',
      '6' || 'G' || 'B' => '6',
      _ => null,
    };
    if (digit == null) return null;
    return 'X E.$digit';
  }

  ExamPackage? detectPackageFromDedicatedBox(String packageBoxText) {
    final full = detectPackage(packageBoxText);
    if (full != null) return full;
    for (final line in packageBoxText.split(RegExp(r'\r?\n'))) {
      final m = _isolatedPackageLetterRegex.firstMatch(line);
      if (m != null) {
        return m.group(1)?.toUpperCase() == 'B'
            ? ExamPackage.tipeB
            : ExamPackage.tipeA;
      }
    }
    return null;
  }

  ExamPackage? detectPackage(String ocrText) {
    final normalized = ocrText.replaceAll('\n', ' ');
    final match = _packageRegex.firstMatch(normalized);
    if (match != null) {
      final code = match.group(1)?.toUpperCase();
      if (code == 'B') return ExamPackage.tipeB;
      if (code == 'A') return ExamPackage.tipeA;
    }
    final noisy = RegExp(
      r'\b(?:TIPE|PAKET)\s*(?:SOAL)?\s*[:\-\.\[\]\(\)\s]*([AB8])',
      caseSensitive: false,
    ).firstMatch(normalized);
    if (noisy != null) {
      final code = noisy.group(1)?.toUpperCase();
      if (code == 'B' || code == '8') return ExamPackage.tipeB;
      if (code == 'A') return ExamPackage.tipeA;
    }
    return null;
  }

  /// Mode B: Pencocokan berdasarkan grid bulatan identitas OMR.
  OcrMatchResult matchFromIdentityGrid({
    required IdentityGridReadResult gridResult,
    required List<Student> students,
  }) {
    if (students.isEmpty) {
      return OcrMatchResult(
        matchedStudent: null,
        detectedClass: gridResult.detectedClass,
        detectedPackage: gridResult.detectedPackage,
        confidence: 0.0,
        rawOcrText: gridResult.summaryText,
        topCandidates: const <Student>[],
      );
    }

    final detectedClass = gridResult.detectedClass;
    final detectedAbsen = gridResult.detectedAbsen;
    final detectedPackage = gridResult.detectedPackage;
    final letters = _normalizeLetters(gridResult.detectedNameLetters);

    final pool = detectedClass != null
        ? students.where((s) => s.kelas == detectedClass).toList()
        : students;
    final searchPool = pool.isNotEmpty ? pool : students;

    if (detectedClass != null && detectedAbsen != null) {
      final exactList = searchPool
          .where((s) => s.noAbsen == detectedAbsen)
          .toList();
      if (exactList.isNotEmpty) {
        // Absen unik di dalam satu kelas; bila data ganda, pilih yang
        // deterministik (kelas, absen, id), bukan posisi di list input.
        exactList.sort((a, b) => a.compareTo(b));
        final candidate = exactList.first;
        var conf = 0.92;
        if (letters.isNotEmpty) {
          final prefixTarget = _normalizeLetters(candidate.nama);
          final compareLen = math.min(letters.length, prefixTarget.length);
          final sim = _normalizedLevenshtein(
            letters.substring(0, compareLen),
            prefixTarget.substring(0, compareLen),
          );
          conf = sim >= 0.55 ? (0.85 + sim * 0.14).clamp(0.0, 0.99) : 0.78;
        }
        return OcrMatchResult(
          matchedStudent: candidate,
          detectedClass: detectedClass,
          detectedPackage: detectedPackage,
          confidence: conf,
          rawOcrText: gridResult.summaryText,
          topCandidates: [candidate],
          candidateScores: <String, double>{candidate.id: conf},
          // Absen + kelas mengidentifikasi satu siswa secara unik, jadi
          // ini satu-satunya jalur Mode B yang diterima tanpa margin.
          // (Mode B dipertahankan untuk revisi formulir mendatang; formulir
          // saat ini tidak punya absen, jadi jalur ini tidak terpakai.)
          classConfidence: detectedClass != null ? 1.0 : null,
          margin: 0.0,
        );
      }
    }

    if (letters.isNotEmpty) {
      final scored = <_ScoredStudent>[];
      for (final student in searchPool) {
        final target = _normalizeLetters(student.nama);
        final prefix = target.length > letters.length
            ? target.substring(0, letters.length)
            : target;
        final sPrefix = _normalizedLevenshtein(letters, prefix);
        final sFull = _ensembleSimilarity(letters, target);
        final absenBoost =
            (detectedAbsen != null && student.noAbsen == detectedAbsen)
                ? 0.15
                : 0.0;
        final score = (math.max(sPrefix, sFull) + absenBoost).clamp(0.0, 1.0);
        scored.add(_ScoredStudent(student, score));
      }
      // Mode B tidak punya token nama (hanya huruf grid), jadi token gate
      // tidak berlaku di sini; yang berlaku adalah skor + margin yang sama.
      scored.sort(_compareScored);
      final top = scored.take(3).toList();
      final best = top.first;
      final secondScore = top.length > 1 ? top[1].score : 0.0;
      final margin = best.score - secondScore;
      final accepted =
          best.score >= kAcceptScore && margin >= kMinMargin;
      return OcrMatchResult(
        matchedStudent: accepted ? best.student : null,
        detectedClass: detectedClass,
        detectedPackage: detectedPackage,
        confidence: best.score,
        rawOcrText: gridResult.summaryText,
        topCandidates: top.map((e) => e.student).toList(),
        candidateScores: {for (final e in top) e.student.id: e.score},
        classConfidence: detectedClass != null ? 1.0 : null,
        margin: margin,
      );
    }

    // Grid kosong/tidak terbaca: jangan pernah menebak siswa pertama.
    // topCandidates hanya daftar konfirmasi manual (urut deterministik),
    // bukan hasil match.
    final deterministicPool = [...searchPool]
      ..sort((a, b) => a.compareTo(b));
    return OcrMatchResult(
      matchedStudent: null,
      detectedClass: detectedClass,
      detectedPackage: detectedPackage,
      confidence: 0.0,
      rawOcrText: gridResult.summaryText,
      topCandidates: deterministicPool.take(3).toList(),
      classConfidence: detectedClass != null ? 1.0 : null,
      margin: 0.0,
    );
  }

  OcrMatchResult matchFromSeparateTexts({
    required String nameText,
    required String classText,
    String packageText = '',
    required List<Student> students,
    Set<String> alreadyScannedIds = const <String>{},
  }) {
    final combinedRaw = [nameText.trim(), classText.trim(), packageText.trim()]
        .where((s) => s.isNotEmpty)
        .join('\n');
    final detectedClass = detectClass(classText) ?? detectClass(nameText);
    final detectedPackage =
        detectPackageFromDedicatedBox(packageText) ??
        detectPackage(classText) ??
        detectPackage(nameText);

    return _matchEnsembleInternal(
      rawOcrText: combinedRaw,
      namePasses: [if (nameText.trim().isNotEmpty) nameText else classText],
      detectedClass: detectedClass,
      detectedPackage: detectedPackage,
      students: students,
      alreadyScannedIds: alreadyScannedIds,
      // Kelas dari teks eksplisit (satu sumber, tanpa vote bertentangan).
      classConfidence: detectedClass != null ? 1.0 : null,
    );
  }

  OcrMatchResult matchFromRawText(
    String rawOcrText,
    List<Student> students, {
    Set<String> alreadyScannedIds = const <String>{},
  }) {
    final detectedClass = detectClass(rawOcrText);
    return _matchEnsembleInternal(
      rawOcrText: rawOcrText,
      namePasses: [rawOcrText],
      detectedClass: detectedClass,
      detectedPackage: detectPackage(rawOcrText),
      students: students,
      alreadyScannedIds: alreadyScannedIds,
      classConfidence: detectedClass != null ? 1.0 : null,
    );
  }

  /// Pencocokan Ensemble dengan smart identity (Part A):
  /// 1. Class-first hard filter — bila kelas terdeteksi dengan cukup yakin,
  ///    kandidat hanya 36 siswa kelas itu; bila deteksi kelas tidak yakin
  ///    ([classConfidence] <= 0.5) atau tidak ada kelas, seluruh siswa dicek.
  /// 2. Token gate — pemenang harus didukung >= 2 token nama yang cocok
  ///    atau cakupan token >= 60%; satu token/inisial saja tidak pernah cukup.
  /// 3. Acceptance gate — hanya diterima bila skor >= 0.68 DAN margin
  ///    terhadap kandidat kedua >= 0.08; selain itu
  ///    [OcrMatchResult.matchedStudent] bernilai null (tidak pernah
  ///    fallback ke siswa pertama di list).
  /// 4. Urutan deterministik — skor desc, lalu [Student.compareTo]
  ///    (kelas, no absen, id), bukan posisi mentah di list input.
  /// 5. Tidak ada penalti "sudah discan": [alreadyScannedIds] dipertahankan
  ///    di signature demi kompatibilitas API, tetapi sengaja tidak dipakai
  ///    untuk menurunkan skor — scan ulang eksplisit tidak boleh
  ///    mendemosikan siswa yang benar. Tidak ada mode "next unscanned" di
  ///    service ini, jadi penalti 0.86 dihapus, bukan dipindah.
  OcrMatchResult _matchEnsembleInternal({
    required String rawOcrText,
    required List<String> namePasses,
    required String? detectedClass,
    required ExamPackage? detectedPackage,
    required List<Student> students,
    Set<String> alreadyScannedIds = const <String>{},
    double? classConfidence,
  }) {
    if (students.isEmpty) {
      return OcrMatchResult(
        matchedStudent: null,
        detectedClass: detectedClass,
        detectedPackage: detectedPackage,
        confidence: 0.0,
        rawOcrText: rawOcrText,
        topCandidates: const <Student>[],
        classConfidence: classConfidence,
        margin: 0.0,
      );
    }

    // 1. Cek koreksi manual yang dipelajari (in-memory + persisted).
    // Hanya kunci dengan >= 3 token yang dihormati — kunci pendek tidak
    // cukup spesifik untuk mengesampingkan pencocokan fuzzy.
    for (final pass in namePasses) {
      final normKey = _normalizeOcrNameTokens(pass.toUpperCase());
      final tokenCount =
          normKey.split(' ').where((t) => t.isNotEmpty).length;
      if (tokenCount < 3) continue;
      final learnedId = _learnedCorrections[normKey];
      if (learnedId != null) {
        final found = students.where((s) => s.id == learnedId).firstOrNull;
        if (found != null) {
          return OcrMatchResult(
            matchedStudent: found,
            detectedClass: detectedClass ?? found.kelas,
            detectedPackage: detectedPackage,
            confidence: 0.99,
            rawOcrText: rawOcrText,
            topCandidates: [found],
            candidateScores: {found.id: 0.99},
            classConfidence: classConfidence,
            margin: 0.99,
          );
        }
      }
    }

    // 2. Bangun kandidat teks nama bersih dari seluruh pass
    final allCandidates = <String>{};
    for (final pass in namePasses) {
      allCandidates.addAll(_buildNameCandidates(pass));
    }

    // Class-first hard filter (poin 1). `classConfidence == null` berarti
    // deteksi berasal dari satu sumber eksplisit (matchFromRawText /
    // matchFromSeparateTexts) tanpa vote yang bertentangan, jadi kelas
    // dianggap cukup yakin. Di recognizeAndMatch, confidence adalah
    // pangsa vote mayoritas; <= 0.5 berarti vote terbelah -> tidak yakin.
    final effectiveClassConfidence =
        classConfidence ?? (detectedClass != null ? 1.0 : null);
    final classCertain = detectedClass != null &&
        (classConfidence == null || classConfidence > 0.5);
    final filtered = classCertain
        ? students.where((s) => s.kelas == detectedClass).toList()
        : students;
    final searchPool = filtered.isNotEmpty ? filtered : students;

    if (allCandidates.isEmpty) {
      // Tidak ada teks nama yang bisa dipakai: jangan pernah menebak siswa.
      // topCandidates hanyalah 3 siswa pertama menurut urutan deterministik
      // (kelas, absen, id) untuk konfirmasi manual guru.
      final deterministic = [...searchPool]
        ..sort((a, b) => a.compareTo(b));
      final top = deterministic.take(3).toList();
      return OcrMatchResult(
        matchedStudent: null,
        detectedClass: detectedClass,
        detectedPackage: detectedPackage,
        confidence: 0.0,
        rawOcrText: rawOcrText,
        topCandidates: top,
        classConfidence: effectiveClassConfidence,
        margin: 0.0,
      );
    }

    // 3. Evaluasi kandidat di searchPool (36 siswa bila kelas yakin,
    //    216 siswa bila kelas tidak terdeteksi / tidak yakin).
    // Soft class boosting (+0.16) dihapus: kelas kini hard filter, bukan bonus.
    final scored = <_ScoredStudent>[];
    for (final student in searchPool) {
      final normalizedStudent = _normalizeLetters(student.nama);
      var strongHitCount = 0;
      _NameScore? bestMultiToken;
      _NameScore? bestSingleToken;

      for (final candidate in allCandidates) {
        final nameScore = _scoreName(candidate, normalizedStudent);
        if (nameScore.score >= 0.65) strongHitCount++;
        if (nameScore.queryTokens >= 2) {
          if (bestMultiToken == null ||
              nameScore.score > bestMultiToken.score) {
            bestMultiToken = nameScore;
          }
        } else {
          if (bestSingleToken == null ||
              nameScore.score > bestSingleToken.score) {
            bestSingleToken = nameScore;
          }
        }
      }

      // Bukti multi-token diutamakan: skor dari kandidat satu token tidak
      // boleh mengalahkan bacaan nama multi-token untuk siswa yang sama.
      final chosen = bestMultiToken ?? bestSingleToken;
      if (chosen == null) continue;
      var finalScore = chosen.score;

      // Bonus konsensus jika beberapa kandidat/pass sama-sama cocok
      if (strongHitCount >= 2 && finalScore > 0.40) {
        finalScore = math.min(1.0, finalScore + 0.04);
      }

      // (Dihapus, poin 5) Penalti 0.86 untuk siswa yang sudah discan:
      // scan ulang eksplisit harus mendapat skor yang sama seperti scan
      // pertama, jadi alreadyScannedIds sengaja tidak dipakai di sini.

      scored.add(_ScoredStudent(student, finalScore, chosen));
    }

    scored.sort(_compareScored);
    final top = scored.take(3).toList();
    if (top.isEmpty) {
      return OcrMatchResult(
        matchedStudent: null,
        detectedClass: detectedClass,
        detectedPackage: detectedPackage,
        confidence: 0.0,
        rawOcrText: rawOcrText,
        topCandidates: const <Student>[],
        classConfidence: effectiveClassConfidence,
        margin: 0.0,
      );
    }

    final best = top.first;
    final secondScore = top.length > 1 ? top[1].score : 0.0;
    final margin = best.score - secondScore;
    final tokenGatePass = best.nameScore?.passesTokenGate ?? false;
    final accepted = tokenGatePass &&
        best.score >= kAcceptScore &&
        margin >= kMinMargin;
    // Bila token gate gagal, confidence diturunkan: skor mentah kemiripan
    // satu token bisa tinggi, tetapi keputusan pencocokannya tidak bisa
    // dipercaya — hasilnya harus terbaca sebagai "unknown", bukan nyaris cocok.
    final confidence = accepted
        ? best.score
        : (tokenGatePass ? best.score : best.score * 0.4);

    return OcrMatchResult(
      matchedStudent: accepted ? best.student : null,
      detectedClass: detectedClass,
      detectedPackage: detectedPackage,
      confidence: confidence,
      rawOcrText: rawOcrText,
      topCandidates: top.map((e) => e.student).toList(),
      candidateScores: {for (final e in top) e.student.id: e.score},
      classConfidence: effectiveClassConfidence,
      margin: margin,
    );
  }

  List<String> _buildNameCandidates(String rawOcrText) {
    final lines = rawOcrText.split(RegExp(r'\r?\n'));
    final candidates = <String>[];
    final cleanedLines = <String>[];

    for (final line in lines) {
      var work = line.toUpperCase();
      if (RegExp(r'\b\d{1,2}\s*[-/]\s*\d{1,2}\s*[-/]\s*\d{2,4}\b').hasMatch(work)) {
        continue;
      }
      work = work.replaceAll(_classRegex, ' ');
      work = work.replaceAll(_packageRegex, ' ');
      if (work.contains(':')) {
        final parts = work.split(':');
        if (parts.length >= 2 && parts.last.trim().isNotEmpty) {
          work = parts.sublist(1).join(' ');
        }
      }
      final normalized = _normalizeOcrNameTokens(work);
      if (normalized.length >= 3) {
        candidates.add(normalized);
        cleanedLines.add(normalized);
      }
    }

    for (var i = 0; i + 1 < cleanedLines.length; i++) {
      final pair = '${cleanedLines[i]} ${cleanedLines[i + 1]}'.trim();
      if (pair.length >= 4) {
        candidates.add(pair);
      }
    }
    if (cleanedLines.length >= 2 && cleanedLines.length <= 4) {
      candidates.add(cleanedLines.join(' '));
    }

    return candidates.toSet().toList();
  }

  String _normalizeOcrNameTokens(String input) {
    // Strip pure-digit tokens (e.g. "12345") before substituting 0/1/5/8 -> O/I/S/B.
    final withoutPureDigits = input
        .split(RegExp(r'\s+'))
        .where((tok) => RegExp(r'[A-Z]').hasMatch(tok))
        .join(' ');
    final mapped = withoutPureDigits
        .replaceAll('0', 'O')
        .replaceAll('1', 'I')
        .replaceAll('5', 'S')
        .replaceAll('8', 'B')
        .replaceAll('|', 'I');
    final lettersOnly = mapped.replaceAll(RegExp(r'[^A-Z\s]'), ' ');
    final tokens = lettersOnly
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty && !_headerStopWords.contains(t))
        .toList();
    return tokens.join(' ');
  }

  String _normalizeLetters(String input) {
    return input
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Normalisasi fonetik ejaan nama Indonesia (tahan variasi DH/D, KH/K, SY/S, huruf ganda)
  String _indonesianPhonetic(String word) {
    var w = word.toUpperCase();
    w = w
        .replaceAll('PH', 'F')
        .replaceAll('DH', 'D')
        .replaceAll('TH', 'T')
        .replaceAll('KH', 'K')
        .replaceAll('SY', 'S')
        .replaceAll('SH', 'S')
        .replaceAll('DJ', 'J')
        .replaceAll('TJ', 'C')
        .replaceAll('OE', 'U')
        .replaceAll('V', 'F')
        .replaceAll('Z', 'S')
        .replaceAll('Q', 'K');
    return w.replaceAll(RegExp(r'([A-Z])\1+'), r'$1');
  }

  /// Skor kemiripan nama Indonesia (Token/Inisial + Jaro-Winkler + Bigram + Fonetik).
  /// Wrapper atas [_scoreName] untuk pemakaian yang hanya butuh skornya
  /// (mis. Mode B huruf grid).
  double _ensembleSimilarity(String query, String target) {
    return _scoreName(query, target).score;
  }

  /// Penilaian lengkap satu bacaan nama OCR terhadap satu nama siswa,
  /// termasuk jumlah token yang cocok untuk token gate (Part A).
  _NameScore _scoreName(String query, String target) {
    if (query.isEmpty || target.isEmpty) {
      // Sama seperti _ensembleSimilarity semula: input kosong = skor 0.
      return const _NameScore(score: 0.0, matchedTokens: 0, queryTokens: 0);
    }
    if (query == target) {
      final tokenCount =
          query.split(' ').where((t) => t.isNotEmpty).length;
      return _NameScore(
        score: 1.0,
        matchedTokens: tokenCount,
        queryTokens: tokenCount,
      );
    }

    final qTokens = query.split(' ').where((t) => t.isNotEmpty).toList();
    final tTokens = target.split(' ').where((t) => t.isNotEmpty).toList();
    if (qTokens.isEmpty || tTokens.isEmpty) {
      return _NameScore(
        score: _jaroWinkler(query, target),
        matchedTokens: 0,
        queryTokens: qTokens.length,
      );
    }

    var totalTokenScore = 0.0;
    var lastMatchedIdx = -1;
    var orderMatches = 0;
    var matchedTokens = 0;

    for (final qt in qTokens) {
      var bestTokenSim = 0.0;
      var bestIdx = -1;
      final qPhon = _indonesianPhonetic(qt);

      for (var i = 0; i < tTokens.length; i++) {
        final tt = tTokens[i];
        final tPhon = _indonesianPhonetic(tt);
        double sim;

        // Tangani inisial / singkatan (contoh: "M" -> "MUHAMMAD", "R" -> "ROSHADI")
        if (qt.length <= 3 && tt.startsWith(qt)) {
          sim = 0.92;
        } else if ((qt == 'MOH' || qt == 'MUH') && tt.startsWith('MUHAMMAD')) {
          sim = 0.94;
        } else {
          final jw = _jaroWinkler(qt, tt);
          final bg = _bigramDice(qt, tt);
          final ph = _jaroWinkler(qPhon, tPhon);
          sim = (jw * 0.45) + (bg * 0.25) + (ph * 0.30);
        }

        if (sim > bestTokenSim) {
          bestTokenSim = sim;
          bestIdx = i;
        }
      }

      if (bestTokenSim >= 0.72 && bestIdx > lastMatchedIdx) {
        orderMatches++;
        lastMatchedIdx = bestIdx;
      }
      // Token dihitung "cocok" hanya bila panjangnya >= 2 huruf dan
      // kemiripannya >= 0.72: inisial satu huruf tidak pernah dihitung.
      if (qt.length >= 2 && bestTokenSim >= 0.72) {
        matchedTokens++;
      }
      totalTokenScore += bestTokenSim;
    }

    final avgTokenCoverage = totalTokenScore / qTokens.length;
    final fullJw = _jaroWinkler(query, target);
    final orderBonus = (orderMatches / qTokens.length) * 0.08;

    final blended =
        (avgTokenCoverage * 0.72) + (fullJw * 0.20) + orderBonus;

    // Jika siswa menulis nama depan & tengah dengan sangat jelas meski nama belakang disingkat
    if (qTokens.length >= 2 && avgTokenCoverage >= 0.86) {
      final score =
          math.max(blended, 0.82 * avgTokenCoverage).clamp(0.0, 1.0);
      return _NameScore(
        score: score,
        matchedTokens: matchedTokens,
        queryTokens: qTokens.length,
      );
    }
    return _NameScore(
      score: blended.clamp(0.0, 1.0),
      matchedTokens: matchedTokens,
      queryTokens: qTokens.length,
    );
  }

  double _bigramDice(String s1, String s2) {
    if (s1 == s2) return 1.0;
    if (s1.length < 2 || s2.length < 2) return 0.0;

    final bigrams1 = <String>{};
    for (var i = 0; i < s1.length - 1; i++) {
      bigrams1.add(s1.substring(i, i + 2));
    }

    var matches = 0;
    for (var i = 0; i < s2.length - 1; i++) {
      if (bigrams1.contains(s2.substring(i, i + 2))) matches++;
    }
    return (2.0 * matches) / ((s1.length - 1) + (s2.length - 1));
  }

  double _jaroWinkler(String s1, String s2) {
    if (s1 == s2) return 1.0;
    final len1 = s1.length;
    final len2 = s2.length;
    if (len1 == 0 || len2 == 0) return 0.0;

    final matchDistance = math.max(0, (math.max(len1, len2) ~/ 2) - 1);
    final s1Matches = List<bool>.filled(len1, false);
    final s2Matches = List<bool>.filled(len2, false);

    var matches = 0;
    for (var i = 0; i < len1; i++) {
      final start = math.max(0, i - matchDistance);
      final end = math.min(i + matchDistance + 1, len2);
      for (var j = start; j < end; j++) {
        if (s2Matches[j] || s1[i] != s2[j]) continue;
        s1Matches[i] = true;
        s2Matches[j] = true;
        matches++;
        break;
      }
    }
    if (matches == 0) return 0.0;

    var transpositions = 0.0;
    var k = 0;
    for (var i = 0; i < len1; i++) {
      if (!s1Matches[i]) continue;
      while (!s2Matches[k]) {
        k++;
      }
      if (s1[i] != s2[k]) transpositions++;
      k++;
    }

    final jaro = ((matches / len1) +
            (matches / len2) +
            ((matches - transpositions / 2.0) / matches)) /
        3.0;

    var prefix = 0;
    for (var i = 0; i < math.min(4, math.min(len1, len2)); i++) {
      if (s1[i] == s2[i]) {
        prefix++;
      } else {
        break;
      }
    }
    return jaro + (prefix * 0.1 * (1.0 - jaro));
  }

  double _normalizedLevenshtein(String a, String b) {
    final maxLen = math.max(a.length, b.length);
    if (maxLen == 0) return 1.0;
    return 1.0 - (_levenshteinDistance(a, b) / maxLen);
  }

  int _levenshteinDistance(String a, String b) {
    final m = a.length;
    final n = b.length;
    if (m == 0) return n;
    if (n == 0) return m;

    var prev = List<int>.generate(n + 1, (j) => j);
    var curr = List<int>.filled(n + 1, 0);

    for (var i = 1; i <= m; i++) {
      curr[0] = i;
      final aChar = a.codeUnitAt(i - 1);
      for (var j = 1; j <= n; j++) {
        final cost = aChar == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }
}

class _ScoredStudent {
  const _ScoredStudent(this.student, this.score, [this.nameScore]);

  final Student student;
  final double score;

  /// Penilaian nama yang menghasilkan [score] (null untuk skor Mode B
  /// huruf grid, yang tidak punya token nama).
  final _NameScore? nameScore;
}

/// Urutan deterministik kandidat: skor desc, lalu [Student.compareTo]
/// (kelas, no absen, id) — tidak pernah posisi mentah di list input.
int _compareScored(_ScoredStudent a, _ScoredStudent b) {
  final byScore = b.score.compareTo(a.score);
  if (byScore != 0) return byScore;
  return a.student.compareTo(b.student);
}

/// Hasil penilaian satu bacaan nama OCR terhadap satu nama siswa.
class _NameScore {
  const _NameScore({
    required this.score,
    required this.matchedTokens,
    required this.queryTokens,
  });

  final double score;

  /// Jumlah token bacaan (panjang >= 2, kemiripan >= 0.72) yang cocok
  /// dengan token nama siswa.
  final int matchedTokens;

  /// Jumlah token pada bacaan nama OCR.
  final int queryTokens;

  /// Cakupan token yang cocok terhadap seluruh token bacaan.
  double get coverage =>
      queryTokens == 0 ? 0.0 : matchedTokens / queryTokens;

  /// Token gate (Part A): bacaan harus punya >= 2 token DAN minimal
  /// 2 token cocok ATAU cakupan >= 60%. Satu token/inisial saja
  /// tidak pernah cukup, berapa pun skor kemiripannya.
  bool get passesTokenGate =>
      queryTokens >= 2 &&
      (matchedTokens >= OcrMatcherService.kMinMatchedTokens ||
          coverage >= OcrMatcherService.kMinTokenCoverage);
}

class _SpatialFields {
  const _SpatialFields({required this.nameText, required this.classText});

  final String nameText;
  final String classText;
}