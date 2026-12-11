import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ljk_scanner_uas/widgets/scan_progress_widget.dart';

// Catatan: JANGAN pakai tester.pumpAndSettle() di file ini.
// ScanProgressWidget menjalankan animasi shimmer berulang selama
// pemindaian, jadi pumpAndSettle tidak akan pernah selesai. Pakai
// tester.pump(Duration(...)) dengan durasi eksplisit.

void main() {
  group('ScanProgressState.fromProvider', () {
    test('idle (0.0) saat tidak sedang memproses', () {
      const state = ScanProgressState.initial();
      expect(state.progress, 0.0);
      expect(state.isComplete, isFalse);

      expect(
        ScanProgressState.fromProvider(
          isProcessing: false,
          processingStep: 1,
        ),
        const ScanProgressState.initial(),
      );
      expect(
        ScanProgressState.fromProvider(
          isProcessing: true,
          processingStep: 0,
        ),
        const ScanProgressState.initial(),
      );
    });

    test('processingStep 1 -> Membaca jawaban 1–35… (0.25)', () {
      final state = ScanProgressState.fromProvider(
        isProcessing: true,
        processingStep: 1,
      );
      expect(state.step, ScanStep.membacaJawaban);
      expect(state.step.label, 'Membaca jawaban 1–35…');
      expect(state.progress, 0.25);
    });

    test('processingStep 2 -> Membaca nama… (0.5)', () {
      final state = ScanProgressState.fromProvider(
        isProcessing: true,
        processingStep: 2,
      );
      expect(state.step, ScanStep.membacaNama);
      expect(state.step.label, 'Membaca nama…');
      expect(state.progress, 0.5);
    });

    test('processingStep 3 -> Mendeteksi paket… (0.75)', () {
      final state = ScanProgressState.fromProvider(
        isProcessing: true,
        processingStep: 3,
      );
      expect(state.step, ScanStep.mendeteksiPaket);
      expect(state.step.label, 'Mendeteksi paket…');
      expect(state.progress, 0.75);
    });

    test('nilai progres keempat tahap naik monoton sampai 1.0', () {
      final values = ScanStep.values.map((s) => s.progress).toList();
      expect(values, const [0.25, 0.5, 0.75, 1.0]);
      for (var i = 1; i < values.length; i++) {
        expect(values[i], greaterThan(values[i - 1]));
      }
      expect(ScanStep.menyimpanHasil.label, 'Menyimpan hasil…');
    });
  });

  group('ScanProgressWidget', () {
    Future<void> pumpState(
      WidgetTester tester,
      ScanProgressState state,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(child: ScanProgressWidget(state: state)),
          ),
        ),
      );
      // Bilah 600 ms + shimmer: cukup untuk menyelesaikan animasi bar.
      await tester.pump(const Duration(milliseconds: 700));
    }

    testWidgets('menampilkan label tahap aktif dan persen yang sesuai',
        (tester) async {
      await pumpState(
        tester,
        const ScanProgressState(step: ScanStep.membacaNama, progress: 0.5),
      );

      expect(find.text('Membaca nama…'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('Memproses LJK'), findsOneWidget);
      // Keempat label tahap selalu terlihat (aktif / selesai / menunggu).
      for (final step in ScanStep.values) {
        expect(find.text(step.label), findsOneWidget);
      }
    });

    testWidgets('progres naik monoton 0.25 -> 0.5 -> 0.75 -> 1.0 tanpa error',
        (tester) async {
      const states = [
        ScanProgressState(step: ScanStep.membacaJawaban, progress: 0.25),
        ScanProgressState(step: ScanStep.membacaNama, progress: 0.5),
        ScanProgressState(step: ScanStep.mendeteksiPaket, progress: 0.75),
        ScanProgressState(step: ScanStep.menyimpanHasil, progress: 1.0),
      ];
      const percents = ['25%', '50%', '75%', '100%'];

      for (var i = 0; i < states.length; i++) {
        await pumpState(tester, states[i]);
        expect(find.text(percents[i]), findsOneWidget);
        expect(find.text(states[i].step.label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('tahap sebelumnya bertanda selesai, tahap akhir semua centang',
        (tester) async {
      await pumpState(
        tester,
        const ScanProgressState(
          step: ScanStep.mendeteksiPaket,
          progress: 0.75,
        ),
      );
      // Dua tahap pertama selesai, tahap ketiga aktif, tahap keempat menunggu.
      expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
      expect(
        find.byIcon(Icons.radio_button_checked_rounded),
        findsOneWidget,
      );
      expect(
        find.byIcon(Icons.radio_button_unchecked_rounded),
        findsOneWidget,
      );

      await pumpState(
        tester,
        const ScanProgressState(
          step: ScanStep.menyimpanHasil,
          progress: 1.0,
        ),
      );
      expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(4));
      expect(find.text('100%'), findsOneWidget);
    });
  });
}
