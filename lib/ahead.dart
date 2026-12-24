import 'package:geolocator/geolocator.dart';

import 'models.dart';

/// Sürüş yönünde, girişi ileride kalan bir koridor.
class Ahead {
  final Corridor corridor;

  /// Girişe kuş uçuşu uzaklık (m). Yol kıvrıldıkça gerçek mesafe biraz daha uzundur.
  final double distanceM;
  const Ahead(this.corridor, this.distanceM);
}

/// Girişine bu kadar kala "yaklaşıyorsun" ekranı gösterilir.
const double approachM = 2000;

/// Sürüş yönünde ilerideki koridorlar, yakından uzağa.
///
/// Yol bilgisi olmadığı için kestirimdir: koridorun girişi gidiş yönünün
/// önünde kalmalı ve koridorun giriş yönü gidiş yönüne benzemelidir. Giriş
/// uzaklaştıkça yol o arada kıvrılabileceği için pay genişler.
List<Ahead> corridorsAhead(
  List<Corridor> all,
  double lat,
  double lng,
  double heading, {
  double maxM = 30000,
  int limit = 3,
  Set<String> skip = const {},
}) {
  final out = <Ahead>[];
  // Ön eleme için derece cinsinden kaba kutu (1° enlem ≈ 111 km).
  final dLat = maxM / 111000;
  final dLng = dLat * 1.5;
  for (final c in all) {
    if ((c.startLat - lat).abs() > dLat || (c.startLng - lng).abs() > dLng) continue;
    if (skip.contains(c.id)) continue;
    final d = Geolocator.distanceBetween(lat, lng, c.startLat, c.startLng);
    if (d > maxM || d < 60) continue;
    final toStart = Geolocator.bearingBetween(lat, lng, c.startLat, c.startLng) % 360;
    final near = d <= approachM;
    if (bearingDiff(toStart, heading) > (near ? 35 : 30)) continue;
    if (bearingDiff(c.startBearing, heading) > (near ? 40 : 75)) continue;
    out.add(Ahead(c, d));
  }
  out.sort((a, b) => a.distanceM.compareTo(b.distanceM));
  return out.length > limit ? out.sublist(0, limit) : out;
}

/// Limit hızında koridoru geçme süresi; bundan kısa sürerse limit aşılmıştır.
Duration timeAtLimit(Corridor c) => Duration(seconds: (c.lengthM / (c.limitKmh / 3.6)).round());
