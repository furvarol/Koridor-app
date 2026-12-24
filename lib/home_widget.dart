import 'dart:async';

import 'package:flutter/services.dart';

import 'tracker.dart';

/// Ana ekran widget'ı (Android Auto'nun araç widget'ları da bunu gösterir).
/// Yerel taraf: CorridorWidget.kt.
class HomeWidget {
  static const _ch = MethodChannel('koridor/widget');

  static Map<String, Object>? _last;
  static DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Timer? _heartbeat;

  /// Tracker her değiştiğinde çağrılır; saniyede birden sık göndermez.
  static void sync(Tracker t) {
    if (t.running) {
      // Araç dururken konum gelmez ama ortalama düşer. Ayrıca yerel taraf,
      // haber kesilirse (uygulama kapandıysa) eski hızı ekrandan kaldırır.
      _heartbeat ??= Timer.periodic(const Duration(seconds: 5), (_) => _push(t));
    } else {
      _heartbeat?.cancel();
      _heartbeat = null;
    }
    _push(t);
  }

  static void _push(Tracker t) {
    final now = DateTime.now();
    final s = stateOf(t, now);
    final urgent = _last?['state'] != s['state'] || _last?['level'] != s['level'];
    final age = now.difference(_lastAt);
    if (!urgent) {
      if (age < const Duration(seconds: 1)) return;
      // Koridor dışında gösterilen bir şey değişmez; yalnızca canlılık haberi.
      if (s['state'] != 'active' && (!t.running || age < const Duration(seconds: 30))) return;
    }
    _last = s;
    _lastAt = now;
    _send(s);
  }

  /// Widget'ta gösterilecek değerler.
  static Map<String, Object> stateOf(Tracker t, DateTime now) {
    if (!t.running) return {'state': 'off'};
    final r = t.primary;
    if (r == null) return {'state': 'idle'};
    final limit = r.corridor.limitKmh;
    final avg = r.avgKmh(now);
    final allowed = r.allowedKmh(now);
    return {
      'state': 'active',
      'level': avg > limit
          ? 'over'
          : avg > limit - 3
              ? 'near'
              : 'ok',
      'avg': avg.round(),
      'limit': limit,
      'name': r.corridor.name,
      // 0: limit artık tutturulamaz, -1: gösterilecek değer yok (yol bitti).
      'max': allowed >= 999 ? -1 : allowed.round(),
      'km': (r.remainingM / 1000).toStringAsFixed(1).replaceAll('.', ','),
      'progress': (r.progress * 1000).round(),
    };
  }

  static Future<void> _send(Map<String, Object> s) async {
    try {
      await _ch.invokeMethod('update', s);
    } catch (_) {}
  }
}
