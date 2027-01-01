import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koridor/models.dart';
import 'package:koridor/tracker.dart';

Corridor _c(String id, {String name = 'x', double lat = 39}) => Corridor(
      id: id,
      name: name,
      startLat: lat,
      startLng: 32,
      startBearing: 90,
      endLat: lat,
      endLng: 32.1,
      limitKmh: 110,
      lengthM: 8500,
      track: [],
    );

void main() {
  test('resmi koridor yüklemek kullanıcının koridorlarını korur', () {
    final user = _c('1700000000000', name: 'Benim koridorum');
    final userR = _c('1700000000000r', name: 'Benim koridorum (dönüş)');
    // Tabelalara göre düzeltilmiş resmi koridor: üzerine yazılmamalı.
    final fixed = _c('icisleri-1433', name: 'Düzeltilmiş', lat: 40);
    final existing = [user, userR, fixed];

    final official = [_c('icisleri-1433'), _c('icisleri-9999'), _c('icisleri-9999')];
    final fresh = Tracker.newCorridors(existing, official);

    expect(fresh.map((c) => c.id), ['icisleri-9999']);
    final all = [...existing, ...fresh];
    expect(all.where((c) => c.id == '1700000000000').single.name, 'Benim koridorum');
    expect(all.where((c) => c.id == 'icisleri-1433').single.startLat, 40);
  });

  test('eski sürümün kayıt biçimi okunabiliyor ve gömülü veri ayrıştırılıyor', () {
    // Eski sürümün corridors.json biçimi (doğrulama alanları yok).
    final old = jsonDecode(jsonEncode([_c('1700000000000').toJson()]..first.removeWhere(
        (k, _) => k.startsWith('verif') || k.startsWith('sign')))) as List;
    expect(Corridor.fromJson(old.first as Map<String, dynamic>).id, '1700000000000');

    for (final f in ['koridor-verisi/ankara-izmir.json', 'koridor-verisi/turkiye.json']) {
      final list = (jsonDecode(File(f).readAsStringSync()) as List)
          .map((e) => Corridor.fromJson(e as Map<String, dynamic>))
          .toList();
      expect(list, isNotEmpty, reason: f);
      expect(list.every((c) => c.id.startsWith('icisleri-') && c.track.length >= 2), isTrue,
          reason: f);
    }
  });
}
