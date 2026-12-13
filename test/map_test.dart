import 'package:flutter_test/flutter_test.dart';
import 'package:koridor/models.dart';
import 'package:koridor/screens/overview_map_screen.dart';

Corridor _c(String id, {int limit = 110, bool corrected = false}) => Corridor(
      id: id,
      name: id,
      startLat: 39,
      startLng: 32,
      startBearing: 90,
      endLat: 39,
      endLng: 32.1,
      limitKmh: limit,
      lengthM: 8500,
      track: [
        [39, 32],
        [39, 32.05],
        [39, 32.1]
      ],
      corrected: corrected,
    );

void main() {
  test('haritada kullanıcının koridorları ve listede olmayan resmiler görünür', () {
    final mine = [
      _c('1700000000000', limit: 70), // kullanıcının eklediği
      _c('icisleri-1', limit: 90, corrected: true), // düzeltilmiş resmi
    ];
    final official = [_c('icisleri-1'), _c('icisleri-2')];
    final m = mergeForMap(mine, official);

    expect(m.map((x) => x.corridor.id).toList()..sort(),
        ['1700000000000', 'icisleri-1', 'icisleri-2']);
    final fixed = m.firstWhere((x) => x.corridor.id == 'icisleri-1');
    expect(fixed.inList, isTrue);
    expect(fixed.corrected, isTrue);
    expect(fixed.corridor.limitKmh, 90); // kullanıcının hali, resmi değil
    final user = m.firstWhere((x) => x.corridor.id == '1700000000000');
    expect(user.isUser, isTrue);
    expect(m.firstWhere((x) => x.corridor.id == 'icisleri-2').inList, isFalse);
    expect(user.labelPoint.longitude, closeTo(32.05, 1e-9));
  });

  test('hız sınırına göre renkler ayrışır', () {
    expect(limitColor(50), isNot(limitColor(110)));
    expect(limitColor(70), isNot(limitColor(90)));
    expect(limitColor(130), isNot(limitColor(110)));
  });
}
