import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'tracker.dart';

/// Araca (Bluetooth) bağlanınca takibi başlatır, araçtan inince bitirir.
/// Yerel taraf: CarStart.kt.
class Car {
  static const _ch = MethodChannel('koridor/car');
  static const _settings = MethodChannel('koridor/carSettings');

  /// Bağlantı kopunca bu kadar beklenir: kısa kopmalarda takip kesilmesin.
  static const grace = Duration(minutes: 2);

  /// Koridorun içinde mola verilirse (araç kapanınca bağlantı kopar) ölçüm
  /// en fazla bu kadar daha sürer.
  static const maxInCorridor = Duration(minutes: 45);

  static Timer? _leaving;
  static bool _starting = false;

  static Future<void> init(Tracker t) async {
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'connected':
          await connected(t);
        case 'disconnected':
          disconnected(t);
      }
    });
    // Kullanıcı elle durdurursa servis de kapanır.
    var byCar = false;
    t.addListener(() {
      if (byCar && !t.running) {
        _leaving?.cancel();
        _leaving = null;
        _call('release');
      }
      byCar = t.startedByCar;
    });
    if (await _call('takePending') == true) await connected(t);
  }

  @visibleForTesting
  static Future<void> connected(Tracker t) async {
    _leaving?.cancel();
    _leaving = null;
    await _call('takePending'); // bu bağlantı ele alındı
    if (t.startedByCar) return;
    if (t.running) {
      await _call('release'); // takip zaten elle açılmış
      return;
    }
    if (_starting) return; // aynı bağlantı iki yoldan haber verilebilir
    _starting = true;
    try {
      if (await t.start(byCar: true) != null) await _call('startFailed');
    } finally {
      _starting = false;
    }
  }

  @visibleForTesting
  static void disconnected(Tracker t) {
    if (!t.startedByCar) return;
    var waited = Duration.zero;
    _leaving?.cancel();
    _leaving = Timer.periodic(grace, (timer) {
      waited += grace;
      if (t.visibleRuns.isNotEmpty && waited < maxInCorridor) return;
      timer.cancel();
      _leaving = null;
      if (t.startedByCar) t.stop();
    });
  }

  /// Uygulama "Araca bağlandın" bildirimine dokunularak açıldıysa başlatır.
  static Future<void> startIfTapped(Tracker t) async {
    try {
      if (await _settings.invokeMethod<bool>('takeStart') == true) await t.start();
    } catch (_) {}
  }

  static Future<Object?> _call(String m) async {
    try {
      return await _ch.invokeMethod<Object?>(m);
    } catch (_) {
      return null;
    }
  }

  // ---------------- Ayar ekranı ----------------

  static Future<CarState?> state() async {
    try {
      final m = await _settings.invokeMapMethod<String, Object?>('state');
      return m == null ? null : CarState.from(m);
    } catch (_) {
      return null;
    }
  }

  static Future<void> select(String address, bool on) =>
      _settings.invokeMethod('select', {'address': address, 'on': on});

  static Future<void> request(String what) => _settings.invokeMethod('request$what');
}

class CarDevice {
  final String name, address;
  final bool selected, car;
  const CarDevice(this.name, this.address, {this.selected = false, this.car = false});
}

class CarState {
  final bool connect, background, battery;
  final List<CarDevice> devices;
  const CarState(this.connect, this.background, this.battery, this.devices);

  bool get anySelected => devices.any((d) => d.selected);

  factory CarState.from(Map<String, Object?> m) {
    final list = [
      for (final d in (m['devices'] as List? ?? []).cast<Map>())
        CarDevice('${d['name']}', '${d['address']}',
            selected: d['selected'] == true, car: d['car'] == true)
    ];
    // Araç gibi görünenler üstte.
    list.sort((a, b) => a.car == b.car ? a.name.compareTo(b.name) : (a.car ? -1 : 1));
    return CarState(
        m['connect'] == true, m['background'] == true, m['battery'] == true, list);
  }
}
