import 'dart:io';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/models/layout_config_model.dart';
import 'package:ljk_scanner_uas/models/scan_result_model.dart';
import 'package:ljk_scanner_uas/models/student_model.dart';
import 'package:ljk_scanner_uas/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late StorageService storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ljk_storage_test_');
    storage = StorageService(directoryProvider: () async => tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('loads all 216 students from assets/daftar_siswa.json sorted', () async {
    final students = await storage.loadStudents();
    expect(students.length, 216);
    expect(students.first.id, 'XE1_01');
    expect(students.first.nama, 'ADITYA PUTRA PRATAMA');
    expect(students.last.id, 'XE6_36');
    expect(students.last.nama, 'SHADRINA KAMILA');
  });

  test('loads default answer keys when file absent and saves atomically', () async {
    final initial = await storage.loadAnswerKeys();
    expect(initial.tipeA.totalQuestions, 35);
    expect(initial.tipeB.totalQuestions, 35);

    final updated = initial.copyWith(fillThreshold: 0.48);
    await storage.saveAnswerKeys(updated);

    final keyFile = File('${tempDir.path}${Platform.pathSeparator}kunci_jawaban.json');
    final tmpFile = File('${tempDir.path}${Platform.pathSeparator}kunci_jawaban.json.tmp');
    expect(await keyFile.exists(), isTrue);
    expect(await tmpFile.exists(), isFalse);

    final reloaded = await storage.loadAnswerKeys();
    expect(reloaded.fillThreshold, closeTo(0.48, 0.001));
  });

  test('saves scan history atomically, overwrites only the same studentId, and records audit fields', () async {
    final first = ScanResult(
      studentId: 'XE2_05',
      nama: 'FAKHIRA MAISA RISANI',
      kelas: 'X E.2',
      noAbsen: 5,
      packageType: ExamPackage.tipeA,
      pgBiasa: const SectionScore(correct: 10, wrong: 5),
      pgKompleks: const SectionScore(correct: 7, wrong: 3),
      benarSalah: const SectionScore(correct: 4, wrong: 1),
      menjodohkan: const SectionScore(correct: 5, wrong: 0),
      scannedAt: DateTime.utc(2026, 12, 10, 9, 0),
    );
    final second = ScanResult(
      studentId: 'XE1_01',
      nama: 'ADITYA PUTRA PRATAMA',
      kelas: 'X E.1',
      noAbsen: 1,
      packageType: ExamPackage.tipeB,
      pgBiasa: const SectionScore(correct: 15, wrong: 0),
      pgKompleks: const SectionScore(correct: 10, wrong: 0),
      benarSalah: const SectionScore(correct: 5, wrong: 0),
      menjodohkan: const SectionScore(correct: 5, wrong: 0),
      scannedAt: DateTime.utc(2026, 12, 10, 9, 1),
    );

    await storage.saveScanResult(first);
    await storage.saveScanResult(second);

    // First save has no previous scan to audit.
    var loaded = await storage.loadScanHistory();
    expect(loaded['XE2_05']!.previousScore, isNull);
    expect(loaded['XE2_05']!.previousScannedAt, isNull);
    expect(loaded['XE1_01']!.previousScore, isNull);
    expect(loaded['XE1_01']!.previousScannedAt, isNull);

    // Overwrite XE2_05 with improved score: only that key changes, and the
    // previous score / scan time are recorded as audit fields.
    final overwritten = first.copyWith(
      pgBiasa: const SectionScore(correct: 14, wrong: 1),
    );
    await storage.saveScanResult(overwritten);

    loaded = await storage.loadScanHistory();
    expect(loaded.length, 2);
    expect(loaded.keys.toList(), ['XE1_01', 'XE2_05']);
    expect(loaded['XE2_05']!.pgBiasa.correct, 14);
    expect(loaded['XE2_05']!.totalBenar, 30);
    expect(loaded['XE2_05']!.previousScore, 26);
    expect(
      loaded['XE2_05']!.previousScannedAt,
      DateTime.utc(2026, 12, 10, 9, 0),
    );
    // A different student is never clobbered by the overwrite.
    expect(loaded['XE1_01']!.pgBiasa.correct, 15);
    expect(loaded['XE1_01']!.totalBenar, 35);
    expect(loaded['XE1_01']!.previousScore, isNull);
    expect(loaded['XE1_01']!.previousScannedAt, isNull);

    // A second re-scan chains the audit fields to the immediately
    // preceding scan, not the original one.
    final overwrittenAgain = overwritten.copyWith(
      pgBiasa: const SectionScore(correct: 15, wrong: 0),
      scannedAt: DateTime.utc(2026, 12, 10, 9, 5),
    );
    await storage.saveScanResult(overwrittenAgain);

    loaded = await storage.loadScanHistory();
    expect(loaded.length, 2);
    expect(loaded['XE2_05']!.totalBenar, 31);
    expect(loaded['XE2_05']!.previousScore, 30);
    expect(
      loaded['XE2_05']!.previousScannedAt,
      DateTime.utc(2026, 12, 10, 9, 0),
    );
    expect(loaded['XE1_01']!.totalBenar, 35);

    await storage.deleteScanResult('XE1_01');
    final afterDelete = await storage.loadScanHistory();
    expect(afterDelete.length, 1);
    expect(afterDelete.containsKey('XE1_01'), isFalse);
  });

  test('persists warp/engine flags and per-question fillRatios through save/load', () async {
    final result = ScanResult(
      studentId: 'XE2_05',
      nama: 'FAKHIRA MAISA RISANI',
      kelas: 'X E.2',
      noAbsen: 5,
      packageType: ExamPackage.tipeA,
      pgBiasa: const SectionScore(correct: 10, wrong: 5),
      pgKompleks: const SectionScore(correct: 7, wrong: 3),
      benarSalah: const SectionScore(correct: 4, wrong: 1),
      menjodohkan: const SectionScore(correct: 5, wrong: 0),
      scannedAt: DateTime.utc(2026, 12, 10, 9, 0),
      usedOpenCv: true,
      warpPath: 'opencv',
      engineFallback: true,
      details: [
        const QuestionDetailResult(
          number: 1,
          type: QuestionType.pgBiasa,
          detectedOptions: {'B'},
          expectedOptions: {'B'},
          status: AnswerStatus.correct,
          fillRatios: {'A': 0.10, 'B': 0.85, 'C': 0.05, 'D': 0.02},
        ),
      ],
    );

    await storage.saveScanResult(result);

    final loaded = await storage.loadScanHistory();
    final reloaded = loaded['XE2_05']!;
    expect(reloaded.usedOpenCv, isTrue);
    expect(reloaded.warpPath, 'opencv');
    expect(reloaded.engineFallback, isTrue);
    expect(reloaded.details.length, 1);
    expect(reloaded.details.first.fillRatios['B'], closeTo(0.85, 0.001));
    expect(reloaded.details.first.fillRatios['A'], closeTo(0.10, 0.001));
  });

  test('learned OCR corrections round-trip and load returns empty map when nothing stored', () async {
    // Nothing stored yet.
    expect(await storage.loadLearnedCorrections(), isEmpty);

    await storage.saveLearnedCorrections({
      'ADTYA PUTRA PRATAMA': 'ADITYA PUTRA PRATAMA',
      'FAKHIRA MAISA': 'FAKHIRA MAISA RISANI',
    });
    expect(
      await storage.loadLearnedCorrections(),
      {
        'ADTYA PUTRA PRATAMA': 'ADITYA PUTRA PRATAMA',
        'FAKHIRA MAISA': 'FAKHIRA MAISA RISANI',
      },
    );

    // Saving again replaces the whole map.
    await storage.saveLearnedCorrections({'X': 'Y'});
    expect(await storage.loadLearnedCorrections(), {'X': 'Y'});

    // Corrupt stored data never throws: load returns an empty map.
    final file = File(
      '${tempDir.path}${Platform.pathSeparator}learned_ocr_corrections.json',
    );
    await file.writeAsString('not json{{{');
    expect(await storage.loadLearnedCorrections(), isEmpty);

    // An empty file is likewise treated as nothing stored.
    await file.writeAsString('   ');
    expect(await storage.loadLearnedCorrections(), isEmpty);
  });

  test('exports deterministic Excel CSV with UTF-8 BOM and required header', () async {
    final students = [
      const Student(id: 'XE2_01', kelas: 'X E.2', noAbsen: 1, nama: 'AISYAH ALIFAH DHANIEL'),
      const Student(id: 'XE1_01', kelas: 'X E.1', noAbsen: 1, nama: 'ADITYA PUTRA PRATAMA'),
    ];
    final results = {
      'XE2_01': ScanResult(
        studentId: 'XE2_01',
        nama: 'AISYAH ALIFAH DHANIEL',
        kelas: 'X E.2',
        noAbsen: 1,
        packageType: ExamPackage.tipeB,
        pgBiasa: const SectionScore(correct: 12, wrong: 3),
        pgKompleks: const SectionScore(correct: 8, wrong: 2),
        benarSalah: const SectionScore(correct: 4, wrong: 1),
        menjodohkan: const SectionScore(correct: 5, wrong: 0),
        scannedAt: DateTime.utc(2026, 12, 10, 10, 0),
      ),
      'XE1_01': ScanResult(
        studentId: 'XE1_01',
        nama: 'ADITYA PUTRA PRATAMA',
        kelas: 'X E.1',
        noAbsen: 1,
        packageType: ExamPackage.tipeA,
        pgBiasa: const SectionScore(correct: 15, wrong: 0),
        pgKompleks: const SectionScore(correct: 10, wrong: 0),
        benarSalah: const SectionScore(correct: 5, wrong: 0),
        menjodohkan: const SectionScore(correct: 5, wrong: 0),
        scannedAt: DateTime.utc(2026, 12, 10, 10, 1),
      ),
    };

    final csvFile = await storage.exportCsvFile(
      students: students,
      resultsById: results,
    );
    expect(await csvFile.exists(), isTrue);
    expect(csvFile.path.endsWith('Rekap_Koreksi_LJK_UAS.csv'), isTrue);

    final bytes = await csvFile.readAsBytes();
    expect(bytes.take(3).toList(), [0xEF, 0xBB, 0xBF]);
    final content = await csvFile.readAsString();
    final lines = content.replaceFirst('\uFEFF', '').trim().split(RegExp(r'\r?\n'));
    expect(
      lines[0],
      'No_Urut,Kelas,No_Absen,Nama_Siswa,Paket_Soal,PG_Biasa_Benar,PG_Biasa_Salah,PG_Kompleks_Benar,PG_Kompleks_Salah,BS_Benar,BS_Salah,Menjodohkan_Benar,Menjodohkan_Salah,Total_Benar,Total_Salah',
    );
    expect(lines[1], '1,X E.1,1,ADITYA PUTRA PRATAMA,TIPE A,15,0,10,0,5,0,5,0,35,0');
    expect(lines[2], '2,X E.2,1,AISYAH ALIFAH DHANIEL,TIPE B,12,3,8,2,4,1,5,0,29,6');
  });

  test('loads/saves layout_config.json atomically', () async {
    final def = await storage.loadLayoutConfig();
    expect(def.headerRect.height, closeTo(0.088, 0.001));

    final updated = def.copyWith(
      pgBiasaRect: def.pgBiasaRect.copyWith(left: 0.10),
    );
    await storage.saveLayoutConfig(updated);

    final reloaded = await storage.loadLayoutConfig();
    expect(reloaded.pgBiasaRect.left, closeTo(0.10, 0.001));
  });

  test('exports 6-sheet Excel (.xlsx) workbook with 36 students per class', () async {
    final allStudents = await storage.loadStudents();
    final results = {
      'XE1_01': ScanResult(
        studentId: 'XE1_01',
        nama: 'ADITYA PUTRA PRATAMA',
        kelas: 'X E.1',
        noAbsen: 1,
        packageType: ExamPackage.tipeA,
        pgBiasa: const SectionScore(correct: 14, wrong: 1),
        pgKompleks: const SectionScore(correct: 9, wrong: 1),
        benarSalah: const SectionScore(correct: 5, wrong: 0),
        menjodohkan: const SectionScore(correct: 4, wrong: 1),
        scannedAt: DateTime.utc(2026, 12, 10, 10, 0),
      ),
    };

    final xlsxFile = await storage.exportExcelFile(
      students: allStudents,
      resultsById: results,
    );
    expect(await xlsxFile.exists(), isTrue);
    expect(
      xlsxFile.path.endsWith('Rekap_UAS_Informatika_216_Siswa.xlsx'),
      isTrue,
    );

    final bytes = await xlsxFile.readAsBytes();
    final workbook = Excel.decodeBytes(bytes);
    expect(
      workbook.tables.keys.toList(),
      ['X E.1', 'X E.2', 'X E.3', 'X E.4', 'X E.5', 'X E.6'],
    );

    final sheet1 = workbook.tables['X E.1']!;
    // 1 header row + 36 student rows
    expect(sheet1.maxRows, 37);
    expect(sheet1.rows[0][0]?.value.toString(), 'No');
    expect(sheet1.rows[0][1]?.value.toString(), 'Nama Peserta Didik');
    expect(sheet1.rows[1][1]?.value.toString(), 'ADITYA PUTRA PRATAMA');
    expect(sheet1.rows[1][2]?.value.toString(), 'TIPE A');
    expect(sheet1.rows[1][11]?.value.toString(), '32');
    expect(sheet1.rows[1][12]?.value.toString(), '3');
  });

  test('creates and restores full JSON backup', () async {
    await storage.saveScanResult(
      ScanResult(
        studentId: 'XE3_02',
        nama: 'ADARA PREMADI',
        kelas: 'X E.3',
        noAbsen: 2,
        packageType: ExamPackage.tipeB,
        pgBiasa: const SectionScore(correct: 12, wrong: 3),
        pgKompleks: const SectionScore(correct: 8, wrong: 2),
        benarSalah: const SectionScore(correct: 5, wrong: 0),
        menjodohkan: const SectionScore(correct: 5, wrong: 0),
        scannedAt: DateTime.utc(2026, 12, 10, 12, 0),
      ),
    );
    await storage.saveLayoutConfig(
      LayoutConfig.defaults().copyWith(
        headerRect: const NormalizedRect(
          left: 0.05,
          top: 0.05,
          width: 0.90,
          height: 0.25,
        ),
      ),
    );

    final backupFile = await storage.createBackupJsonFile();
    expect(await backupFile.exists(), isTrue);
    final backupJson = await backupFile.readAsString();

    await storage.clearScanHistory();
    expect((await storage.loadScanHistory()).isEmpty, isTrue);

    await storage.restoreFromBackupJson(backupJson);
    final restoredHistory = await storage.loadScanHistory();
    expect(restoredHistory.length, 1);
    expect(restoredHistory['XE3_02']?.totalBenar, 30);
    final restoredLayout = await storage.loadLayoutConfig();
    expect(restoredLayout.headerRect.top, closeTo(0.05, 0.001));
  });
}
