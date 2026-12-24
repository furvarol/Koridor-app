import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../ahead.dart';
import '../live.dart';
import '../main.dart';
import '../models.dart';
import '../pip.dart';
import '../tracker.dart';
import '../ui.dart';
import 'car_screen.dart';

/// Ana sürüş ekranı: büyük rakamlar, uyarı rengi, başlat/durdur ve koridor kaydı.
///
/// Koridora girişte kısa bir "Ölçüm başladı" ekranı, çıkışta geçiş özeti
/// gösterir; ikisi de kendiliğinden kapanır.
class DriveScreen extends StatefulWidget {
  const DriveScreen({super.key});

  /// Giriş ekranının ve çıkış özetinin ekranda kalma süreleri.
  static const entryFor = Duration(seconds: 10);
  static const exitFor = Duration(seconds: 15);

  @override
  State<DriveScreen> createState() => _DriveScreenState();
}

class _DriveScreenState extends State<DriveScreen> {
  /// Giriş ekranı gösterilmiş (ya da ekran açılırken zaten süren) ölçümler.
  final Set<CorridorRun> _seen = Set.identity();
  Passage? _lastPassage;
  int _passageCount = 0;
  CorridorRun? _entered;
  Passage? _exited;
  Timer? _entryTimer;
  Timer? _exitTimer;

  @override
  void initState() {
    super.initState();
    _seen.addAll(tracker.visibleRuns);
    _lastPassage = tracker.passages.firstOrNull;
    _passageCount = tracker.passages.length;
    tracker.addListener(_onTracker);
  }

  @override
  void dispose() {
    tracker.removeListener(_onTracker);
    _entryTimer?.cancel();
    _exitTimer?.cancel();
    super.dispose();
  }

  void _onTracker() {
    final visible = tracker.visibleRuns;
    for (final r in visible) {
      if (!_seen.add(r)) continue;
      // Ortadan girilen koridorda giriş görülmedi; "ölçüm başladı" denmez.
      if (r.late) continue;
      _entered = r;
      _entryTimer?.cancel();
      _entryTimer = Timer(DriveScreen.entryFor, () {
        if (mounted) setState(() => _entered = null);
      });
    }
    _seen.removeWhere((r) => !tracker.runs.contains(r));
    if (_entered != null && !visible.contains(_entered)) _entered = null;

    // Yeni geçiş listenin başına eklenir; silme ya da temizlemede özet çıkmaz.
    final first = tracker.passages.firstOrNull;
    final count = tracker.passages.length;
    if (first != null && count == _passageCount + 1 && !identical(first, _lastPassage)) {
      _exited = first;
      _exitTimer?.cancel();
      _exitTimer = Timer(DriveScreen.exitFor, () {
        if (mounted) setState(() => _exited = null);
      });
    }
    _lastPassage = first;
    _passageCount = count;
  }

  void _undoEntry(CorridorRun r) {
    _entryTimer?.cancel();
    setState(() => _entered = null);
    tracker.dismissRun(r);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Ölçüm geri alındı: ${r.corridor.name}')));
  }

  /// İleride, sürüş yönündeki koridorlar (takip açıkken ve yön biliniyorsa).
  List<Ahead> _ahead(Tracker t) {
    final p = t.lastPos;
    final h = t.heading;
    if (!t.running || p == null || h == null) return const [];
    return corridorsAhead(
      t.corridors,
      p.latitude,
      p.longitude,
      h,
      skip: {for (final r in t.runs) r.corridor.id},
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: tracker,
      builder: (context, _) {
        final t = tracker;
        final ahead = t.mode == TrackerMode.recording ? const <Ahead>[] : _ahead(t);
        final entered = _entered;
        final exited = _exited;
        final Widget body;
        if (t.mode == TrackerMode.recording) {
          body = _RecordingView(t);
        } else if (entered != null) {
          body = _EntryView(entered, onUndo: () => _undoEntry(entered));
        } else if (exited != null) {
          body = _ExitView(
            exited,
            next: ahead.firstOrNull,
            onClose: () {
              _exitTimer?.cancel();
              setState(() => _exited = null);
            },
          );
        } else if (t.mode == TrackerMode.inCorridor) {
          body = _CorridorView(t);
        } else if (ahead.isNotEmpty && ahead.first.distanceM <= approachM && t.currentKmh >= 20) {
          body = _ApproachView(ahead.first, currentKmh: t.currentKmh);
        } else {
          body = _IdleView(t, ahead);
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            children: [
              _StatusBar(t),
              const SizedBox(height: 12),
              Expanded(child: body),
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

/// Koridor dışında: anlık hız, ilerideki koridorlar ve takibin durumu.
class _IdleView extends StatelessWidget {
  final Tracker t;
  final List<Ahead> ahead;
  const _IdleView(this.t, this.ahead);
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
        if (ahead.isNotEmpty) ...[
          KCard(
            radius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('YOLUNDAKİ KORİDORLAR', style: K.cap())),
                    const Text('kuş uçuşu', style: K.small),
                  ],
                ),
                for (final (i, a) in ahead.indexed) ...[
                  if (i > 0) const Divider(height: 1, color: K.line),
                  Padding(
                    padding: EdgeInsets.only(top: 12, bottom: i == ahead.length - 1 ? 0 : 12),
                    child: _AheadRow(a),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        KCard(
          radius: 20,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(t.running ? Icons.sensors : Icons.sensors_off, color: t.running ? K.green : K.muted),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  !t.running
                      ? 'Takibi başlat; koridora girince ortalama hız kendiliğinden hesaplanır.'
                      : ahead.isNotEmpty
                          ? 'Dokunmana gerek yok. Koridora girince ölçüm kendiliğinden başlar ve sesle haber verir.'
                          : 'Kayıtlı ${t.corridors.length} koridor izleniyor. Dokunmana gerek yok: '
                              'koridora girince ölçüm kendiliğinden başlar ve sesle haber verir.',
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

/// Uzaklığı kısa yazar: 800 m, 3,2 km, 27 km.
String _distText(double m) => m < 1000
    ? '${(m / 50).round() * 50} m'
    : m < 10000
        ? '${trNum(m / 1000)} km'
        : '${(m / 1000).round()} km';

class _AheadRow extends StatelessWidget {
  final Ahead a;
  const _AheadRow(this.a);

  @override
  Widget build(BuildContext context) {
    final c = a.corridor;
    return Row(
      children: [
        SizedBox(
          width: 62,
          child: Text(_distText(a.distanceM), textAlign: TextAlign.right, style: K.num(22)),
        ),
        const SizedBox(width: 12),
        LimitSign(c.limitKmh, size: 40, user: !c.isOfficial),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(c.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, height: 1.3, fontWeight: FontWeight.w600, color: K.text)),
              const SizedBox(height: 2),
              Text('${trNum(c.lengthM / 1000)} km sürer', style: K.small),
            ],
          ),
        ),
      ],
    );
  }
}

/// Koridor girişine az kaldı: geri sayım, limit ve o anki hız.
class _ApproachView extends StatelessWidget {
  final Ahead a;
  final double currentKmh;
  const _ApproachView(this.a, {required this.currentKmh});

  @override
  Widget build(BuildContext context) {
    final c = a.corridor;
    final over = currentKmh > c.limitKmh;
    final far = a.distanceM >= 1000;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('KORİDORA YAKLAŞIYORSUN', textAlign: TextAlign.center, style: K.cap(color: K.amber)),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(
                    text: far ? trNum(a.distanceM / 1000) : '${(a.distanceM / 50).round() * 50}',
                    children: [TextSpan(text: far ? ' km' : ' m', style: K.num(56, color: K.muted))],
                  ),
                  style: K.num(150, weight: FontWeight.w700),
                ),
                const Text('sonra ölçüm başlıyor', style: TextStyle(fontSize: 15, color: K.muted)),
                const SizedBox(height: 20),
                LimitSign(c.limitKmh, size: 120, user: !c.isOfficial),
              ],
            ),
          ),
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (1 - a.distanceM / approachM).clamp(0.0, 1.0),
            minHeight: 8,
            color: K.amber,
            backgroundColor: K.surface2,
          ),
        ),
        const SizedBox(height: 14),
        Text(c.name,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: K.num(28).copyWith(height: 1.1)),
        const SizedBox(height: 4),
        Text('${trNum(c.lengthM / 1000)} km · limitte en az ${_longDuration(timeAtLimit(c))} sürer',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: K.muted)),
        const SizedBox(height: 12),
        KCard(
          color: over ? K.amberBg : K.surface,
          radius: 16,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const Expanded(child: Text('Şu anki hızın', style: TextStyle(fontSize: 15, color: K.soft))),
              Text('${currentKmh.round()} km/s',
                  style: K.num(30, color: over ? K.amber : K.text, weight: FontWeight.w700)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Süreyi sözle yazar: 34 dk 51 sn, 1 sa 12 dk.
String _longDuration(Duration d) => d.inHours > 0
    ? '${d.inHours} sa ${d.inMinutes % 60} dk'
    : d.inMinutes > 0
        ? '${d.inMinutes} dk ${d.inSeconds % 60} sn'
        : '${d.inSeconds} sn';

/// Koridora girildi: kısa onay ve yanlış algılama için "Geri al".
class _EntryView extends StatelessWidget {
  final CorridorRun run;
  final VoidCallback onUndo;
  const _EntryView(this.run, {required this.onUndo});

  @override
  Widget build(BuildContext context) {
    final c = run.corridor;
    final at = run.startedAt.toLocal();
    final time = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 112,
                  height: 112,
                  decoration: const BoxDecoration(color: K.green, shape: BoxShape.circle),
                  child: const Icon(Icons.check_rounded, size: 72, color: K.bg),
                ),
                const SizedBox(height: 18),
                Text('Ölçüm başladı', style: K.num(52, weight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text('$time · giriş kendiliğinden algılandı',
                    style: const TextStyle(fontSize: 16, color: K.muted)),
              ],
            ),
          ),
        ),
        KCard(
          radius: 20,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              LimitSign(c.limitKmh, size: 60, user: !c.isOfficial),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.name,
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: K.num(24).copyWith(height: 1.1)),
                    const SizedBox(height: 3),
                    Text('${trNum(run.totalM / 1000)} km · bitişi sesle haber veririm',
                        style: const TextStyle(fontSize: 14, color: K.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        KCard(
          color: Colors.transparent,
          border: K.line,
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              const Expanded(
                child: Text('Yanlış algılama mı? Karşı şerit ya da yan yol olabilir.',
                    style: TextStyle(fontSize: 15, height: 1.3, color: K.soft)),
              ),
              const SizedBox(width: 12),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: onUndo,
                child: const Text('Geri al'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Koridor bitti: ortalama, limitle karşılaştırma ve sıradaki koridor.
class _ExitView extends StatelessWidget {
  final Passage p;
  final Ahead? next;
  final VoidCallback onClose;
  const _ExitView(this.p, {required this.next, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final tone = p.withinLimit ? Tone.ok : Tone.over;
    final diff = (p.avgKmh - p.limitKmh).abs().round();
    final n = next;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('KORİDOR BİTTİ', style: K.cap(color: tone.color)),
                  const SizedBox(height: 2),
                  Text(p.corridorName,
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: K.num(28).copyWith(height: 1.1)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            KIconButton(icon: Icons.close, tooltip: 'Özeti kapat', onPressed: onClose),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: KCard(
            color: tone.bg,
            radius: 24,
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('ORTALAMAN', style: K.cap(color: K.soft)),
                        Text('${p.avgKmh.round()}', style: K.num(132, color: tone.color, weight: FontWeight.w700)),
                        Text(
                          diff == 0
                              ? 'km/s · tam limitte'
                              : 'km/s · limitin $diff ${p.withinLimit ? 'altında' : 'üstünde'}',
                          style: const TextStyle(fontSize: 15, color: K.soft),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                LimitSign(p.limitKmh, size: 88),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: StatTile('Süre', fmtDuration(p.endedAt.difference(p.startedAt)))),
            const SizedBox(width: 10),
            Expanded(child: StatTile('Mesafe', trNum(p.distanceM / 1000), unit: 'km')),
            const SizedBox(width: 10),
            Expanded(child: StatTile('En yüksek', '${p.maxSpeedKmh.round()}')),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(Icons.check_rounded, size: 20, color: tone.color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                p.partial ? 'Geçmişe kaydedildi · ortadan başladı' : 'Geçmişe kaydedildi',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: tone.color),
              ),
            ),
          ],
        ),
        if (n != null) ...[
          const SizedBox(height: 12),
          KCard(
            color: Colors.transparent,
            border: K.line,
            radius: 20,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                LimitSign(n.corridor.limitKmh, size: 44, user: !n.corridor.isOfficial),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('SIRADAKİ · ${_distText(n.distanceM).toUpperCase()} SONRA', style: K.cap()),
                      const SizedBox(height: 2),
                      Text(n.corridor.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: K.text)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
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
