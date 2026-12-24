import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../main.dart';
import '../models.dart';
import '../ui.dart';

/// Tamamlanan koridor geçişleri.
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('d MMM HH:mm', 'tr_TR');
    return AnimatedBuilder(
      animation: tracker,
      builder: (context, _) {
        final ps = tracker.passages;
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Geçmiş', style: K.num(36)),
                      const SizedBox(height: 4),
                      const Text('Geçişlerin ve ortalamaların, km/s',
                          style: TextStyle(fontSize: 14, color: K.muted)),
                    ],
                  ),
                ),
                if (ps.isNotEmpty)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      foregroundColor: K.soft,
                      minimumSize: const Size(0, 44),
                      textStyle: const TextStyle(fontFamily: 'Barlow', fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    onPressed: () => _confirmClear(context),
                    child: const Text('Geçmişi temizle'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (ps.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 120),
                child: Text('Henüz tamamlanmış geçiş yok.',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: K.muted)),
              )
            else ...[
              _Summary(ps),
              const SizedBox(height: 12),
              for (final p in ps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _PassageCard(p, fmt),
                ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Geçmiş silinsin mi?'),
        content: const Text('Tüm geçiş kayıtları silinir. Koridorların silinmez.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sil')),
        ],
      ),
    );
    if (ok == true) await tracker.clearPassages();
  }
}

/// Limit altında kalan geçiş sayısı ve son geçişlerin limite göre çubukları.
class _Summary extends StatelessWidget {
  final List<Passage> ps;
  const _Summary(this.ps);

  @override
  Widget build(BuildContext context) {
    final ok = ps.where((p) => p.withinLimit).length;
    // Listenin başı en yeni geçiş; çubuklar eskiden yeniye sıralanır.
    final recent = ps.take(8).toList().reversed.toList();
    return KCard(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(text: '$ok', children: [
                  TextSpan(text: ' / ${ps.length}', style: K.num(28, color: K.muted)),
                ]),
                style: K.num(56, color: ok == ps.length ? K.green : K.text, weight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              const Text('geçiş limitin altında', style: K.small),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: SizedBox(
              height: 64,
              child: CustomPaint(
                painter: _BarsPainter([for (final p in recent) p.avgKmh - p.limitKmh]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Her geçiş için bir çubuk: yüksekliği ortalamanın limite uzaklığını gösterir,
/// kesik çizgi limittir.
class _BarsPainter extends CustomPainter {
  /// Ortalama eksi limit, km/s (eksi: limitin altında).
  final List<double> diffs;
  _BarsPainter(this.diffs);

  @override
  void paint(Canvas canvas, Size size) {
    const labelW = 36.0;
    const gap = 8.0;
    final w = size.width - labelW;
    final limitY = size.height * 0.28;
    final n = diffs.length;
    final barW = ((w - gap * (n - 1)) / n).clamp(4.0, 28.0);
    for (var i = 0; i < n; i++) {
      // Limitin 15 altı tabana yakın, 5 üstü tepeye yakın.
      final f = ((diffs[i] + 15) / 20).clamp(0.08, 1.0);
      final h = 8 + f * (size.height - 8);
      final x = i * (barW + gap);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(x, size.height - h, barW, h),
          topLeft: const Radius.circular(6),
          topRight: const Radius.circular(6),
        ),
        Paint()..color = diffs[i] > 0 ? K.red : K.green,
      );
    }
    final line = Paint()
      ..color = K.soft
      ..strokeWidth = 2;
    for (double x = 0; x < w; x += 8) {
      canvas.drawLine(Offset(x, limitY), Offset(x + 4, limitY), line);
    }
    final tp = TextPainter(
      text: const TextSpan(text: 'limit', style: TextStyle(fontFamily: 'Barlow', fontSize: 12, color: K.soft)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(size.width - tp.width, limitY - tp.height / 2));
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.diffs.length != diffs.length || old.diffs.join() != diffs.join();
}

class _PassageCard extends StatelessWidget {
  final Passage p;
  final DateFormat fmt;
  const _PassageCard(this.p, this.fmt);

  @override
  Widget build(BuildContext context) {
    final ok = p.withinLimit;
    final color = ok ? K.green : K.red;
    return KCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Column(
              children: [
                Text('${p.avgKmh.round()}', style: K.num(34, color: color, weight: FontWeight.w700)),
                const SizedBox(height: 4),
                KTag(ok ? 'Limit altı' : 'Limit üstü', color: color, bg: ok ? K.greenBg : K.redBg),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.corridorName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: K.text)),
                const SizedBox(height: 3),
                Text(
                    '${fmt.format(p.startedAt)} · ${trNum(p.distanceM / 1000)} km · '
                    '${p.endedAt.difference(p.startedAt).inMinutes} dk'
                    '${p.partial ? ' · ortadan başladı' : ''}',
                    style: K.small),
                const SizedBox(height: 3),
                Text('limit ${p.limitKmh} · en yüksek ${p.maxSpeedKmh.round()} km/s', style: K.small),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
