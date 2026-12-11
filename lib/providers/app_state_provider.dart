import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/answer_key_model.dart';
import '../models/layout_config_model.dart';
import '../models/scan_result_model.dart';
import '../models/student_model.dart';
import '../services/ocr_matcher_service.dart';
import '../services/omr_processor_service.dart';
import '../services/storage_service.dart';

/// Filter mode for student progress list on the Recap screen.
enum ScanFilterMode {
  all('Semua'),
  scannedOnly('Sudah Discan'),
  unscannedOnly('Belum Discan');

  const ScanFilterMode(this.label);

  final String label;
}

/// Minimum OCR confidence for an identity to be accepted without an explicit
/// teacher pick. Below this the student is "unknown", never a guessed default.
const double kIdentityConfidenceThreshold = 0.68;

/// Minimum gap between the best and second-best candidate scores for an
/// identity to be accepted without an explicit teacher pick.
const double kIdentityMarginThreshold = 0.08;

/// Transient result passed from ScannerScreen to ScanResultScreen before saving.
///
/// The identified student is nullable on purpose: when OCR cannot identify
/// the sheet confidently, [selectedStudent] is null and the draft must not be
/// saved until the teacher picks a student. It never defaults to
/// `students.first` (previously Aditya / XE1_01).
class PendingScanDraft {
  PendingScanDraft({
    required this.ocrMatch,
    required this.omrResult,
    this.selectedStudent,
    required this.packageType,
    required this.originalImageBytes,
    this.detectedSheetPackage,
    ExamPackage? manualTogglePackage,
    this.essayOcrLines = const <String>[],
    this.isRescan = false,
  }) : manualTogglePackage = manualTogglePackage ?? packageType;

  final OcrMatchResult ocrMatch;
  final OmrProcessingResult omrResult;

  /// Identified student, or null when OCR could not identify one confidently.
  final Student? selectedStudent;
  final ExamPackage packageType;
  final Uint8List originalImageBytes;
  final ExamPackage? detectedSheetPackage;
  final ExamPackage manualTogglePackage;
  final List<String> essayOcrLines;

  /// Hint only: true when the identified student already has a saved result,
  /// i.e. saving this draft would overwrite it (re-scan). No score penalty
  /// is applied for re-scans anywhere in this provider.
  final bool isRescan;

  bool get isPackageAutoDetected => detectedSheetPackage != null;

  /// True when the sheet's detected package disagrees with the teacher's
  /// manual toggle. Grading NEVER follows the detected package silently:
  /// [packageType] stays on the manual toggle until the teacher confirms
  /// the switch on the result screen (see `ScanResultScreen` conflict
  /// banner). Previously this disagreement silently re-graded the sheet
  /// with the detected key and flipped the global toggle, so a Type A
  /// sheet was graded with the Type B key and vice versa.
  bool get hasPackageConflict =>
      detectedSheetPackage != null &&
      detectedSheetPackage != manualTogglePackage;

  /// Legacy alias of [hasPackageConflict], kept for API compatibility.
  /// No automatic adjustment happens anymore: a disagreement is only
  /// flagged for teacher confirmation, never applied silently.
  bool get wasPackageAutoAdjusted => hasPackageConflict;

  // ---- OCR decision log: raw text, top-3 candidates + scores, margin, class ----

  /// Raw OCR text the identity decision was made from.
  String get rawOcrText => ocrMatch.rawOcrText;

  /// Class detected from the sheet header, if any.
  String? get detectedClass => ocrMatch.detectedClass;

  /// Top-3 candidate students, best first (empty when OCR read nothing).
  List<Student> get topCandidates => ocrMatch.topCandidates;

  /// Candidate scores by student id (0.0-1.0), as reported by the matcher.
  Map<String, double> get topCandidateScores => ocrMatch.candidateScores;

  /// Score of [student] in the OCR decision, or null when the matcher did
  /// not score this student (e.g. grid fallbacks list unscored pool members).
  double? scoreFor(Student student) => ocrMatch.candidateScores[student.id];

  /// Gap between the best and second-best candidate scores.
  ///
  /// A single scored candidate has no competitor (margin 1.0); no scored
  /// candidate at all means no usable evidence (margin 0.0).
  static double marginFor(OcrMatchResult match) {
    final scores = match.candidateScores.values.toList()
      ..sort((a, b) => b.compareTo(a));
    if (scores.isEmpty) return 0.0;
    if (scores.length == 1) return 1.0;
    return (scores[0] - scores[1]).clamp(0.0, 1.0);
  }

  /// Margin of this draft's OCR decision (see [marginFor]).
  double get ocrMargin => marginFor(ocrMatch);

  /// True when OCR identified a student confidently: a match exists with
  /// confidence >= 0.68 and a top-2 margin >= 0.08.
  ///
  /// NOTE: the matcher now returns null below the acceptance gate, and
  /// this provider re-checks confidence + margin as defence in depth.
  /// [selectedStudent] is only ever that confident match.
  bool get hasConfidentIdentity =>
      ocrMatch.matchedStudent != null &&
      ocrMatch.confidence >= kIdentityConfidenceThreshold &&
      ocrMargin >= kIdentityMarginThreshold;

  /// True when a student has been identified for this draft.
  bool get hasIdentifiedStudent => selectedStudent != null;

  /// True when OCR did not identify the student confidently and the teacher
  /// must confirm/pick the student explicitly before saving.
  bool get requiresManualStudentConfirmation => !hasConfidentIdentity;

  /// A draft with no identified student must not be saved (and never as a
  /// fallback student). The result screen disables saving until a pick.
  bool get canSave => selectedStudent != null;

  ScanResult toScanResult() {
    final student = selectedStudent;
    if (student == null) {
      throw StateError(
        'Tidak dapat menyimpan: siswa belum teridentifikasi. '
        'Pilih siswa terlebih dahulu.',
      );
    }
    return ScanResult(
      studentId: student.id,
      nama: student.nama,
      kelas: student.kelas,
      noAbsen: student.noAbsen,
      packageType: packageType,
      pgBiasa: omrResult.pgBiasa,
      pgKompleks: omrResult.pgKompleks,
      benarSalah: omrResult.benarSalah,
      menjodohkan: omrResult.menjodohkan,
      scannedAt: DateTime.now(),
      ocrConfidence: ocrMatch.confidence,
      details: omrResult.details,
      usedOpenCv: omrResult.usedOpenCv,
      warpPath: omrResult.warpPath,
      engineFallback: omrResult.engineFallback,
    );
  }
}

/// Centralized ChangeNotifier managing students, answer keys, layout config,
/// scan progress, and OMR/OCR runs.
class AppStateProvider extends ChangeNotifier {
  AppStateProvider({
    StorageService? storageService,
    OcrMatcherService? ocrMatcherService,
    OmrProcessorService? omrProcessorService,
  })  : _storageService = storageService ?? StorageService(),
        _ocrMatcherService = ocrMatcherService ??
            OcrMatcherService(
              // Same instance when one was injected; otherwise a second
              // file-based StorageService pointing at the same on-disk
              // file, so learned OCR corrections still persist.
              storageService: storageService ?? StorageService(),
            ),
        _omrProcessorService = omrProcessorService ?? OmrProcessorService();

  final StorageService _storageService;
  final OcrMatcherService _ocrMatcherService;
  final OmrProcessorService _omrProcessorService;

  List<Student> _students = const <Student>[];
  AnswerKeyConfig _answerKeyConfig = AnswerKeyConfig.defaults();
  LayoutConfig _layoutConfig = LayoutConfig.defaults();
  Map<String, ScanResult> _scanHistory = <String, ScanResult>{};
  ExamPackage _activePackage = ExamPackage.tipeA;
  bool _isInitialized = false;
  bool _isLoading = false;
  bool _isProcessingScan = false;
  bool _hasUnsavedSettingsChanges = false;
  bool _hasSeenTutorial = false;
  int _processingStep = 0;
  String _processingStageMessage = '';
  String? _errorMessage;

  List<Student> get students => _students;
  AnswerKeyConfig get answerKeyConfig => _answerKeyConfig;
  LayoutConfig get layoutConfig => _layoutConfig;
  Map<String, ScanResult> get scanHistory =>
      Map<String, ScanResult>.unmodifiable(_scanHistory);
  ExamPackage get activePackage => _activePackage;
  bool get isInitialized => _isInitialized;
  bool get isLoading => _isLoading;
  bool get isProcessingScan => _isProcessingScan;
  bool get hasUnsavedSettingsChanges => _hasUnsavedSettingsChanges;
  bool get hasSeenTutorial => _hasSeenTutorial;
  int get processingStep => _processingStep;
  String get processingStageMessage => _processingStageMessage;
  String? get errorMessage => _errorMessage;

  void setHasUnsavedSettingsChanges(bool value) {
    if (_hasUnsavedSettingsChanges == value) return;
    _hasUnsavedSettingsChanges = value;
    notifyListeners();
  }

  int get totalStudents => _students.length;
  int get scannedCount => _scanHistory.length;

  /// Loads 216 students, persisted answer keys, layout config, and scan history.
  Future<void> initialize() async {
    if (_isLoading) return;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final results = await Future.wait<dynamic>([
        _storageService.loadStudents(),
        _storageService.loadAnswerKeys(),
        _storageService.loadLayoutConfig(),
        _storageService.loadScanHistory(),
        _storageService.loadHasSeenTutorial(),
      ]);
      _students = results[0] as List<Student>;
      _answerKeyConfig = results[1] as AnswerKeyConfig;
      _layoutConfig = results[2] as LayoutConfig;
      _scanHistory = results[3] as Map<String, ScanResult>;
      _hasSeenTutorial = results[4] as bool;
      _isInitialized = true;
    } catch (e) {
      _errorMessage = 'Gagal memuat data lokal: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void setActivePackage(ExamPackage package) {
    if (_activePackage == package) return;
    _activePackage = package;
    notifyListeners();
  }

  Future<void> markTutorialSeen() async {
    if (_hasSeenTutorial) return;
    _hasSeenTutorial = true;
    notifyListeners();
    await _storageService.saveHasSeenTutorial(true);
  }

  void learnManualCorrection(String rawOcrText, String studentId) {
    _ocrMatcherService.learnManualCorrection(rawOcrText, studentId);
  }

  ScanResult? existingResultFor(String studentId) => _scanHistory[studentId];

  Map<String, int> get scannedCountByClass {
    final counts = <String, int>{for (final c in kAllClasses) c: 0};
    for (final result in _scanHistory.values) {
      counts[result.kelas] = (counts[result.kelas] ?? 0) + 1;
    }
    return counts;
  }

  List<Student> filterStudents({
    String? kelas,
    String searchQuery = '',
    ScanFilterMode statusFilter = ScanFilterMode.all,
  }) {
    final q = searchQuery.trim().toUpperCase();
    return _students.where((student) {
      if (kelas != null && kelas != 'Semua' && student.kelas != kelas) {
        return false;
      }
      final isScanned = _scanHistory.containsKey(student.id);
      if (statusFilter == ScanFilterMode.scannedOnly && !isScanned) {
        return false;
      }
      if (statusFilter == ScanFilterMode.unscannedOnly && isScanned) {
        return false;
      }
      if (q.isNotEmpty) {
        final matchName = student.nama.toUpperCase().contains(q);
        final matchAbsen = student.noAbsen.toString() == q;
        final matchClass = student.kelas.toUpperCase().contains(q);
        if (!matchName && !matchAbsen && !matchClass) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  void _updateProcessingStage(int step, String message) {
    _processingStep = step;
    _processingStageMessage = message;
    notifyListeners();
  }

  /// Processes a captured LJK photo inside a background Isolate (OMR) + ML Kit (OCR).
  /// The sheet is always graded with the teacher's manual toggle key; a
  /// detected package that disagrees is reported as a conflict on the
  /// draft ([PendingScanDraft.hasPackageConflict]) and never switches the
  /// active answer key silently.
  Future<PendingScanDraft> processCapturedImage(Uint8List imageBytes) async {
    _isProcessingScan = true;
    _processingStep = 1;
    _processingStageMessage = 'Meluruskan kertas LJK...';
    notifyListeners();

    try {
      final manualPackage = _activePackage;
      final omrResult = await _omrProcessorService.processImage(
        imageBytes: imageBytes,
        answerKey: _answerKeyConfig.forPackage(manualPackage),
        layoutConfig: _layoutConfig,
        fillThreshold: _answerKeyConfig.fillThreshold,
      );

      final ocrSourceBytes = omrResult.usedPerspectiveWarp
          ? omrResult.cleanWarpedImageBytes
          : imageBytes;

      _updateProcessingStage(2, 'Membaca identitas & tipe soal...');
      final OcrMatchResult ocrMatch;
      if (_layoutConfig.identityMode == IdentityReadMode.omrIdentityGrid) {
        final gridResult = await _omrProcessorService.readIdentityGrids(
          imageBytes: ocrSourceBytes,
          layoutConfig: _layoutConfig,
        );
        ocrMatch = _ocrMatcherService.matchFromIdentityGrid(
          gridResult: gridResult,
          students: _students,
        );
      } else {
        ocrMatch = await _ocrMatcherService.recognizeAndMatch(
          imageBytes: ocrSourceBytes,
          students: _students,
          layoutConfig: _layoutConfig,
          alreadyScannedIds: _scanHistory.keys.toSet(),
        );
      }

      List<String> essayLines = const <String>[];
      if (_layoutConfig.identityMode != IdentityReadMode.omrIdentityGrid) {
        essayLines = await _ocrMatcherService.recognizeEssayUraian(
          ocrSourceBytes,
        );
      }

      final detectedPkg = ocrMatch.detectedPackage;
      // ANTI-SWAP: the teacher's manual toggle is authoritative. Even when
      // the sheet's detected package disagrees, the sheet is graded with
      // the toggle key and [_activePackage] is NOT mutated: a misread
      // package label (or a stack scanned under the wrong toggle) used to
      // silently re-grade the sheet with the other key — a Type A sheet
      // graded with the Type B key and vice versa — and flip the toggle
      // for every following scan. The disagreement is only surfaced as
      // [PendingScanDraft.hasPackageConflict]; the teacher confirms any
      // switch on the result screen, which re-grades via
      // [reprocessForPackage] with the confirmed package.
      final resolvedPackage = manualPackage;
      if (detectedPkg != null && detectedPkg != manualPackage) {
        _updateProcessingStage(
          3,
          'Konflik paket: toggle ${manualPackage.label}, '
          'terdeteksi ${detectedPkg.label} — menunggu konfirmasi guru...',
        );
      } else {
        _updateProcessingStage(3, 'Menghitung skor LJK...');
      }

      // The matcher returns its best guess even at confidence 0.0, so the
      // provider gates it: only a confident match (confidence >= 0.68 and
      // top-2 margin >= 0.08) becomes the selected student. Otherwise the
      // draft stays unidentified (selectedStudent: null) — never
      // students.first — and the result screen forces an explicit pick.
      final rawMatch = ocrMatch.matchedStudent;
      final effectiveStudent = rawMatch != null &&
              ocrMatch.confidence >= kIdentityConfidenceThreshold &&
              PendingScanDraft.marginFor(ocrMatch) >= kIdentityMarginThreshold
          ? rawMatch
          : null;

      return PendingScanDraft(
        ocrMatch: ocrMatch,
        omrResult: omrResult,
        selectedStudent: effectiveStudent,
        packageType: resolvedPackage,
        detectedSheetPackage: detectedPkg,
        manualTogglePackage: manualPackage,
        originalImageBytes: imageBytes,
        essayOcrLines: essayLines,
        // Re-scan hint only: the student already has a saved result, so
        // saving would overwrite it. No already-scanned score penalty is
        // applied here (nor anywhere else in this provider).
        isRescan: effectiveStudent != null &&
            _scanHistory.containsKey(effectiveStudent.id),
      );
    } finally {
      _isProcessingScan = false;
      _processingStep = 0;
      _processingStageMessage = '';
      notifyListeners();
    }
  }

  /// Re-evaluates a captured sheet when the teacher switches package manually.
  /// This is the ONLY path that re-grades with a different key, and it runs
  /// only after an explicit teacher action (conflict-banner confirmation or
  /// the package toggle on the result screen). [package] always selects
  /// its own key via [AnswerKeyConfig.forPackage]: Type A always uses
  /// `tipeA`, Type B always uses `tipeB`.
  Future<OmrProcessingResult> reprocessForPackage(
    Uint8List imageBytes,
    ExamPackage package,
  ) {
    return _omrProcessorService.processImage(
      imageBytes: imageBytes,
      answerKey: _answerKeyConfig.forPackage(package),
      layoutConfig: _layoutConfig,
      fillThreshold: _answerKeyConfig.fillThreshold,
    );
  }

  /// Recomputes 4-section counts and re-renders circular overlays after 1-tap manual edits.
  OmrProcessingResult reannotateManualEdits({
    required Uint8List? cleanWarpedImageBytes,
    required ExamPackage package,
    required Map<int, Set<String>> selectedByQuestion,
    required Set<int> remainingNeedsCheckNumbers,
    required bool usedPerspectiveWarp,
    required bool usedOpenCv,
    LayoutConfig? layoutOverride,
    Map<int, Map<String, double>>? existingFillRatios,
  }) {
    return _omrProcessorService.reannotateManualEdits(
      cleanWarpedImageBytes: cleanWarpedImageBytes ?? Uint8List(0),
      answerKey: _answerKeyConfig.forPackage(package),
      selectedByQuestion: selectedByQuestion,
      remainingNeedsCheckNumbers: remainingNeedsCheckNumbers,
      usedPerspectiveWarp: usedPerspectiveWarp,
      usedOpenCv: usedOpenCv,
      layoutConfig: layoutOverride ?? _layoutConfig,
      existingFillRatios: existingFillRatios,
    );
  }

  Future<void> saveScanResult(ScanResult result) async {
    _scanHistory = await _storageService.saveScanResult(result);
    notifyListeners();
  }

  Future<void> deleteScanResult(String studentId) async {
    _scanHistory = await _storageService.deleteScanResult(studentId);
    notifyListeners();
  }

  Future<void> updateAnswerKeyConfig(AnswerKeyConfig newConfig) async {
    _answerKeyConfig = newConfig;
    await _storageService.saveAnswerKeys(newConfig);
    _hasUnsavedSettingsChanges = false;
    notifyListeners();
  }

  Future<void> updateFillThreshold(double threshold) async {
    final updated = _answerKeyConfig.copyWith(fillThreshold: threshold);
    await updateAnswerKeyConfig(updated);
  }

  Future<void> updateLayoutConfig(LayoutConfig newLayout) async {
    _layoutConfig = newLayout;
    await _storageService.saveLayoutConfig(newLayout);
    notifyListeners();
  }

  Future<File> exportCsvFile({bool includeUnscanned = false}) {
    return _storageService.exportCsvFile(
      students: _students,
      resultsById: _scanHistory,
      includeUnscanned: includeUnscanned,
    );
  }

  Future<File> exportExcelFile() {
    return _storageService.exportExcelFile(
      students: _students,
      resultsById: _scanHistory,
    );
  }

  Future<File> createBackupJsonFile() => _storageService.createBackupJsonFile();

  Future<List<File>> listBackupFiles() => _storageService.listBackupFiles();

  Future<void> restoreFromBackupJson(String jsonContent) async {
    await _storageService.restoreFromBackupJson(jsonContent);
    final results = await Future.wait<dynamic>([
      _storageService.loadAnswerKeys(),
      _storageService.loadLayoutConfig(),
      _storageService.loadScanHistory(),
    ]);
    _answerKeyConfig = results[0] as AnswerKeyConfig;
    _layoutConfig = results[1] as LayoutConfig;
    _scanHistory = results[2] as Map<String, ScanResult>;
    _hasUnsavedSettingsChanges = false;
    notifyListeners();
  }
}
