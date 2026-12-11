import 'package:flutter/material.dart';

import '../models/scan_result_model.dart';

/// Displays prominent Green (`BENAR`) and Red (`SALAH`) hero summary cards
/// alongside the 2x2 Swiss grid breakdown for all 4 question types.
class QuestionBreakdownCard extends StatelessWidget {
  const QuestionBreakdownCard({
    super.key,
    required this.pgBiasa,
    required this.pgKompleks,
    required this.benarSalah,
    required this.menjodohkan,
    required this.totalBenar,
    required this.totalSalah,
  });

  final SectionScore pgBiasa;
  final SectionScore pgKompleks;
  final SectionScore benarSalah;
  final SectionScore menjodohkan;
  final int totalBenar;
  final int totalSalah;

  static const Color _greenInk = Color(0xFF059669);
  static const Color _greenFill = Color(0xFFECFDF5);
  static const Color _greenBorder = Color(0xFF6EE7B7);

  static const Color _redInk = Color(0xFFDC2626);
  static const Color _redFill = Color(0xFFFEF2F2);
  static const Color _redBorder = Color(0xFFFCA5A5);

  static const Color _navy = Color(0xFF0F172A);
  static const Color _slate = Color(0xFF475569);

  @override
  Widget build(BuildContext context) {
    final totalSoal = totalBenar + totalSalah;
    final accuracyPct =
        totalSoal > 0 ? ((totalBenar / totalSoal) * 100).round() : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Prominent Green (Benar) vs Red (Salah) Hero Summary Row
        Row(
          children: [
            Expanded(
              child: _HeroVerdictTile(
                label: 'BENAR',
                count: totalBenar,
                total: totalSoal,
                icon: Icons.check_circle_rounded,
                inkColor: _greenInk,
                fillColor: _greenFill,
                borderColor: _greenBorder,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _HeroVerdictTile(
                label: 'SALAH',
                count: totalSalah,
                total: totalSoal,
                icon: Icons.cancel_rounded,
                inkColor: _redInk,
                fillColor: _redFill,
                borderColor: _redBorder,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _navy,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Text(
                'TOTAL $totalSoal BUTIR SOAL',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              const Spacer(),
              Text(
                'Ketepatan: $accuracyPct%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2x2 Per-Section Flat Swiss Breakdown
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.52,
          children: [
            _SectionTile(
              title: 'PG Biasa',
              score: pgBiasa,
            ),
            _SectionTile(
              title: 'PG Kompleks',
              score: pgKompleks,
            ),
            _SectionTile(
              title: 'Benar / Salah',
              score: benarSalah,
            ),
            _SectionTile(
              title: 'Menjodohkan',
              score: menjodohkan,
            ),
          ],
        ),
      ],
    );
  }
}

class _HeroVerdictTile extends StatelessWidget {
  const _HeroVerdictTile({
    required this.label,
    required this.count,
    required this.total,
    required this.icon,
    required this.inkColor,
    required this.fillColor,
    required this.borderColor,
  });

  final String label;
  final int count;
  final int total;
  final IconData icon;
  final Color inkColor;
  final Color fillColor;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Row(
        children: [
          Icon(icon, color: inkColor, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: inkColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.7,
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '$count',
                      style: TextStyle(
                        color: inkColor,
                        fontSize: 28,
                        height: 1.05,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '/ $total',
                      style: TextStyle(
                        color: inkColor.withValues(alpha: 0.78),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTile extends StatelessWidget {
  const _SectionTile({
    required this.title,
    required this.score,
  });

  final String title;
  final SectionScore score;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: QuestionBreakdownCard._navy,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                ),
              ),
              Text(
                '${score.total} soal',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: QuestionBreakdownCard._slate,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: _ScoreValuePill(
                  value: score.correct,
                  caption: 'Benar',
                  color: QuestionBreakdownCard._greenInk,
                  bgColor: QuestionBreakdownCard._greenFill,
                  borderColor: QuestionBreakdownCard._greenBorder,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ScoreValuePill(
                  value: score.wrong,
                  caption: 'Salah',
                  color: QuestionBreakdownCard._redInk,
                  bgColor: QuestionBreakdownCard._redFill,
                  borderColor: QuestionBreakdownCard._redBorder,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ScoreValuePill extends StatelessWidget {
  const _ScoreValuePill({
    required this.value,
    required this.caption,
    required this.color,
    required this.bgColor,
    required this.borderColor,
  });

  final int value;
  final String caption;
  final Color color;
  final Color bgColor;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: borderColor.withValues(alpha: 0.7)),
      ),
      child: Column(
        children: [
          Text(
            '$value',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                  height: 1.1,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
          const SizedBox(height: 1),
          Text(
            caption,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                ),
          ),
        ],
      ),
    );
  }
}
