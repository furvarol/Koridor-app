import 'package:flutter_test/flutter_test.dart';
import 'package:koridor/home_widget.dart';
import 'package:koridor/models.dart';
import 'package:koridor/tracker.dart';

/// 10 km'lik, limiti 90 olan koridorda [km] yolu [sec] saniyede gitmiş sürüş.
Tracker _drive(double km, int sec, DateTime now) {
  final c = Corridor(
    id: 'a',
    name: 'Ankara–Polatlı',
    startLat: 39,
    startLng: 32,
    startBearing: 90,
    endLat: 39,
    endLng: 32.1,
    limitKmh: 90,
    lengthM: 10000,
    track: [],
  );
  final r = CorridorRun(c, now.subtract(Duration(seconds: sec)), 0, TrackGeo(c))
    ..confirmed = true
    ..distanceM = km * 1000;
  return Tracker()
    ..running = true
    ..runs.add(r);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();

  test('takip kapalı ve koridor dışı', () {
    expect(HomeWidget.stateOf(Tracker(), now), {'state': 'off'});
    expect(HomeWidget.stateOf(Tracker()..running = true, now), {'state': 'idle'});
  });

  test('koridorda ortalama, izin verilen hız ve kalan yol', () {
    // 5 km 225 sn: ortalama 80. Kalan 5 km için 175 sn var: 103 km/s.
    final s = HomeWidget.stateOf(_drive(5, 225, now), now);
    expect(s['state'], 'active');
    expect(s['level'], 'ok');
    expect(s['avg'], 80);
    expect(s['limit'], 90);
    expect(s['max'], 103);
    expect(s['km'], '5,0');
    expect(s['progress'], 500);
  });

  test('limite yaklaşma, aşma ve artık tutturulamama', () {
    expect(HomeWidget.stateOf(_drive(5, 204, now), now)['level'], 'near'); // 88
    expect(HomeWidget.stateOf(_drive(5, 180, now), now)['level'], 'over'); // 100
    // 9 km sonra ortalama hâlâ limitin altında, ama kalan yol için süre kalmamış.
    expect(HomeWidget.stateOf(_drive(9, 401, now), now)['max'], 0);
  });

  test('araç dururken zaman geçtikçe ortalama düşer', () {
    final t = _drive(5, 225, now);
    final later = now.add(const Duration(minutes: 2));
    expect(HomeWidget.stateOf(t, later)['avg'], lessThan(80));
  });
}
