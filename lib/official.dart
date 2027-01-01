import 'dart:convert';

import 'package:flutter/services.dart';

import 'models.dart';

/// APK'ya gömülü resmi koridorlar: tüm Türkiye listesi (turkiye.json) ve
/// sahada denenmiş Ankara–İzmir listesi. Aynı kimlik iki dosyada da varsa
/// Türkiye listesindeki (daha yeni) kullanılır. Bakanlık verisinde aktif
/// olmadığı belirtilen koridorlar (activity != 3) alınmaz.
///
/// Her çağrıda dosyalardan yeni nesneler üretilir; dönen koridorlar
/// kullanıcının listesine eklenip düzenlenebilir.
Future<List<Corridor>> loadOfficialCorridors() async {
  final byId = <String, Corridor>{};
  for (final path in ['koridor-verisi/ankara-izmir.json', 'koridor-verisi/turkiye.json']) {
    final String raw;
    try {
      raw = await rootBundle.loadString(path);
    } catch (_) {
      continue; // dosya bu sürümde yok
    }
    for (final e in (jsonDecode(raw) as List).cast<Map<String, dynamic>>()) {
      final act = e['activity'];
      if (act != null && act != 3) continue;
      final c = Corridor.fromJson(e);
      byId[c.id] = c;
    }
  }
  return byId.values.toList();
}
