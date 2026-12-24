// Otomatik başlama/bitirme: resmi izler yerine gerçek yol geometrisi üzerinde
// saniyede bir konumla sürüş. Yollar: OpenStreetMap katkıcıları (ODbL),
// Overture Maps 2026-12-16 üzerinden (test/veri/gercek_yollar.json).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:koridor/models.dart';
import 'package:koridor/storage.dart';
import 'package:koridor/tracker.dart';

const kmh = 100.0;
final spoken = <String>[];
late List<Corridor> official;
late Map<String, dynamic> roads;

class Result {
  final Tracker tracker;
  final Set<String> started;
  final double alongM;
  Result(this.tracker, this.started, this.alongM);
  Passage? passage(String id) =>
      tracker.passages.where((p) => p.corridorId == id).firstOrNull;
}

/// [fromM]: takip rotanın bu metresinde başlatıldı. [gap]: konumun kesildiği
/// aralık (m). [stopAtM]: burada 10 dk durulur, GPS birkaç metre oynar.
Result drive(String road,
    {double fromM = 0, (double, double)? gap, double? stopAtM, bool noHeading = false}) {
  final pts = (roads[road]['rota'] as List).cast<List>();
  final tr = Tracker()..corridors = official;
  final started = <String>{};
  final t0 = DateTime(2026, 12, 24, 12);
  const v = kmh / 3.6;
  double along = 0, next = fromM, t = 0;
  var stopped = false;

  void feed(double la, double lo, double br, double speed) {
    tr.feed(Position(
      latitude: la, longitude: lo,
      timestamp: t0.add(Duration(milliseconds: (t * 1000).round())),
      accuracy: 6, altitude: 0, altitudeAccuracy: 0,
      heading: noHeading ? 0 : br, headingAccuracy: 0, speed: speed, speedAccuracy: 0,
    ));
    started.addAll(tr.confirmedRuns.map((r) => r.corridor.id));
    t += 1;
  }

  for (var i = 1; i < pts.length; i++) {
    final [double la, double lo] = pts[i - 1].cast<double>();
    final [double lb, double lp] = pts[i].cast<double>();
    final d = Geolocator.distanceBetween(la, lo, lb, lp);
    final br = Geolocator.bearingBetween(la, lo, lb, lp) % 360;
    while (d > 0 && next <= along + d) {
      final f = (next - along) / d;
      final y = la + (lb - la) * f, x = lo + (lp - lo) * f;
      if (stopAtM != null && !stopped && next >= stopAtM) {
        stopped = true;
        for (var k = 0; k < 600; k++) {
          feed(y + (k % 3 - 1) * 4e-5, x + (k % 2) * 5e-5, br, 0.2);
        }
      }
      if (gap != null && next > gap.$1 && next < gap.$2) {
        t += 1;
      } else {
        feed(y, x, br, v);
      }
      next += v;
    }
    along += d;
  }
  return Result(tr, started, along);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tmp = Directory.systemTemp.createTempSync('koridor');
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
  m.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (c) async {
    if (c.method == 'speak') spoken.add(c.arguments as String);
    return 1;
  });
  setUpAll(() {
    roads = jsonDecode(File('test/veri/gercek_yollar.json').readAsStringSync());
    official = (jsonDecode(File('koridor-verisi/turkiye.json').readAsStringSync()) as List)
        .map((e) => Corridor.fromJson(e))
        .toList();
  });
  setUp(spoken.clear);

  const id = 'icisleri-1405'; // Ergani → Diyarbakır, 45 km
  double giris(String r) => (roads[r]['girisM'] as num).toDouble();
  double cikis(String r) => (roads[r]['cikisM'] as num).toDouble();

  test('baştan sona: girişte başlar, çıkışta biter', () {
    final p = drive(id).passage(id);
    expect(p, isNotNull);
    expect(p!.avgKmh, closeTo(kmh, 1.5));
    expect(p.partial, isFalse);
  });

  test('telefon yön bilgisi vermese de başlar', () {
    expect(drive(id, noHeading: true).passage(id)?.avgKmh, closeTo(kmh, 1.5));
  });

  test('takip koridorun ortasında açılınca oradan ölçer', () {
    final p = drive(id, fromM: giris(id) + 15000).passage(id);
    expect(p?.avgKmh, closeTo(kmh, 1.5));
    expect(p!.partial, isTrue);
    expect(p.distanceM, lessThan(35000));
    expect(spoken.first, contains('Ölçüm buradan başladı'));
  });

  test('girişte konum kesilirse kesinti bitince başlar', () {
    final g = giris(id);
    expect(drive(id, gap: (g - 1500, g + 3500)).passage(id)?.partial, isTrue);
  });

  test('çıkışta konum kesilirse geçiş yine kaydedilir', () {
    final c = cikis(id);
    expect(drive(id, gap: (c - 1000, c + 1000)).passage(id)?.avgKmh, closeTo(kmh, 3));
  });

  test('dururken GPS oynaması yol sayılmaz', () {
    final p = drive(id, stopAtM: giris(id) + 20000).passage(id);
    expect(p, isNotNull);
    expect(p!.distanceM, closeTo(cikis(id) - giris(id), 700));
  });

  test('karşı yöndeki koridor anons edilmez', () {
    for (final (road, other) in [
      ('icisleri-1415', 'icisleri-1405'),
      ('icisleri-1232', 'icisleri-1225'),
    ]) {
      final r = drive(road);
      expect(r.passage(road), isNotNull, reason: road);
      expect(r.started, isNot(contains(other)), reason: road);
    }
  });

  test('resmi liste eşitleme: yeniyi ekler, izi günceller, silineni geri getirmez', () async {
    Corridor c(String id, {double lat = 39, bool corrected = false, String name = 'x'}) => Corridor(
        id: id, name: name, startLat: lat, startLng: 32, startBearing: 90, endLat: lat,
        endLng: 32.1, limitKmh: 110, lengthM: 8500, corrected: corrected,
        track: [[lat, 32], [lat, 32.1]]);
    await Storage.saveSettings({'voiceOn': false});
    final tr = Tracker()
      ..corridors = [c('icisleri-1', name: 'Benim adım'), c('icisleri-2', corrected: true), c('9')];
    final list = [c('icisleri-1', lat: 40), c('icisleri-2', lat: 40), c('icisleri-3')];
    expect(await tr.syncOfficial(list), 1);
    final by = {for (final x in tr.corridors) x.id: x};
    expect(by['icisleri-1']!.startLat, 40);
    expect(by['icisleri-1']!.name, 'Benim adım');
    expect(by['icisleri-2']!.startLat, 39);
    expect(by.keys, containsAll(['9', 'icisleri-3']));
    await tr.deleteCorridor(by['icisleri-3']!);
    expect(await tr.syncOfficial(list), 0);
    expect((await Storage.loadSettings())['voiceOn'], false); // diğer ayarlar korunur
  });
}
