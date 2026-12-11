import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/answer_key_model.dart';
import '../models/layout_config_model.dart';
import '../models/scan_result_model.dart';
import '../models/student_model.dart';

/// File-based offline storage service (JSON, CSV & Excel .xlsx only; zero database).
class StorageService {
  StorageService({
    Future<Directory> Function()? directoryProvider,
    AssetBundle? assetBundle,
  })  : _directoryProvider = directoryProvider ?? getApplicationDocumentsDirectory,
        _assetBundle = assetBundle ?? rootBundle;

  static const String studentsAssetPath = 'assets/daftar_siswa.json';
  static const String historyFileName = 'riwayat_ljk.json';
  static const String answerKeysFileName = 'kunci_jawaban.json';
  static const String layoutConfigFileName = 'layout_config.json';
  static const String appPrefsFileName = 'app_prefs.json';
  static const String learnedCorrectionsFileName =
      'learned_ocr_corrections.json';
  static const String exportCsvFileName = 'Rekap_Koreksi_LJK_UAS.csv';
  static const String exportExcelFileName =
      'Rekap_UAS_Informatika_216_Siswa.xlsx';

  final Future<Directory> Function() _directoryProvider;
  final AssetBundle _assetBundle;

  static const List<String> csvHeaders = <String>[
    'No_Urut',
    'Kelas',
    'No_Absen',
    'Nama_Siswa',
    'Paket_Soal',
    'PG_Biasa_Benar',
    'PG_Biasa_Salah',
    'PG_Kompleks_Benar',
    'PG_Kompleks_Salah',
    'BS_Benar',
    'BS_Salah',
    'Menjodohkan_Benar',
    'Menjodohkan_Salah',
    'Total_Benar',
    'Total_Salah',
  ];

  static const List<String> excelHeaders = <String>[
    'No',
    'Nama Peserta Didik',
    'Paket Soal',
    'PG Biasa (Benar)',
    'PG Biasa (Salah)',
    'PG Kompleks (Benar)',
    'PG Kompleks (Salah)',
    'Benar/Salah (Benar)',
    'Benar/Salah (Salah)',
    'Menjodohkan (Benar)',
    'Menjodohkan (Salah)',
    'Total Benar',
    'Total Salah',
  ];

  /// Loads and sorts all 216 students from bundled JSON asset.
  Future<List<Student>> loadStudents() async {
    final raw = await _assetBundle.loadString(studentsAssetPath);
    final decoded = jsonDecode(raw) as List<dynamic>;
    final students = decoded
        .whereType<Map<String, dynamic>>()
        .map(Student.fromJson)
        .toList()
      ..sort();
    return List<Student>.unmodifiable(students);
  }

  /// Loads persisted answer keys from `kunci_jawaban.json`, or creates defaults.
  Future<AnswerKeyConfig> loadAnswerKeys() async {
    final file = await _resolveFile(answerKeysFileName);
    if (!await file.exists()) {
      final defaults = AnswerKeyConfig.defaults();
      await saveAnswerKeys(defaults);
      return defaults;
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return AnswerKeyConfig.defaults();
      }
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final loaded = AnswerKeyConfig.fromJson(decoded);
      final defaults = AnswerKeyConfig.defaults();
      // Auto-migrate legacy swapped A/B defaults saved by older app versions.
      final wasSwappedDefaults =
          loaded.tipeA.pgBiasa.join(',') == defaults.tipeB.pgBiasa.join(',') &&
          loaded.tipeB.pgBiasa.join(',') == defaults.tipeA.pgBiasa.join(',');
      if (wasSwappedDefaults) {
        final migrated = defaults.copyWith(fillThreshold: loaded.fillThreshold);
        await saveAnswerKeys(migrated);
        return migrated;
      }
      return loaded;
    } catch (_) {
      return AnswerKeyConfig.defaults();
    }
  }

  /// Atomically writes [config] to `kunci_jawaban.json`.
  Future<void> saveAnswerKeys(AnswerKeyConfig config) async {
    final file = await _resolveFile(answerKeysFileName);
    final payload = const JsonEncoder.withIndent('  ').convert(config.toJson());
    await _atomicWriteString(file, payload);
  }

  /// Loads persisted visual layout calibration from `layout_config.json`.
  Future<LayoutConfig> loadLayoutConfig() async {
    final file = await _resolveFile(layoutConfigFileName);
    if (!await file.exists()) {
      final defaults = LayoutConfig.defaults();
      await saveLayoutConfig(defaults);
      return defaults;
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return LayoutConfig.defaults();
      }
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return LayoutConfig.fromJson(decoded);
    } catch (_) {
      return LayoutConfig.defaults();
    }
  }

  /// Atomically writes [layout] to `layout_config.json`.
  Future<void> saveLayoutConfig(LayoutConfig layout) async {
    final file = await _resolveFile(layoutConfigFileName);
    final payload = const JsonEncoder.withIndent('  ').convert(layout.toJson());
    await _atomicWriteString(file, payload);
  }

  /// Loads persisted scan history keyed by `studentId`, sorted deterministically.
  Future<Map<String, ScanResult>> loadScanHistory() async {
    final file = await _resolveFile(historyFileName);
    if (!await file.exists()) {
      return <String, ScanResult>{};
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return <String, ScanResult>{};
      }
      final decoded = jsonDecode(raw);
      return _parseHistoryDecoded(decoded);
    } catch (_) {
      return <String, ScanResult>{};
    }
  }

  Map<String, ScanResult> _parseHistoryDecoded(dynamic decoded) {
    final List<dynamic> items;
    if (decoded is List<dynamic>) {
      items = decoded;
    } else if (decoded is Map<String, dynamic> &&
        decoded['results'] is List<dynamic>) {
      items = decoded['results'] as List<dynamic>;
    } else {
      return <String, ScanResult>{};
    }

    final parsed = items
        .whereType<Map<String, dynamic>>()
        .map(ScanResult.fromJson)
        .toList()
      ..sort();

    return <String, ScanResult>{
      for (final item in parsed) item.studentId: item,
    };
  }

  /// Saves or overwrites a single [result] in `riwayat_ljk.json` atomically.
  ///
  /// Still keyed by `studentId`, but a re-scan no longer silently overwrites:
  /// when a record already exists for that student, the previous record's
  /// score ([ScanResult.totalBenar]) and [ScanResult.scannedAt] are copied
  /// into the new record's `previousScore` / `previousScannedAt` audit
  /// fields before overwriting, so the last scan is always traceable.
  /// Per-question `fillRatios` and the warp/engine flags (`usedOpenCv`,
  /// `warpPath`, `engineFallback`) round-trip through
  /// [ScanResult.toJson]/[ScanResult.fromJson] (serialisation lives in the
  /// model); this service passes them through untouched and never strips
  /// them.
  Future<Map<String, ScanResult>> saveScanResult(ScanResult result) async {
    final current = await loadScanHistory();
    final previous = current[result.studentId];
    final toSave = previous == null
        ? result
        : result.copyWith(
            previousScore: previous.totalBenar,
            previousScannedAt: previous.scannedAt,
          );
    current[result.studentId] = toSave;
    await _writeHistoryMap(current);
    return _sortedHistoryMap(current);
  }

  /// Deletes a single student's scan record by [studentId] atomically.
  Future<Map<String, ScanResult>> deleteScanResult(String studentId) async {
    final current = await loadScanHistory();
    current.remove(studentId);
    await _writeHistoryMap(current);
    return _sortedHistoryMap(current);
  }

  /// Removes all scan history records atomically.
  Future<void> clearScanHistory() async {
    await _writeHistoryMap(<String, ScanResult>{});
  }

  /// Loads learned OCR corrections (normalised OCR text -> corrected
  /// student name) persisted in `learned_ocr_corrections.json`.
  ///
  /// Returns an empty map when nothing has been stored yet, and never
  /// throws on a missing, empty, or corrupt file (returns an empty map).
  /// Accepts both the wrapped `{'learned_ocr_corrections': {...}}`
  /// payload written by [saveLearnedCorrections] and a bare flat map,
  /// and silently skips any non-string values.
  Future<Map<String, String>> loadLearnedCorrections() async {
    final file = await _resolveFile(learnedCorrectionsFileName);
    if (!await file.exists()) {
      return <String, String>{};
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return <String, String>{};
      }
      final decoded = jsonDecode(raw);
      final Map<String, dynamic>? map;
      if (decoded is Map<String, dynamic> &&
          decoded['learned_ocr_corrections'] is Map<String, dynamic>) {
        map = decoded['learned_ocr_corrections'] as Map<String, dynamic>;
      } else if (decoded is Map<String, dynamic>) {
        map = decoded;
      } else {
        return <String, String>{};
      }
      return <String, String>{
        for (final entry in map.entries)
          if (entry.value is String) entry.key: entry.value as String,
      };
    } catch (_) {
      return <String, String>{};
    }
  }

  /// Atomically persists [corrections] (normalised OCR text -> corrected
  /// student name) under the single `learned_ocr_corrections` key in
  /// `learned_ocr_corrections.json`, replacing any previously stored map.
  Future<void> saveLearnedCorrections(
    Map<String, String> corrections,
  ) async {
    final file = await _resolveFile(learnedCorrectionsFileName);
    final payload = const JsonEncoder.withIndent('  ').convert(
      <String, dynamic>{'learned_ocr_corrections': corrections},
    );
    await _atomicWriteString(file, payload);
  }

  /// Creates a timestamped JSON backup file containing keys, layout, and scan history.
  Future<File> createBackupJsonFile() async {
    final keys = await loadAnswerKeys();
    final layout = await loadLayoutConfig();
    final history = await loadScanHistory();
    final sortedHistory = history.values.toList()..sort();

    final now = DateTime.now();
    final stamp =
        '${now.year.toString().padLeft(4, '0')}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}'
        '${now.second.toString().padLeft(2, '0')}';

    final backupPayload = const JsonEncoder.withIndent('  ').convert(
      <String, dynamic>{
        'app': 'ljk_scanner_uas',
        'version': 2,
        'created_at': now.toIso8601String(),
        'answer_keys': keys.toJson(),
        'layout_config': layout.toJson(),
        'results': sortedHistory.map((r) => r.toJson()).toList(),
      },
    );

    final file = await _resolveFile('Backup_LJK_UAS_$stamp.json');
    await _atomicWriteString(file, backupPayload);
    return file;
  }

  /// Lists saved JSON backup files in the app documents directory (newest first).
  Future<List<File>> listBackupFiles() async {
    final dir = await _directoryProvider();
    if (!await dir.exists()) return const <File>[];
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) {
          final name = f.uri.pathSegments.last;
          return name.startsWith('Backup_LJK_UAS_') && name.endsWith('.json');
        })
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Validates and atomically restores keys, layout, and scan history from [rawJson].
  Future<void> restoreFromBackupJson(String rawJson) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Format JSON backup tidak valid.');
    }

    if (decoded['answer_keys'] is Map<String, dynamic>) {
      final keys = AnswerKeyConfig.fromJson(
        decoded['answer_keys'] as Map<String, dynamic>,
      );
      await saveAnswerKeys(keys);
    }

    if (decoded['layout_config'] is Map<String, dynamic>) {
      final layout = LayoutConfig.fromJson(
        decoded['layout_config'] as Map<String, dynamic>,
      );
      await saveLayoutConfig(layout);
    }

    if (decoded.containsKey('results')) {
      final restoredHistory = _parseHistoryDecoded(decoded);
      await _writeHistoryMap(restoredHistory);
    }
  }

  /// Builds CSV rows and encodes with UTF-8 BOM for Excel compatibility.
  String buildCsvContent({
    required List<Student> students,
    required Map<String, ScanResult> resultsById,
    bool includeUnscanned = false,
  }) {
    final sortedStudents = List<Student>.from(students)..sort();
    final rows = <List<dynamic>>[csvHeaders];

    var rowIndex = 1;
    for (final student in sortedStudents) {
      final result = resultsById[student.id];
      if (result == null) {
        if (!includeUnscanned) continue;
        rows.add(<dynamic>[
          rowIndex++,
          student.kelas,
          student.noAbsen,
          student.nama,
          'BELUM',
          '',
          '',
          '',
          '',
          '',
          '',
          '',
          '',
          '',
          '',
        ]);
      } else {
        rows.add(<dynamic>[
          rowIndex++,
          student.kelas,
          student.noAbsen,
          student.nama,
          result.packageType.label,
          result.pgBiasa.correct,
          result.pgBiasa.wrong,
          result.pgKompleks.correct,
          result.pgKompleks.wrong,
          result.benarSalah.correct,
          result.benarSalah.wrong,
          result.menjodohkan.correct,
          result.menjodohkan.wrong,
          result.totalBenar,
          result.totalSalah,
        ]);
      }
    }

    final codec = Csv(
      fieldDelimiter: ',',
      lineDelimiter: '\r\n',
      addBom: true,
    );
    return codec.encode(rows);
  }

  /// Writes `Rekap_Koreksi_LJK_UAS.csv` atomically to app documents directory.
  Future<File> exportCsvFile({
    required List<Student> students,
    required Map<String, ScanResult> resultsById,
    bool includeUnscanned = false,
  }) async {
    final content = buildCsvContent(
      students: students,
      resultsById: resultsById,
      includeUnscanned: includeUnscanned,
    );
    final file = await _resolveFile(exportCsvFileName);
    await _atomicWriteString(file, content);
    return file;
  }

  /// Exports a 6-sheet Excel `.xlsx` workbook (`X E.1`..`X E.6`, 36 students per sheet).
  Future<File> exportExcelFile({
    required List<Student> students,
    required Map<String, ScanResult> resultsById,
  }) async {
    final workbook = Excel.createExcel();
    final headerStyle = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: ExcelColor.fromHexString('#0F172A'),
      horizontalAlign: HorizontalAlign.Center,
    );

    final sortedAll = List<Student>.from(students)..sort();

    for (final className in kAllClasses) {
      final sheet = workbook[className];
      sheet.appendRow(
        excelHeaders.map((h) => TextCellValue(h)).toList(),
      );
      for (var c = 0; c < excelHeaders.length; c++) {
        sheet
            .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0))
            .cellStyle = headerStyle;
      }

      final classStudents =
          sortedAll.where((s) => s.kelas == className).toList();
      for (final student in classStudents) {
        final res = resultsById[student.id];
        if (res == null) {
          sheet.appendRow(<CellValue?>[
            IntCellValue(student.noAbsen),
            TextCellValue(student.nama),
            TextCellValue('BELUM'),
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
          ]);
        } else {
          sheet.appendRow(<CellValue?>[
            IntCellValue(student.noAbsen),
            TextCellValue(student.nama),
            TextCellValue(res.packageType.label),
            IntCellValue(res.pgBiasa.correct),
            IntCellValue(res.pgBiasa.wrong),
            IntCellValue(res.pgKompleks.correct),
            IntCellValue(res.pgKompleks.wrong),
            IntCellValue(res.benarSalah.correct),
            IntCellValue(res.benarSalah.wrong),
            IntCellValue(res.menjodohkan.correct),
            IntCellValue(res.menjodohkan.wrong),
            IntCellValue(res.totalBenar),
            IntCellValue(res.totalSalah),
          ]);
        }
      }
    }

    if (workbook.tables.containsKey('Sheet1')) {
      workbook.delete('Sheet1');
    }
    workbook.setDefaultSheet(kAllClasses.first);

    final encoded = workbook.encode();
    if (encoded == null) {
      throw StateError('Gagal membuat file Excel (.xlsx).');
    }

    final file = await _resolveFile(exportExcelFileName);
    await _atomicWriteBytes(file, encoded);
    return file;
  }

  Future<void> _writeHistoryMap(Map<String, ScanResult> map) async {
    final sorted = map.values.toList()..sort();
    final payload = const JsonEncoder.withIndent('  ').convert(
      <String, dynamic>{
        'version': 1,
        'updated_at': DateTime.now().toIso8601String(),
        'count': sorted.length,
        'results': sorted.map((r) => r.toJson()).toList(),
      },
    );
    final file = await _resolveFile(historyFileName);
    await _atomicWriteString(file, payload);
  }

  Map<String, ScanResult> _sortedHistoryMap(Map<String, ScanResult> map) {
    final sorted = map.values.toList()..sort();
    return <String, ScanResult>{
      for (final item in sorted) item.studentId: item,
    };
  }

  Future<File> _resolveFile(String fileName) async {
    final dir = await _directoryProvider();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  /// Loads persisted boolean flag whether the first-run tutorial was completed.
  Future<bool> loadHasSeenTutorial() async {
    final file = await _resolveFile(appPrefsFileName);
    if (!await file.exists()) return false;
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic> &&
          decoded['has_seen_tutorial'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Atomically marks the first-run tutorial as seen in `app_prefs.json`.
  Future<void> saveHasSeenTutorial(bool value) async {
    final file = await _resolveFile(appPrefsFileName);
    final payload = jsonEncode(<String, dynamic>{'has_seen_tutorial': value});
    await _atomicWriteString(file, payload);
  }

  /// Writes text to `<target>.tmp`, flushes, and renames atomically onto `<target>`.
  Future<void> _atomicWriteString(File target, String content) async {
    await _atomicWriteBytes(target, utf8.encode(content));
  }

  /// Writes bytes to `<target>.tmp`, flushes, and renames atomically onto `<target>`.
  Future<void> _atomicWriteBytes(File target, List<int> bytes) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) {
      try {
        await tmp.rename(target.path);
      } catch (_) {
        await target.writeAsBytes(bytes, flush: true);
        if (await tmp.exists()) {
          await tmp.delete();
        }
      }
    } else {
      await tmp.rename(target.path);
    }
  }
}
