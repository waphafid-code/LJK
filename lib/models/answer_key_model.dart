/// Supported exam package variants.
enum ExamPackage {
  tipeA('TIPE A', 'A'),
  tipeB('TIPE B', 'B');

  const ExamPackage(this.label, this.shortCode);

  final String label;
  final String shortCode;

  static ExamPackage fromCode(String? value) {
    final normalized = (value ?? '').trim().toUpperCase();
    if (normalized == 'B' || normalized == 'TIPE B' || normalized == 'TIPE_B') {
      return ExamPackage.tipeB;
    }
    return ExamPackage.tipeA;
  }
}

/// Supported LJK question types.
enum QuestionType {
  pgBiasa('Pilihan Ganda Biasa', 'PG Biasa'),
  pgKompleks('Pilihan Ganda Kompleks', 'PG Kompleks'),
  benarSalah('Benar / Salah', 'Benar/Salah'),
  menjodohkan('Menjodohkan', 'Menjodohkan');

  const QuestionType(this.label, this.shortLabel);

  final String label;
  final String shortLabel;
}

/// Result of validating a [PackageAnswerKey] configuration.
class AnswerKeyValidationResult {
  const AnswerKeyValidationResult({required this.errors});

  final List<String> errors;

  bool get isValid => errors.isEmpty;
}

/// Answer key definition for one exam package ([ExamPackage.tipeA] or [ExamPackage.tipeB]).
class PackageAnswerKey {
  const PackageAnswerKey({
    required this.packageType,
    required this.pgBiasa,
    required this.pgKompleks,
    required this.benarSalah,
    required this.menjodohkan,
  });

  final ExamPackage packageType;
  final List<String> pgBiasa;
  final List<Set<String>> pgKompleks;
  final List<String> benarSalah;
  final List<String> menjodohkan;

  static const Set<String> allowedPgOptions = <String>{'A', 'B', 'C', 'D', 'E'};
  static const Set<String> allowedBsOptions = <String>{'B', 'S'};
  static const Set<String> allowedMatchOptions = <String>{
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
  };

  int get totalQuestions =>
      pgBiasa.length + pgKompleks.length + benarSalah.length + menjodohkan.length;

  /// Number of option columns needed by the matching section (5 for A-E, 6 if F appears).
  int get menjodohkanOptionCount =>
      menjodohkan.any((e) => e.toUpperCase() == 'F') ? 6 : 5;

  PackageAnswerKey copyWith({
    ExamPackage? packageType,
    List<String>? pgBiasa,
    List<Set<String>>? pgKompleks,
    List<String>? benarSalah,
    List<String>? menjodohkan,
  }) {
    return PackageAnswerKey(
      packageType: packageType ?? this.packageType,
      pgBiasa: pgBiasa ?? this.pgBiasa,
      pgKompleks: pgKompleks ?? this.pgKompleks,
      benarSalah: benarSalah ?? this.benarSalah,
      menjodohkan: menjodohkan ?? this.menjodohkan,
    );
  }

  /// Validates that all sections have at least 1 item and valid option letters.
  AnswerKeyValidationResult validate() {
    final errors = <String>[];

    if (pgBiasa.isEmpty) {
      errors.add('PG Biasa minimal harus memiliki 1 nomor soal.');
    }
    for (var i = 0; i < pgBiasa.length; i++) {
      final ans = pgBiasa[i].trim().toUpperCase();
      if (!allowedPgOptions.contains(ans)) {
        errors.add('PG Biasa no. ${i + 1}: opsi "$ans" harus A-E.');
      }
    }

    if (pgKompleks.isEmpty) {
      errors.add('PG Kompleks minimal harus memiliki 1 nomor soal.');
    }
    final complexStart = pgBiasa.length + 1;
    for (var i = 0; i < pgKompleks.length; i++) {
      final set = pgKompleks[i].map((e) => e.trim().toUpperCase()).toSet();
      if (set.isEmpty || !set.every(allowedPgOptions.contains)) {
        errors.add(
          'PG Kompleks no. ${complexStart + i}: minimal 1 opsi valid A-E.',
        );
      }
    }

    if (benarSalah.isEmpty) {
      errors.add('Benar / Salah minimal harus memiliki 1 nomor soal.');
    }
    final bsStart = pgBiasa.length + pgKompleks.length + 1;
    for (var i = 0; i < benarSalah.length; i++) {
      final ans = benarSalah[i].trim().toUpperCase();
      if (!allowedBsOptions.contains(ans)) {
        errors.add('Benar/Salah no. ${bsStart + i}: opsi "$ans" harus B atau S.');
      }
    }

    if (menjodohkan.isEmpty) {
      errors.add('Menjodohkan minimal harus memiliki 1 nomor soal.');
    }
    final matchStart =
        pgBiasa.length + pgKompleks.length + benarSalah.length + 1;
    for (var i = 0; i < menjodohkan.length; i++) {
      final ans = menjodohkan[i].trim().toUpperCase();
      if (!allowedMatchOptions.contains(ans)) {
        errors.add(
          'Menjodohkan no. ${matchStart + i}: opsi "$ans" harus A-F.',
        );
      }
    }

    return AnswerKeyValidationResult(errors: errors);
  }

  /// Parses single-choice answers from comma, semicolon, or newline-separated text.
  /// Handles optional question number prefixes like `1. A` or `26: B`.
  static List<String> parseSingleChoiceList(
    String raw, {
    required Set<String> allowed,
  }) {
    final normalized = raw.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) return <String>[];

    // Split on newlines, commas, or semicolons.
    final tokens = normalized
        .split(RegExp(r'[\n,;]+'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty);

    final results = <String>[];
    for (final token in tokens) {
      var cleaned = token.toUpperCase();
      // Strip leading numbering like "1. " or "26) " or "26: "
      cleaned = cleaned.replaceFirst(RegExp(r'^\d+\s*[\.\:\)\-]\s*'), '').trim();
      if (cleaned == 'BENAR') cleaned = 'B';
      if (cleaned == 'SALAH') cleaned = 'S';
      if (cleaned.isEmpty) continue;
      // Extract single valid token or keep invalid value so validator can catch it.
      if (cleaned.length == 1 || allowed.contains(cleaned)) {
        results.add(cleaned);
      } else {
        // Handle space-separated letters on one line (e.g. "A B C D").
        final spaceParts = cleaned.split(RegExp(r'\s+'));
        for (final p in spaceParts) {
          if (p.isNotEmpty) {
            results.add(p == 'BENAR' ? 'B' : (p == 'SALAH' ? 'S' : p));
          }
        }
      }
    }
    return results;
  }

  /// Parses multi-choice complex answers separated by newlines or semicolons.
  /// Each line represents one question, e.g. `16. A, C, D` or `A,C`.
  static List<Set<String>> parseComplexChoiceList(
    String raw, {
    required Set<String> allowed,
  }) {
    final normalized = raw.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) return <Set<String>>[];

    final lines = normalized
        .split(RegExp(r'[\n;]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);

    final results = <Set<String>>[];
    for (final line in lines) {
      var cleaned = line.toUpperCase();
      cleaned = cleaned.replaceFirst(RegExp(r'^\d+\s*[\.\:\)\-]\s*'), '').trim();
      final rawTokens = cleaned
          .split(RegExp(r'[\s,]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty);
      final parts = <String>{};
      for (final token in rawTokens) {
        if (token.length > 1 && token.split('').every(allowed.contains)) {
          parts.addAll(token.split(''));
        } else {
          parts.add(token);
        }
      }
      if (parts.isNotEmpty) {
        results.add(parts);
      }
    }
    return results;
  }

  String formatPgBiasa() => pgBiasa.join(', ');

  String formatPgKompleks() =>
      pgKompleks.map((set) => (set.toList()..sort()).join(',')).join('\n');

  String formatBenarSalah() => benarSalah.join(', ');

  String formatMenjodohkan() => menjodohkan.join(', ');

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'package_type': packageType.shortCode,
      'pg_biasa': pgBiasa,
      'pg_kompleks': pgKompleks
          .map((set) => (set.toList()..sort()))
          .toList(),
      'benar_salah': benarSalah,
      'menjodohkan': menjodohkan,
    };
  }

  factory PackageAnswerKey.fromJson(
    Map<String, dynamic> json, {
    required ExamPackage fallbackPackage,
  }) {
    final pkg = ExamPackage.fromCode(
      (json['package_type'] as String?) ?? fallbackPackage.shortCode,
    );
    final pgBiasa = ((json['pg_biasa'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString().trim().toUpperCase())
        .toList();
    final pgKompleks = ((json['pg_kompleks'] as List<dynamic>?) ?? const [])
        .map(
          (e) => (e as List<dynamic>)
              .map((opt) => opt.toString().trim().toUpperCase())
              .toSet(),
        )
        .toList();
    final benarSalah = ((json['benar_salah'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString().trim().toUpperCase())
        .toList();
    final menjodohkan = ((json['menjodohkan'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString().trim().toUpperCase())
        .toList();

    return PackageAnswerKey(
      packageType: pkg,
      pgBiasa: pgBiasa,
      pgKompleks: pgKompleks,
      benarSalah: benarSalah,
      menjodohkan: menjodohkan,
    );
  }
}

/// Top-level persisted answer key and OMR sensitivity configuration (`kunci_jawaban.json`).
class AnswerKeyConfig {
  /// Frozen default fill threshold (0.42). Kept in sync with
  /// `OmrProcessorService.defaultFillThreshold`; do not change the
  /// default — a user adjustment is a deliberate, between-batches change
  /// via [copyWith], never a silent per-scan tweak.
  static const double defaultFillThreshold = 0.42;

  const AnswerKeyConfig({
    required this.tipeA,
    required this.tipeB,
    this.fillThreshold = defaultFillThreshold,
  });

  final PackageAnswerKey tipeA;
  final PackageAnswerKey tipeB;

  /// User-adjustable OMR sensitivity (clamped to 0.25..0.65 by [copyWith]
  /// and [fromJson]).
  ///
  /// Freeze rule (Part C): capture this value ONCE per grading batch and
  /// pass the same value to every `processImage` / `evaluateAnswers`
  /// call in that batch. It must not change mid-batch: identical marks
  /// would otherwise grade differently across scans of the same sheet.
  /// The answer key itself is unaffected by this value.
  final double fillThreshold;

  /// Single choke point mapping a package to its answer key. The mapping
  /// is fixed and must never be inverted: Type A ALWAYS grades with
  /// [tipeA] and Type B ALWAYS grades with [tipeB] — in initial grading,
  /// in re-grading after a manual toggle change, and in re-grading after
  /// a detected-package change. Every grading path in the app
  /// (`AppStateProvider.processCapturedImage`, `reprocessForPackage`,
  /// `reannotateManualEdits`, `OmrProcessorService.processImage`) must go
  /// through this method rather than indexing `tipeA`/`tipeB` directly,
  /// so a future swap can only happen here and is covered by
  /// `test/package_swap_test.dart`.
  PackageAnswerKey forPackage(ExamPackage pkg) =>
      pkg == ExamPackage.tipeA ? tipeA : tipeB;

  /// Returns `true` when TIPE A and TIPE B contain identical answer keys across
  /// all four sections, signaling a likely accidental copy-paste swap.
  bool get hasIdenticalPackages {
    if (tipeA.pgBiasa.length != tipeB.pgBiasa.length ||
        tipeA.pgKompleks.length != tipeB.pgKompleks.length ||
        tipeA.benarSalah.length != tipeB.benarSalah.length ||
        tipeA.menjodohkan.length != tipeB.menjodohkan.length) {
      return false;
    }
    for (var i = 0; i < tipeA.pgBiasa.length; i++) {
      if (tipeA.pgBiasa[i].trim().toUpperCase() !=
          tipeB.pgBiasa[i].trim().toUpperCase()) {
        return false;
      }
    }
    for (var i = 0; i < tipeA.pgKompleks.length; i++) {
      final a = tipeA.pgKompleks[i].map((e) => e.trim().toUpperCase()).toSet();
      final b = tipeB.pgKompleks[i].map((e) => e.trim().toUpperCase()).toSet();
      if (a.length != b.length || !a.containsAll(b)) {
        return false;
      }
    }
    for (var i = 0; i < tipeA.benarSalah.length; i++) {
      if (tipeA.benarSalah[i].trim().toUpperCase() !=
          tipeB.benarSalah[i].trim().toUpperCase()) {
        return false;
      }
    }
    for (var i = 0; i < tipeA.menjodohkan.length; i++) {
      if (tipeA.menjodohkan[i].trim().toUpperCase() !=
          tipeB.menjodohkan[i].trim().toUpperCase()) {
        return false;
      }
    }
    return true;
  }

  AnswerKeyConfig copyWith({
    PackageAnswerKey? tipeA,
    PackageAnswerKey? tipeB,
    double? fillThreshold,
  }) {
    return AnswerKeyConfig(
      tipeA: tipeA ?? this.tipeA,
      tipeB: tipeB ?? this.tipeB,
      fillThreshold: (fillThreshold ?? this.fillThreshold).clamp(0.25, 0.65),
    );
  }

  static List<String> essayGuides(ExamPackage pkg) {
    if (pkg == ExamPackage.tipeA) {
      return const <String>[
        '36. Jejak digital (Digital footprint)',
        '37. Digitalisasi budaya / kebudayaan',
        '38. Atribusi / pencantuman sumber karya',
        '39. Access Point (AP / Wireless AP)',
        '40. Star / Topologi Star (Bintang)',
      ];
    }
    return const <String>[
      '36. Dua pengolah kata (contoh: Microsoft Word & Google Docs)',
      '37. Verifikasi kebenaran, cantumkan sumber, etika & izin, tidak menyesatkan',
      '38. Ganti sandi, aktifkan 2FA, keluar sesi asing, cek pemulihan akun',
      '39. Programmer (penulis & pengembang kode aplikasi)',
      '40. Saring sebelum sebar, tolak hoaks/ujaran kebencian, laporkan konten negatif',
    ];
  }

  /// Default keys initialized from official SMAN 4 Padang ASAS Ganjil Informatika 2026/2027 keys.
  factory AnswerKeyConfig.defaults() {
    return const AnswerKeyConfig(
      fillThreshold: defaultFillThreshold,
      tipeA: PackageAnswerKey(
        packageType: ExamPackage.tipeA,
        pgBiasa: <String>[
          'C',
          'A',
          'E',
          'B',
          'D',
          'B',
          'E',
          'A',
          'C',
          'D',
          'A',
          'E',
          'C',
          'B',
          'D',
        ],
        pgKompleks: <Set<String>>[
          {'A', 'C', 'E'},
          {'B', 'D'},
          {'A', 'B', 'D'},
          {'C', 'E'},
          {'A', 'D', 'E'},
          {'B', 'C'},
          {'A', 'C', 'D'},
          {'B', 'E'},
          {'A', 'D'},
          {'B', 'C', 'E'},
        ],
        benarSalah: <String>['B', 'S', 'S', 'B', 'S'],
        menjodohkan: <String>['D', 'F', 'A', 'E', 'B'],
      ),
      tipeB: PackageAnswerKey(
        packageType: ExamPackage.tipeB,
        pgBiasa: <String>[
          'A',
          'C',
          'B',
          'C',
          'B',
          'A',
          'C',
          'B',
          'C',
          'B',
          'B',
          'C',
          'B',
          'A',
          'B',
        ],
        pgKompleks: <Set<String>>[
          {'A', 'C', 'D'},
          {'A', 'B', 'C'},
          {'A', 'C', 'D'},
          {'A', 'C', 'E'},
          {'A', 'B', 'C'},
          {'A', 'B', 'C'},
          {'A', 'B', 'E'},
          {'A', 'B', 'D'},
          {'A', 'E'},
          {'A', 'B', 'D'},
        ],
        benarSalah: <String>['B', 'S', 'B', 'B', 'S'],
        menjodohkan: <String>['A', 'B', 'C', 'D', 'E'],
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'fill_threshold': fillThreshold,
      'tipe_a': tipeA.toJson(),
      'tipe_b': tipeB.toJson(),
    };
  }

  factory AnswerKeyConfig.fromJson(Map<String, dynamic> json) {
    final defaults = AnswerKeyConfig.defaults();
    return AnswerKeyConfig(
      fillThreshold: ((json['fill_threshold'] as num?)?.toDouble() ??
              defaultFillThreshold)
          .clamp(0.25, 0.65),
      tipeA: json['tipe_a'] is Map<String, dynamic>
          ? PackageAnswerKey.fromJson(
              json['tipe_a'] as Map<String, dynamic>,
              fallbackPackage: ExamPackage.tipeA,
            )
          : defaults.tipeA,
      tipeB: json['tipe_b'] is Map<String, dynamic>
          ? PackageAnswerKey.fromJson(
              json['tipe_b'] as Map<String, dynamic>,
              fallbackPackage: ExamPackage.tipeB,
            )
          : defaults.tipeB,
    );
  }
}
