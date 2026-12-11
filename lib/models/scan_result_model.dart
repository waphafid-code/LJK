import 'answer_key_model.dart';
import 'student_model.dart';

/// Grading outcome for an individual question on the LJK sheet.
enum AnswerStatus {
  correct,
  wrong,
  blank,
  multiMarked,
  needsCheck,
}

/// Detailed OMR evaluation for a single question number.
class QuestionDetailResult {
  const QuestionDetailResult({
    required this.number,
    required this.type,
    required this.detectedOptions,
    required this.expectedOptions,
    required this.status,
    this.needsCheck = false,
    this.fillRatios = const <String, double>{},
  });

  final int number;
  final QuestionType type;
  final Set<String> detectedOptions;
  final Set<String> expectedOptions;
  final AnswerStatus status;
  final bool needsCheck;
  final Map<String, double> fillRatios;

  bool get isCorrect => status == AnswerStatus.correct;

  /// Number of student-selected options that match [expectedOptions].
  int get matchedExpectedCount =>
      detectedOptions.intersection(expectedOptions).length;

  /// Number of student-selected options outside [expectedOptions].
  int get extraSelectedCount =>
      detectedOptions.difference(expectedOptions).length;

  /// Human-readable partial hit label for PG Kompleks (e.g. `Benar 1/3`).
  String? get partialCorrectLabel => type == QuestionType.pgKompleks
      ? 'Benar $matchedExpectedCount/${expectedOptions.length}'
      : null;

  QuestionDetailResult copyWith({
    Set<String>? detectedOptions,
    Set<String>? expectedOptions,
    AnswerStatus? status,
    bool? needsCheck,
    Map<String, double>? fillRatios,
  }) {
    return QuestionDetailResult(
      number: number,
      type: type,
      detectedOptions: detectedOptions ?? this.detectedOptions,
      expectedOptions: expectedOptions ?? this.expectedOptions,
      status: status ?? this.status,
      needsCheck: needsCheck ?? this.needsCheck,
      fillRatios: fillRatios ?? this.fillRatios,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'number': number,
      'type': type.name,
      'detected_options': detectedOptions.toList()..sort(),
      'expected_options': expectedOptions.toList()..sort(),
      'status': status.name,
      'needs_check': needsCheck,
    };
  }

  factory QuestionDetailResult.fromJson(Map<String, dynamic> json) {
    final status = AnswerStatus.values.firstWhere(
      (s) => s.name == json['status'],
      orElse: () => AnswerStatus.wrong,
    );
    return QuestionDetailResult(
      number: (json['number'] as num).toInt(),
      type: QuestionType.values.firstWhere(
        (t) => t.name == json['type'],
        orElse: () => QuestionType.pgBiasa,
      ),
      detectedOptions: ((json['detected_options'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toSet(),
      expectedOptions: ((json['expected_options'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toSet(),
      status: status,
      needsCheck: (json['needs_check'] as bool?) ??
          (status == AnswerStatus.needsCheck),
    );
  }
}

/// Summary score for one of the four LJK question types.
class SectionScore {
  const SectionScore({
    required this.correct,
    required this.wrong,
    this.blank = 0,
    this.multiMarked = 0,
    this.needsCheck = 0,
  });

  final int correct;
  final int wrong;
  final int blank;
  final int multiMarked;
  final int needsCheck;

  int get total => correct + wrong;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'correct': correct,
      'wrong': wrong,
      'blank': blank,
      'multi_marked': multiMarked,
      'needs_check': needsCheck,
    };
  }

  factory SectionScore.fromJson(Map<String, dynamic> json) {
    return SectionScore(
      correct: (json['correct'] as num?)?.toInt() ?? 0,
      wrong: (json['wrong'] as num?)?.toInt() ?? 0,
      blank: (json['blank'] as num?)?.toInt() ?? 0,
      multiMarked: (json['multi_marked'] as num?)?.toInt() ?? 0,
      needsCheck: (json['needs_check'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Complete persisted scan and grading record for one student (`riwayat_ljk.json`).
class ScanResult implements Comparable<ScanResult> {
  const ScanResult({
    required this.studentId,
    required this.nama,
    required this.kelas,
    required this.noAbsen,
    required this.packageType,
    required this.pgBiasa,
    required this.pgKompleks,
    required this.benarSalah,
    required this.menjodohkan,
    required this.scannedAt,
    this.ocrConfidence = 1.0,
    this.details = const <QuestionDetailResult>[],
  });

  final String studentId;
  final String nama;
  final String kelas;
  final int noAbsen;
  final ExamPackage packageType;
  final SectionScore pgBiasa;
  final SectionScore pgKompleks;
  final SectionScore benarSalah;
  final SectionScore menjodohkan;
  final DateTime scannedAt;
  final double ocrConfidence;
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

  int get totalSoal => totalBenar + totalSalah;

  ScanResult copyWith({
    Student? student,
    ExamPackage? packageType,
    SectionScore? pgBiasa,
    SectionScore? pgKompleks,
    SectionScore? benarSalah,
    SectionScore? menjodohkan,
    DateTime? scannedAt,
    double? ocrConfidence,
    List<QuestionDetailResult>? details,
  }) {
    return ScanResult(
      studentId: student?.id ?? studentId,
      nama: student?.nama ?? nama,
      kelas: student?.kelas ?? kelas,
      noAbsen: student?.noAbsen ?? noAbsen,
      packageType: packageType ?? this.packageType,
      pgBiasa: pgBiasa ?? this.pgBiasa,
      pgKompleks: pgKompleks ?? this.pgKompleks,
      benarSalah: benarSalah ?? this.benarSalah,
      menjodohkan: menjodohkan ?? this.menjodohkan,
      scannedAt: scannedAt ?? this.scannedAt,
      ocrConfidence: ocrConfidence ?? this.ocrConfidence,
      details: details ?? this.details,
    );
  }

  @override
  int compareTo(ScanResult other) {
    final idxA = kAllClasses.indexOf(kelas);
    final idxB = kAllClasses.indexOf(other.kelas);
    final classCmp = (idxA >= 0 ? idxA : 99).compareTo(idxB >= 0 ? idxB : 99);
    if (classCmp != 0) return classCmp;
    final absenCmp = noAbsen.compareTo(other.noAbsen);
    if (absenCmp != 0) return absenCmp;
    return studentId.compareTo(other.studentId);
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'student_id': studentId,
      'nama': nama,
      'kelas': kelas,
      'no_absen': noAbsen,
      'package_type': packageType.shortCode,
      'pg_biasa': pgBiasa.toJson(),
      'pg_kompleks': pgKompleks.toJson(),
      'benar_salah': benarSalah.toJson(),
      'menjodohkan': menjodohkan.toJson(),
      'total_benar': totalBenar,
      'total_salah': totalSalah,
      'scanned_at': scannedAt.toIso8601String(),
      'ocr_confidence': ocrConfidence,
      if (details.isNotEmpty)
        'details': details.map((d) => d.toJson()).toList(),
    };
  }

  factory ScanResult.fromJson(Map<String, dynamic> json) {
    return ScanResult(
      studentId: json['student_id'] as String,
      nama: json['nama'] as String,
      kelas: json['kelas'] as String,
      noAbsen: (json['no_absen'] as num).toInt(),
      packageType: ExamPackage.fromCode(json['package_type'] as String?),
      pgBiasa: SectionScore.fromJson(
        (json['pg_biasa'] as Map<String, dynamic>?) ?? const {},
      ),
      pgKompleks: SectionScore.fromJson(
        (json['pg_kompleks'] as Map<String, dynamic>?) ?? const {},
      ),
      benarSalah: SectionScore.fromJson(
        (json['benar_salah'] as Map<String, dynamic>?) ?? const {},
      ),
      menjodohkan: SectionScore.fromJson(
        (json['menjodohkan'] as Map<String, dynamic>?) ?? const {},
      ),
      scannedAt: DateTime.tryParse(json['scanned_at'] as String? ?? '') ??
          DateTime.now(),
      ocrConfidence: (json['ocr_confidence'] as num?)?.toDouble() ?? 1.0,
      details: ((json['details'] as List<dynamic>?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(QuestionDetailResult.fromJson)
          .toList(),
    );
  }
}
