/// Identity recognition mode for LJK student identification.
enum IdentityReadMode {
  pencilHandwriting('Mode A: Tulisan Tangan Pensil 2B'),
  omrIdentityGrid('Mode B: Grid Bulatan OMR Identitas');

  const IdentityReadMode(this.label);

  final String label;

  static IdentityReadMode fromName(String? value) {
    if (value == IdentityReadMode.omrIdentityGrid.name) {
      return IdentityReadMode.omrIdentityGrid;
    }
    return IdentityReadMode.pencilHandwriting;
  }
}

/// Normalized rectangular bounding box (`0.0` to `1.0`) relative to sheet/answer box dimensions.
class NormalizedRect {
  const NormalizedRect({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left;
  final double top;
  final double width;
  final double height;

  double get right => (left + width).clamp(0.0, 1.0);
  double get bottom => (top + height).clamp(0.0, 1.0);

  NormalizedRect copyWith({
    double? left,
    double? top,
    double? width,
    double? height,
  }) {
    final l = (left ?? this.left).clamp(0.0, 0.975);
    final t = (top ?? this.top).clamp(0.0, 0.975);
    final w = (width ?? this.width).clamp(0.025, 1.0 - l);
    final h = (height ?? this.height).clamp(0.025, 1.0 - t);
    return NormalizedRect(left: l, top: t, width: w, height: h);
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'left': left,
      'top': top,
      'width': width,
      'height': height,
    };
  }

  factory NormalizedRect.fromJson(
    Map<String, dynamic> json, {
    required NormalizedRect fallback,
  }) {
    final l = ((json['left'] as num?)?.toDouble() ?? fallback.left)
        .clamp(0.0, 0.975);
    final t = ((json['top'] as num?)?.toDouble() ?? fallback.top)
        .clamp(0.0, 0.975);
    final w = ((json['width'] as num?)?.toDouble() ?? fallback.width)
        .clamp(0.025, 1.0 - l);
    final h = ((json['height'] as num?)?.toDouble() ?? fallback.height)
        .clamp(0.025, 1.0 - t);
    return NormalizedRect(left: l, top: t, width: w, height: h);
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is NormalizedRect &&
            (other.left - left).abs() < 1e-6 &&
            (other.top - top).abs() < 1e-6 &&
            (other.width - width).abs() < 1e-6 &&
            (other.height - height).abs() < 1e-6);
  }

  @override
  int get hashCode => Object.hash(left, top, width, height);
}

/// Persisted visual calibration layout (`layout_config.json`) for LJK identity & answer zones.
/// Default coordinates match the real SMAN 4 Padang ASAS Ganjil LJK sheet.
class LayoutConfig {
  const LayoutConfig({
    this.identityMode = IdentityReadMode.pencilHandwriting,
    this.pgBiasaColumnCount = 3,
    this.pgBiasaRowsPerColumn = 10,
    this.pgKompleksTotalRows = 10,
    this.pgKompleksColumnCount = 6,
    this.benarSalahTotalRows = 10,
    this.menjodohkanTotalRows = 10,
    this.menjodohkanColumnCount = 6,
    required this.headerRect,
    required this.classBoxRect,
    this.packageBoxRect = const NormalizedRect(
      left: 0.69,
      top: 0.136,
      width: 0.25,
      height: 0.048,
    ),
    required this.identityClassGridRect,
    required this.identityAbsenGridRect,
    required this.identityNameGridRect,
    this.identityPackageGridRect = const NormalizedRect(
      left: 0.04,
      top: 0.23,
      width: 0.24,
      height: 0.05,
    ),
    required this.pgBiasaRect,
    required this.pgKompleksRect,
    required this.benarSalahRect,
    required this.menjodohkanRect,
  });

  /// Selected identity detection mode (Mode A handwriting OCR vs Mode B OMR bubble grid).
  final IdentityReadMode identityMode;

  /// Number of parallel question columns inside [pgBiasaRect] (default 3 on SMAN 4 LJK: 1-10, 11-20, 21-30).
  final int pgBiasaColumnCount;

  /// Rows per column inside [pgBiasaRect] (default 10 on SMAN 4 LJK).
  final int pgBiasaRowsPerColumn;

  /// Total pre-printed rows inside [pgKompleksRect] (default 10).
  final int pgKompleksTotalRows;

  /// Pre-printed option bubble columns in [pgKompleksRect] (6 for A-F on SMAN 4 LJK, or 5 for A-E).
  final int pgKompleksColumnCount;

  /// Total pre-printed rows inside [benarSalahRect] (default 10; top N active rows are graded).
  final int benarSalahTotalRows;

  /// Total pre-printed rows inside [menjodohkanRect] (default 10; top N active rows are graded).
  final int menjodohkanTotalRows;

  /// Fixed template column count for Menjodohkan bubble grid (5 for A-E, 6 for A-F)
  /// shared consistently across both Tipe A and Tipe B sheets.
  final int menjodohkanColumnCount;

  /// Mode A: Student Name handwriting box on raw captured image.
  final NormalizedRect headerRect;

  /// Mode A: Student Class (`X E.1`..`X E.6`) box on raw captured image.
  final NormalizedRect classBoxRect;

  /// Mode A: Package label (`TIPE SOAL A / TIPE SOAL B`) box on raw captured image.
  final NormalizedRect packageBoxRect;

  /// Mode B: 6-bubble Class grid (`X E.1`..`X E.6`) on raw captured image.
  final NormalizedRect identityClassGridRect;

  /// Mode B: 2-digit Absen grid (`0-9` x 2 columns) on raw captured image.
  final NormalizedRect identityAbsenGridRect;

  /// Mode B: Letter name bubble grid (`A-Z` x columns) on raw captured image.
  final NormalizedRect identityNameGridRect;

  /// Mode B: 2-bubble Package grid (`TIPE A / TIPE B`) on raw captured image.
  final NormalizedRect identityPackageGridRect;

  /// PG Biasa bubble grid box inside the warped answer area.
  final NormalizedRect pgBiasaRect;

  /// PG Kompleks bubble grid box inside the warped answer area.
  final NormalizedRect pgKompleksRect;

  /// Benar / Salah bubble grid box inside the warped answer area.
  final NormalizedRect benarSalahRect;

  /// Menjodohkan bubble grid box inside the warped answer area.
  final NormalizedRect menjodohkanRect;

  /// True when the four OMR answer rectangles still match SMAN 4 default geometry.
  bool get usesDefaultSman4AnswerBoxes {
    final def = LayoutConfig.defaults();
    return pgBiasaColumnCount == def.pgBiasaColumnCount &&
        pgBiasaRowsPerColumn == def.pgBiasaRowsPerColumn &&
        pgBiasaRect == def.pgBiasaRect &&
        pgKompleksRect == def.pgKompleksRect &&
        benarSalahRect == def.benarSalahRect &&
        menjodohkanRect == def.menjodohkanRect;
  }

  factory LayoutConfig.defaults() {
    return const LayoutConfig(
      identityMode: IdentityReadMode.pencilHandwriting,
      pgBiasaColumnCount: 3,
      pgBiasaRowsPerColumn: 10,
      pgKompleksTotalRows: 10,
      pgKompleksColumnCount: 6,
      benarSalahTotalRows: 10,
      menjodohkanTotalRows: 10,
      menjodohkanColumnCount: 6,
      headerRect: NormalizedRect(left: 0.10, top: 0.134, width: 0.45, height: 0.088),
      classBoxRect: NormalizedRect(left: 0.10, top: 0.160, width: 0.45, height: 0.075),
      packageBoxRect: NormalizedRect(left: 0.68, top: 0.130, width: 0.27, height: 0.080),
      identityClassGridRect: NormalizedRect(left: 0.04, top: 0.03, width: 0.24, height: 0.20),
      identityAbsenGridRect: NormalizedRect(left: 0.30, top: 0.03, width: 0.14, height: 0.20),
      identityNameGridRect: NormalizedRect(left: 0.46, top: 0.03, width: 0.50, height: 0.22),
      identityPackageGridRect: NormalizedRect(left: 0.04, top: 0.23, width: 0.24, height: 0.05),
      pgBiasaRect: NormalizedRect(left: 0.180, top: 0.251, width: 0.686, height: 0.151),
      pgKompleksRect: NormalizedRect(left: 0.172, top: 0.452, width: 0.180, height: 0.155),
      benarSalahRect: NormalizedRect(left: 0.483, top: 0.453, width: 0.072, height: 0.153),
      menjodohkanRect: NormalizedRect(left: 0.699, top: 0.454, width: 0.192, height: 0.155),
    );
  }

  LayoutConfig copyWith({
    IdentityReadMode? identityMode,
    int? pgBiasaColumnCount,
    int? pgBiasaRowsPerColumn,
    int? pgKompleksTotalRows,
    int? pgKompleksColumnCount,
    int? benarSalahTotalRows,
    int? menjodohkanTotalRows,
    int? menjodohkanColumnCount,
    NormalizedRect? headerRect,
    NormalizedRect? classBoxRect,
    NormalizedRect? packageBoxRect,
    NormalizedRect? identityClassGridRect,
    NormalizedRect? identityAbsenGridRect,
    NormalizedRect? identityNameGridRect,
    NormalizedRect? identityPackageGridRect,
    NormalizedRect? pgBiasaRect,
    NormalizedRect? pgKompleksRect,
    NormalizedRect? benarSalahRect,
    NormalizedRect? menjodohkanRect,
  }) {
    final cols = (menjodohkanColumnCount ?? this.menjodohkanColumnCount).clamp(
      5,
      6,
    );
    return LayoutConfig(
      identityMode: identityMode ?? this.identityMode,
      pgBiasaColumnCount: (pgBiasaColumnCount ?? this.pgBiasaColumnCount).clamp(1, 3),
      pgBiasaRowsPerColumn:
          (pgBiasaRowsPerColumn ?? this.pgBiasaRowsPerColumn).clamp(5, 30),
      pgKompleksTotalRows:
          (pgKompleksTotalRows ?? this.pgKompleksTotalRows).clamp(1, 20),
      pgKompleksColumnCount:
          (pgKompleksColumnCount ?? this.pgKompleksColumnCount).clamp(5, 6),
      benarSalahTotalRows:
          (benarSalahTotalRows ?? this.benarSalahTotalRows).clamp(1, 20),
      menjodohkanTotalRows:
          (menjodohkanTotalRows ?? this.menjodohkanTotalRows).clamp(1, 20),
      menjodohkanColumnCount: cols,
      headerRect: headerRect ?? this.headerRect,
      classBoxRect: classBoxRect ?? this.classBoxRect,
      packageBoxRect: packageBoxRect ?? this.packageBoxRect,
      identityClassGridRect:
          identityClassGridRect ?? this.identityClassGridRect,
      identityAbsenGridRect:
          identityAbsenGridRect ?? this.identityAbsenGridRect,
      identityNameGridRect: identityNameGridRect ?? this.identityNameGridRect,
      identityPackageGridRect:
          identityPackageGridRect ?? this.identityPackageGridRect,
      pgBiasaRect: pgBiasaRect ?? this.pgBiasaRect,
      pgKompleksRect: pgKompleksRect ?? this.pgKompleksRect,
      benarSalahRect: benarSalahRect ?? this.benarSalahRect,
      menjodohkanRect: menjodohkanRect ?? this.menjodohkanRect,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'identity_mode': identityMode.name,
      'pg_biasa_column_count': pgBiasaColumnCount,
      'pg_biasa_rows_per_column': pgBiasaRowsPerColumn,
      'pg_kompleks_total_rows': pgKompleksTotalRows,
      'pg_kompleks_column_count': pgKompleksColumnCount,
      'benar_salah_total_rows': benarSalahTotalRows,
      'menjodohkan_total_rows': menjodohkanTotalRows,
      'menjodohkan_column_count': menjodohkanColumnCount,
      'header_rect': headerRect.toJson(),
      'class_box_rect': classBoxRect.toJson(),
      'package_box_rect': packageBoxRect.toJson(),
      'identity_class_grid_rect': identityClassGridRect.toJson(),
      'identity_absen_grid_rect': identityAbsenGridRect.toJson(),
      'identity_name_grid_rect': identityNameGridRect.toJson(),
      'identity_package_grid_rect': identityPackageGridRect.toJson(),
      'pg_biasa_rect': pgBiasaRect.toJson(),
      'pg_kompleks_rect': pgKompleksRect.toJson(),
      'benar_salah_rect': benarSalahRect.toJson(),
      'menjodohkan_rect': menjodohkanRect.toJson(),
    };
  }

  factory LayoutConfig.fromJson(Map<String, dynamic> json) {
    final def = LayoutConfig.defaults();
    NormalizedRect parseRect(String key, NormalizedRect fallback) {
      return json[key] is Map<String, dynamic>
          ? NormalizedRect.fromJson(
              json[key] as Map<String, dynamic>,
              fallback: fallback,
            )
          : fallback;
    }

    int parseInt(String key, int fallback, int minV, int maxV) {
      return ((json[key] as num?)?.toInt() ?? fallback).clamp(minV, maxV);
    }

    return LayoutConfig(
      identityMode: IdentityReadMode.fromName(json['identity_mode'] as String?),
      pgBiasaColumnCount:
          parseInt('pg_biasa_column_count', def.pgBiasaColumnCount, 1, 3),
      pgBiasaRowsPerColumn:
          parseInt('pg_biasa_rows_per_column', def.pgBiasaRowsPerColumn, 5, 30),
      pgKompleksTotalRows:
          parseInt('pg_kompleks_total_rows', def.pgKompleksTotalRows, 1, 20),
      pgKompleksColumnCount:
          parseInt('pg_kompleks_column_count', def.pgKompleksColumnCount, 5, 6),
      benarSalahTotalRows:
          parseInt('benar_salah_total_rows', def.benarSalahTotalRows, 1, 20),
      menjodohkanTotalRows:
          parseInt('menjodohkan_total_rows', def.menjodohkanTotalRows, 1, 20),
      menjodohkanColumnCount:
          parseInt('menjodohkan_column_count', def.menjodohkanColumnCount, 5, 6),
      headerRect: parseRect('header_rect', def.headerRect),
      classBoxRect: parseRect('class_box_rect', def.classBoxRect),
      packageBoxRect: parseRect('package_box_rect', def.packageBoxRect),
      identityClassGridRect:
          parseRect('identity_class_grid_rect', def.identityClassGridRect),
      identityAbsenGridRect:
          parseRect('identity_absen_grid_rect', def.identityAbsenGridRect),
      identityNameGridRect:
          parseRect('identity_name_grid_rect', def.identityNameGridRect),
      identityPackageGridRect:
          parseRect('identity_package_grid_rect', def.identityPackageGridRect),
      pgBiasaRect: parseRect('pg_biasa_rect', def.pgBiasaRect),
      pgKompleksRect: parseRect('pg_kompleks_rect', def.pgKompleksRect),
      benarSalahRect: parseRect('benar_salah_rect', def.benarSalahRect),
      menjodohkanRect: parseRect('menjodohkan_rect', def.menjodohkanRect),
    );
  }
}
