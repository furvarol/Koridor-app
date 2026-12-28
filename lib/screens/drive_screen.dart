import 'dart:math';

import 'package:flutter/material.dart';

import '../live.dart';
import '../main.dart';
import '../models.dart';
import '../pip.dart';
import '../tracker.dart';
import '../ui.dart';
import 'car_screen.dart';

/// Ana sürüş ekranı: büyük rakamlar, uyarı rengi, başlat/durdur ve koridor kaydı.
class DriveScreen extends StatelessWidget {
  const DriveScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: tracker,
      builder: (context, _) {
        final t = tracker;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            children: [
              _StatusBar(t),
              const SizedBox(height: 12),
              Expanded(
                child: switch (t.mode) {
                  TrackerMode.inCorridor => _CorridorView(t),
                  TrackerMode.recording => _RecordingView(t),
                  TrackerMode.idle => _IdleView(t),
                },
              ),
              const SizedBox(height: 12),
              _Controls(t),
            ],
          ),
        );
      },
    );
  }
}

class _StatusBar extends StatelessWidget {
  final Tracker t;
  const _StatusBar(this.t);
  @override
  Widget build(BuildContext context) {
    final acc = t.lastPos?.accuracy;
    final run = t.mode == TrackerMode.inCorridor ? t.primary : null;
    final color = run != null
        ? Tone.of(t.avgKmh, run.corridor.limitKmh).color
        : t.mode == TrackerMode.recording
            ? K.red
            : t.running
                ? K.green
                : K.muted;
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
              run == null
                  ? t.status
                  : switch (Tone.of(t.avgKmh, run.corridor.limitKmh)) {
                      Tone.ok => 'Limitin altındasın',
                      Tone.near => 'Limite yaklaşıyorsun',
                      Tone.over => 'Ortalama limitin üstünde',
                    },
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: color)),
        ),
        if (acc != null) ...[
          const SizedBox(width: 8),
          Text('GPS ±${acc.round()} m', style: K.small),
        ],
        const SizedBox(width: 8),
        KIconButton(
          tooltip: t.voiceOn ? 'Sesli uyarıları kapat' : 'Sesli uyarıları aç',
          icon: t.voiceOn ? Icons.volume_up_outlined : Icons.volume_off_outlined,
          color: t.voiceOn ? K.text : K.red,
          onPressed: () => t.setVoice(!t.voiceOn),
        ),
        const SizedBox(width: 8),
        KIconButton(
          tooltip: 'Küçük pencerede göster',
          icon: Icons.picture_in_picture_alt_outlined,
          onPressed: () async {
            if (!await Pip.enter() && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Bu cihazda resim içinde resim açılamadı.')));
            }
          },
        ),
      ],
    );
  }
}

/// Koridor dışında: yalnızca anlık hız ve takibin durumu.
class _IdleView extends StatelessWidget {
  final Tracker t;
  const _IdleView(this.t);
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('ANLIK HIZ', style: K.cap()),
                Text('${t.currentKmh.round()}',
                    style: K.num(168, color: t.running ? K.text : K.muted, weight: FontWeight.w700)),
                const Text('km/s', style: TextStyle(fontSize: 15, color: K.muted)),
              ],
            ),
          ),
        ),
        KCard(
          radius: 20,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(t.running ? Icons.sensors : Icons.sensors_off, color: t.running ? K.green : K.muted),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t.running
                      ? 'Kayıtlı ${t.corridors.length} koridor izleniyor. Dokunmana gerek yok: '
                          'koridora girince ölçüm kendiliğinden başlar ve sesle haber verir.'
                      : 'Takibi başlat; koridora girince ortalama hız kendiliğinden hesaplanır.',
                  style: const TextStyle(fontSize: 15, height: 1.4, color: K.soft),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const CarScreen())),
            icon: const Icon(Icons.directions_car_outlined),
            label: const Text('Araca binince kendiliğinden başlat'),
          ),
        ),
      ],
    );
  }
}

class _CorridorView extends StatelessWidget {
  final Tracker t;
  const _CorridorView(this.t);

  @override
  Widget build(BuildContext context) {
    final run = t.primary!;
    final c = run.corridor;
    final others = t.others;
    final tone = Tone.of(t.avgKmh, c.limitKmh);
    final allowed = t.allowedKmh;

    return LayoutBuilder(builder: (context, box) {
      // Kısa ekranlarda kadrana yer kalsın diye başlık ve kart sadeleşir.
      final compact = box.maxHeight < 500;
      return _layout(c, others, tone, allowed, run.totalM, compact, run.late);
    });
  }

  Widget _layout(Corridor c, List<CorridorRun> others, Tone tone, double allowed, double lengthM, bool compact, bool late) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            LimitSign(c.limitKmh, size: compact ? 44 : 56, user: !c.isOfficial),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (late) ...[
                    const Text('Giriş görülmedi, ortalama buradan itibaren',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: K.amber)),
                    const SizedBox(height: 2),
                  ] else if (!compact) ...[
                    Text('ORTALAMA HIZ KORİDORU', style: K.cap()),
                    const SizedBox(height: 2),
                  ],
                  Text(c.name,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: K.num(26).copyWith(height: 1.08)),
                ],
              ),
            ),
          ],
        ),
        Expanded(
          child: FittedBox(
            fit: BoxFit.contain,
            child: _Gauge(avg: t.avgKmh, limit: c.limitKmh, color: tone.color),
          ),
        ),
        Row(
          children: [
            Expanded(child: StatTile('Anlık', '${t.currentKmh.round()}')),
            const SizedBox(width: 10),
            Expanded(child: StatTile('Süre', fmtDuration(t.elapsed))),
            const SizedBox(width: 10),
            Expanded(child: StatTile('Kalan', trNum(t.remainingM / 1000), unit: 'km')),
          ],
        ),
        const SizedBox(height: 12),
        _Progress(
          value: t.progress,
          distanceM: t.distanceM,
          lengthM: lengthM,
          endName: c.endName,
          remainingM: t.remainingM,
        ),
        const SizedBox(height: 12),
        _MaxCard(allowed: allowed, tone: tone, compact: compact),
        for (final o in others)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '+ ${o.corridor.name}: ort. ${o.avgKmh(DateTime.now()).round()}, kalan ${trNum(o.remainingM / 1000)} km',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: K.small,
            ),
          ),
      ],
    );
  }
}

/// Ortalama hız kadranı: 270 derecelik yay, üzerinde limit çizgisi.
/// Ölçek limitin 50 altından 30 üstüne kadardır; limit hep aynı yerde durur.
class _Gauge extends StatelessWidget {
  final double avg;
  final int limit;
  final Color color;
  const _Gauge({required this.avg, required this.limit, required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 320,
      height: 250,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _GaugePainter(avg: avg, limit: limit, color: color),
            ),
          ),
          Positioned(
            top: 62,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('ORTALAMA', style: K.cap().copyWith(letterSpacing: 1.6)),
                Text('${avg.round()}',
                    textScaler: TextScaler.noScaling,
                    style: K.num(124, color: color, weight: FontWeight.w700).copyWith(height: 0.95)),
                const Text('km/s', style: TextStyle(fontSize: 15, color: K.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double avg;
  final int limit;
  final Color color;
  _GaugePainter({required this.avg, required this.limit, required this.color});

  static const _start = 135 * pi / 180;
  static const _sweep = 270 * pi / 180;
  static const _span = 80.0; // ölçeğin genişliği, km/s
  static const _below = 50.0; // limitin altında gösterilen aralık

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, 150);
    const r = 120.0;
    final rect = Rect.fromCircle(center: center, radius: r);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round
      ..color = K.surface2;
    canvas.drawArc(rect, _start, _sweep, false, track);

    final lo = limit - _below;
    final f = ((avg - lo) / _span).clamp(0.0, 1.0);
    if (f > 0) {
      canvas.drawArc(rect, _start, _sweep * f, false, track..color = color);
    }

    // Limit çizgisi ve etiketi.
    const a = _start + _sweep * (_below / _span);
    final dir = Offset(cos(a), sin(a));
    canvas.drawLine(
      center + dir * (r - 20),
      center + dir * (r + 20),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
    final tp = TextPainter(
      text: TextSpan(text: 'limit $limit', style: K.num(17)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center + dir * (r + 26) + Offset(4, -tp.height / 2));
  }

  @override
  bool shouldRepaint(_GaugePainter old) => old.avg != avg || old.limit != limit || old.color != color;
}

/// Koridor boyunca ilerleme ve bitiş noktası. Yolda bitiş tabelası olmadığı
/// için son 1 km'de sarı, son 500 m'de kırmızıya döner.
class _Progress extends StatelessWidget {
  final double value;
  final double distanceM;
  final double lengthM;
  final String endName;
  final double remainingM;
  const _Progress({
    required this.value,
    required this.distanceM,
    required this.lengthM,
    required this.endName,
    required this.remainingM,
  });

  @override
  Widget build(BuildContext context) {
    final endColor = remainingM <= 500
        ? K.red
        : remainingM <= 1000
            ? K.amber
            : K.muted;
    final closing = remainingM <= 1000;
    final dist = remainingM < 1000 ? '${(remainingM / 10).round() * 10} m' : '${trNum(remainingM / 1000)} km';
    return Column(
      children: [
        SizedBox(
          height: 18,
          child: LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth;
            final x = (w * value).clamp(9.0, w - 9.0);
            return Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 8,
                  decoration: BoxDecoration(color: K.surface2, borderRadius: BorderRadius.circular(4)),
                ),
                Container(
                  height: 8,
                  width: x,
                  decoration: BoxDecoration(
                      color: closing ? endColor : K.text, borderRadius: BorderRadius.circular(4)),
                ),
                Positioned(
                  left: x - 9,
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: K.bg,
                      shape: BoxShape.circle,
                      border: Border.all(color: closing ? endColor : K.text, width: 4),
                    ),
                  ),
                ),
              ],
            );
          }),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text('${trNum(distanceM / 1000)} / ${trNum(lengthM / 1000)} km',
                style: const TextStyle(fontSize: 13, color: K.text)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                closing ? 'Bitiş: $endName · $dist' : 'Bitiş: $endName',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontSize: 13, color: endColor, fontWeight: closing ? FontWeight.w600 : FontWeight.w400),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Koridorun sonuna kadar ortalamayı limitte tutmak için gidilebilecek en
/// yüksek hız. Limit aşıldıysa ortalamayı limite indirecek hızı gösterir.
class _MaxCard extends StatelessWidget {
  final double allowed;
  final Tone tone;
  final bool compact;
  const _MaxCard({required this.allowed, required this.tone, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final impossible = allowed <= 0;
    return KCard(
      color: tone.bg,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(impossible ? 'LİMİT ALTINA İNİLEMEZ' : 'SONA KADAR EN FAZLA',
                    style: K.cap(color: tone.color)),
                if (!compact || impossible) ...[
                  const SizedBox(height: 2),
                  Text(
                    impossible
                        ? 'Mümkün olduğunca yavaşla'
                        : tone == Tone.over
                            ? 'Ortalamayı düşürmek için bu hızı geçme'
                            : 'Bu hıza kadar ortalaman limitte kalır',
                    style: const TextStyle(fontSize: 14, color: K.soft),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(impossible ? '—' : Live.allowedText(allowed), style: K.num(40, weight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _RecordingView extends StatelessWidget {
  final Tracker t;
  const _RecordingView(this.t);
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('YENİ KORİDOR KAYDEDİLİYOR', style: K.cap(color: K.red)),
        const SizedBox(height: 2),
        Text('Giriş tabelası işaretlendi', style: K.num(26)),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('ORTALAMA', style: K.cap().copyWith(letterSpacing: 1.6)),
                Text('${t.recordingAvgKmh.round()}', style: K.num(150, weight: FontWeight.w700)),
                const Text('km/s', style: TextStyle(fontSize: 15, color: K.muted)),
              ],
            ),
          ),
        ),
        Row(
          children: [
            Expanded(child: StatTile('Anlık', '${t.currentKmh.round()}')),
            const SizedBox(width: 10),
            Expanded(child: StatTile('Mesafe', trNum(t.recordingLengthM / 1000, 2), unit: 'km')),
            const SizedBox(width: 10),
            Expanded(child: StatTile('Süre', fmtDuration(t.recordingElapsed))),
          ],
        ),
        const SizedBox(height: 12),
        const KCard(
          color: K.redBg,
          child: Text('Koridor bitiş tabelasını geçince "Bitiş" düğmesine bas.',
              style: TextStyle(fontSize: 15, color: K.soft)),
        ),
      ],
    );
  }
}

class _Controls extends StatelessWidget {
  final Tracker t;
  const _Controls(this.t);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: _startStop(context,
            onPressed: () async {
              if (t.running) {
                await t.stop();
              } else {
                final err = await t.start();
                if (err != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                } else {
                  // Canlı bildirim (durum çubuğu çipi) için izinler.
                  await Live.requestPermission();
                  if (await Live.canPromote() == false && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: const Text('Durum çubuğunda hız için "Canlı güncellemeler" iznini aç.'),
                      action: SnackBarAction(label: 'Ayarlar', onPressed: Live.openSettings),
                    ));
                  }
                }
              }
            },
          ),
        ),
        if (t.running) const SizedBox(width: 10),
        if (t.running) Expanded(
          flex: 3,
          child: switch (t.mode) {
            TrackerMode.recording => FilledButton.icon(
                onPressed: () => _finishRecording(context),
                icon: const Icon(Icons.flag_outlined),
                label: const Text('Bitiş'),
              ),
            _ => OutlinedButton.icon(
                onPressed: t.running
                    ? () {
                        final err = t.beginRecording();
                        if (err != null) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                        }
                      }
                    : null,
                icon: const Icon(Icons.add_location_alt_outlined),
                label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Koridor başlangıcı')),
              ),
          },
        ),
      ],
    );
  }

  /// Takip kapalıyken dolu "Takibi başlat", açıkken sade "Durdur".
  Widget _startStop(BuildContext context, {required VoidCallback onPressed}) => t.running
      ? OutlinedButton(onPressed: onPressed, child: const Text('Durdur'))
      : FilledButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.play_arrow),
          label: const Text('Takibi başlat'),
        );

  Future<void> _finishRecording(BuildContext context) async {
    // Çıkış tabelası konumu bu an; diyalog açıkken iz uzamaz.
    tracker.markRecordingEnd();
    final m = tracker.findOfficialMatch();
    if (m != null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => _VerifyDialog(m),
      );
      if (choice == null) {
        tracker.resumeRecording();
        return;
      }
      if (choice == 'fix') {
        await tracker.applyCorrection(m);
        return;
      }
      await tracker.applyVerification(m, finish: choice == 'only');
      if (choice == 'only' || !context.mounted) return;
    }
    if (!context.mounted) return;
    final nameCtrl = TextEditingController();
    final limitCtrl = TextEditingController(text: '110');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Koridoru kaydet'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Ad (örn. Siirt–Kurtalan)'),
            ),
            TextField(
              controller: limitCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Hız limiti (km/s)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              tracker.cancelRecording();
              Navigator.pop(ctx, false);
            },
            child: const Text('Kaydı iptal et'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Kaydet')),
        ],
      ),
    );
    if (ok == null) {
      tracker.resumeRecording(); // diyalog kapatıldı, kayıt sürüyor
      return;
    }
    if (ok == true) {
      final limit = int.tryParse(limitCtrl.text) ?? 110;
      final name = nameCtrl.text.trim().isEmpty ? 'Koridor ${tracker.corridors.length + 1}' : nameCtrl.text.trim();
      tracker.endRecording(name, limit);
    }
  }
}

/// Elle işaretlenen giriş/çıkış tabelalarını resmi koridorla karşılaştırır.
class _VerifyDialog extends StatelessWidget {
  final VerifyMatch m;
  const _VerifyDialog(this.m);

  @override
  Widget build(BuildContext context) {
    final c = m.corridor;
    final color = m.ok ? K.green : K.amber;
    String d(double v) => v < 1000 ? '${v.round()} m' : '${(v / 1000).toStringAsFixed(1)} km';
    return AlertDialog(
      title: const Text('Resmi koridorla karşılaştır'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(c.name, style: K.num(22).copyWith(height: 1.1)),
          const SizedBox(height: 8),
          Text('Giriş tabelası farkı: ${d(m.startDiffM)}'),
          Text('Çıkış tabelası farkı: ${d(m.endDiffM)}'),
          Text('Uzunluk: senin ${(m.recordedLenM / 1000).toStringAsFixed(1)} km, '
              'bakanlık ${(c.lengthM / 1000).toStringAsFixed(1)} km'),
          const SizedBox(height: 12),
          if (!m.ok) ...[
            const SizedBox(height: 8),
            const Text('"Tabelalara göre düzelt" dersen bu koridor bundan sonra senin '
                'işaretlediğin giriş ve çıkış tabelalarında başlayıp biter.'),
          ],
          Text(
            m.ok
                ? 'DOĞRULANDI (iki fark da ${Tracker.verifyToleranceM.round()} m içinde)'
                : 'DOĞRULANMADI (fark ${Tracker.verifyToleranceM.round()} m\'den fazla)',
            style: TextStyle(fontSize: 14, color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        TextButton(
            onPressed: () => Navigator.pop(context, 'both'),
            child: const Text('İşaretle + elle kaydı sakla')),
        if (m.ok)
          FilledButton(onPressed: () => Navigator.pop(context, 'only'), child: const Text('İşaretle'))
        else ...[
          TextButton(onPressed: () => Navigator.pop(context, 'only'), child: const Text('Sadece işaretle')),
          FilledButton(
              onPressed: () => Navigator.pop(context, 'fix'),
              child: const Text('Tabelalara göre düzelt')),
        ],
      ],
    );
  }
}
