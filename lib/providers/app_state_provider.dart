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

/// Transient result passed from ScannerScreen to ScanResultScreen before saving.
class PendingScanDraft {
  PendingScanDraft({
    required this.ocrMatch,
    required this.omrResult,
    required this.selectedStudent,
    required this.packageType,
    required this.originalImageBytes,
    this.detectedSheetPackage,
    ExamPackage? manualTogglePackage,
    this.essayOcrLines = const <String>[],
  }) : manualTogglePackage = manualTogglePackage ?? packageType;

  final OcrMatchResult ocrMatch;
  final OmrProcessingResult omrResult;
  final Student selectedStudent;
  final ExamPackage packageType;
  final Uint8List originalImageBytes;
  final ExamPackage? detectedSheetPackage;
  final ExamPackage manualTogglePackage;
  final List<String> essayOcrLines;

  bool get isPackageAutoDetected => detectedSheetPackage != null;

  bool get wasPackageAutoAdjusted =>
      detectedSheetPackage != null &&
      detectedSheetPackage != manualTogglePackage;

  /// True when OCR failed or had low confidence (<45%) and fell back to a default
  /// student, requiring explicit teacher confirmation before saving.
  bool get requiresManualStudentConfirmation =>
      ocrMatch.matchedStudent == null || ocrMatch.confidence < 0.45;

  ScanResult toScanResult() {
    return ScanResult(
      studentId: selectedStudent.id,
      nama: selectedStudent.nama,
      kelas: selectedStudent.kelas,
      noAbsen: selectedStudent.noAbsen,
      packageType: packageType,
      pgBiasa: omrResult.pgBiasa,
      pgKompleks: omrResult.pgKompleks,
      benarSalah: omrResult.benarSalah,
      menjodohkan: omrResult.menjodohkan,
      scannedAt: DateTime.now(),
      ocrConfidence: ocrMatch.confidence,
      details: omrResult.details,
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
        _ocrMatcherService = ocrMatcherService ?? OcrMatcherService(),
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

  /// Processes a captured LJK photo inside a background Isolate (OMR) + ML Kit (OCR),
  /// automatically switching the active answer key when TIPE SOAL A/B is detected.
  Future<PendingScanDraft> processCapturedImage(Uint8List imageBytes) async {
    _isProcessingScan = true;
    _processingStep = 1;
    _processingStageMessage = 'Meluruskan kertas LJK...';
    notifyListeners();

    try {
      final manualPackage = _activePackage;
      var omrResult = await _omrProcessorService.processImage(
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
      final resolvedPackage = detectedPkg ?? manualPackage;
      if (detectedPkg != null && detectedPkg != manualPackage) {
        _updateProcessingStage(
          3,
          'Menyesuaikan kunci ${resolvedPackage.label}...',
        );
        _activePackage = resolvedPackage;
        omrResult = await _omrProcessorService.processImage(
          imageBytes: imageBytes,
          answerKey: _answerKeyConfig.forPackage(resolvedPackage),
          layoutConfig: _layoutConfig,
          fillThreshold: _answerKeyConfig.fillThreshold,
        );
      } else {
        _updateProcessingStage(3, 'Menghitung skor LJK...');
      }

      final fallbackStudent = _students.isNotEmpty
          ? _students.first
          : const Student(
              id: 'XE1_01',
              kelas: 'X E.1',
              noAbsen: 1,
              nama: 'SISWA TIDAK TERDETEKSI',
            );

      return PendingScanDraft(
        ocrMatch: ocrMatch,
        omrResult: omrResult,
        selectedStudent: ocrMatch.matchedStudent ?? fallbackStudent,
        packageType: resolvedPackage,
        detectedSheetPackage: detectedPkg,
        manualTogglePackage: manualPackage,
        originalImageBytes: imageBytes,
        essayOcrLines: essayLines,
      );
    } finally {
      _isProcessingScan = false;
      _processingStep = 0;
      _processingStageMessage = '';
      notifyListeners();
    }
  }

  /// Re-evaluates a captured sheet when the teacher switches package manually.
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
