import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../main.dart';
import '../models.dart';
import '../official.dart';
import '../ui.dart';
import 'corridors_screen.dart';

/// Haritada gösterilen bir koridor ve listedeki durumu.
class MapCorridor {
  final Corridor corridor;

  /// Kullanıcının koridor listesinde mi (yoksa yalnızca APK'daki resmi veri mi).
  final bool inList;
  MapCorridor(this.corridor, {required this.inList});

  bool get isUser => !corridor.isOfficial;
  bool get corrected => corridor.corrected;

  /// Çizgi noktaları: kayıtlı iz, yoksa girişten çıkışa düz çizgi.
  late final List<LatLng> points = corridor.track.length > 1
      ? corridor.track.map((p) => LatLng(p[0], p[1])).toList()
      : [
          LatLng(corridor.startLat, corridor.startLng),
          LatLng(corridor.endLat, corridor.endLng),
        ];

  /// Hız sınırı etiketinin konduğu yer: çizginin ortasındaki nokta.
  late final LatLng labelPoint = points[points.length ~/ 2];

  /// Çizginin kapladığı alan (ekran dışındakileri atlamak için).
  late final LatLngBounds box = LatLngBounds.fromPoints(points);
}

/// Haritada gösterilecek koridorlar: kullanıcının listesi (kendi eklediği,
/// düzelttiği ve yüklediği resmi koridorlar) ile listede olmayan resmi
/// koridorlar. Aynı kimlik listede varsa listedeki (kullanıcının) hali kullanılır.
List<MapCorridor> mergeForMap(List<Corridor> mine, List<Corridor> official) {
  final ids = mine.map((c) => c.id).toSet();
  return [
    for (final c in official)
      if (!ids.contains(c.id)) MapCorridor(c, inList: false),
    // Kullanıcının koridorları en üstte çizilsin diye sonda.
    for (final c in mine) MapCorridor(c, inList: true),
  ];
}

/// Hız sınırına göre çizgi rengi.
Color limitColor(int kmh) {
  if (kmh <= 50) return const Color(0xFF2ECC71); // yeşil
  if (kmh <= 70) return const Color(0xFFF1C40F); // sarı
  if (kmh <= 90) return const Color(0xFFFF8C00); // turuncu
  if (kmh <= 110) return const Color(0xFFE53935); // kırmızı
  return const Color(0xFFB04DFF); // mor (120+)
}

const _legend = [
  (50, '≤50'),
  (70, '60–70'),
  (90, '80–90'),
  (110, '100–110'),
  (130, '120+'),
];

/// Koridorların hepsini, kullanıcının konumu çevresinde, hız sınırlarıyla
/// gösteren harita.
class OverviewMapScreen extends StatefulWidget {
  const OverviewMapScreen({super.key});

  @override
  State<OverviewMapScreen> createState() => _OverviewMapScreenState();
}

class _OverviewMapScreenState extends State<OverviewMapScreen> {
  static const _turkey = LatLng(39.0, 35.0);
  static const _labelMinZoom = 9.0;

  final _map = MapController();
  List<Corridor> _official = [];
  LatLng? _me;
  StreamSubscription<Position>? _posSub;
  bool _follow = true;
  bool _mapReady = false;

  @override
  void initState() {
    super.initState();
    final p = tracker.lastPos;
    if (p != null) _me = LatLng(p.latitude, p.longitude);
    loadOfficialCorridors().then((l) {
      if (mounted) setState(() => _official = l);
    });
    _startLocation();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    super.dispose();
  }

  Future<void> _startLocation() async {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      _toast('Konum izni yok; harita Türkiye geneline açıldı.');
      return;
    }
    if (!await Geolocator.isLocationServiceEnabled()) {
      _toast('Konum servisi kapalı; harita Türkiye geneline açıldı.');
      return;
    }
    if (_me == null) {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) _setMe(last);
    }
    _posSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
      ),
    ).listen(_setMe, onError: (_) {});
  }

  void _setMe(Position p) {
    if (!mounted) return;
    final first = _me == null;
    setState(() => _me = LatLng(p.latitude, p.longitude));
    if (_mapReady && (first || _follow)) {
      _map.move(_me!, first ? 11 : _map.camera.zoom);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: tracker,
      builder: (context, _) {
        final items = mergeForMap(tracker.corridors, _official);
        return Scaffold(
          appBar: AppBar(title: const Text('Koridor haritası')),
          body: Stack(
            children: [
              FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: _me ?? _turkey,
                  initialZoom: _me != null ? 11 : 6,
                  minZoom: 5,
                  maxZoom: 18,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
                  onMapReady: () {
                    _mapReady = true;
                    if (_me != null) _map.move(_me!, 11);
                  },
                  onPositionChanged: (camera, hasGesture) {
                    if (hasGesture && _follow) setState(() => _follow = false);
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.furkanvarol.koridor',
                    maxNativeZoom: 19,
                  ),
                  _CorridorLines(items),
                  if (_me != null)
                    MarkerLayer(markers: [
                      Marker(
                        point: _me!,
                        width: 22,
                        height: 22,
                        child: Container(
                          decoration: BoxDecoration(
                            color: K.signBlue,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                            boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black54)],
                          ),
                        ),
                      ),
                    ]),
                  _LimitLabels(items, minZoom: _labelMinZoom, onTap: _showInfo),
                  const OsmAttribution(),
                ],
              ),
              const Positioned(left: 12, right: 12, top: 8, child: _Legend()),
            ],
          ),
          floatingActionButton: FloatingActionButton(
            backgroundColor: K.text,
            foregroundColor: K.bg,
            tooltip: 'Konumuma git',
            onPressed: () {
              if (_me == null) {
                _toast('Konum henüz alınamadı.');
                _startLocation();
                return;
              }
              setState(() => _follow = true);
              _map.move(_me!, max(_map.camera.zoom, 12));
            },
            child: Icon(_follow ? Icons.my_location : Icons.location_searching),
          ),
        );
      },
    );
  }

  void _showInfo(MapCorridor m) {
    final c = m.corridor;
    // Limit hızında koridoru geçme süresi (bundan kısa sürmesi limit aşımıdır).
    final atLimit = Duration(seconds: (c.lengthM / (c.limitKmh / 3.6)).round());
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  LimitSign(c.limitKmh, size: 56, user: m.isUser),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.name,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: K.num(24).copyWith(height: 1.1)),
                        const SizedBox(height: 4),
                        Text(
                          m.isUser
                              ? 'Senin eklediğin koridor'
                              : m.corrected
                                  ? 'Resmi koridor, tabelalara göre düzelttin'
                                  : m.inList
                                      ? 'Resmi koridor, listende'
                                      : 'Resmi koridor, listende yok (takipte uyarı vermez)',
                          style: K.small,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: _SheetStat('Uzunluk', '${trNum(c.lengthM / 1000)} km')),
                  const SizedBox(width: 8),
                  Expanded(child: _SheetStat('Limitte süre', fmtDuration(atLimit))),
                  const SizedBox(width: 8),
                  Expanded(child: _SheetStat('Yön', bearingName(c.startBearing))),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(backgroundColor: Colors.transparent),
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => CorridorMapScreen(c)),
                        );
                      },
                      child: const Text('Yakından gör'),
                    ),
                  ),
                  if (!m.inList) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          final n = await tracker.importCorridors([c]);
                          _toast(n > 0 ? 'Listene eklendi: ${c.name}' : 'Zaten listende.');
                        },
                        child: const Text('Listeme ekle'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetStat extends StatelessWidget {
  final String label;
  final String value;
  const _SheetStat(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return KCard(
      color: K.surface2,
      radius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: K.muted)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, maxLines: 1, style: K.num(22)),
          ),
        ],
      ),
    );
  }
}

/// Koridor çizgileri: renk hız sınırını gösterir. Kullanıcının kendi eklediği
/// koridorlar kesik çizgiyle, listede olmayan resmi koridorlar soluk çizilir.
class _CorridorLines extends StatelessWidget {
  final List<MapCorridor> items;
  const _CorridorLines(this.items);

  @override
  Widget build(BuildContext context) {
    final bounds = MapCamera.of(context).visibleBounds;
    final lines = <Polyline>[];
    for (final m in items) {
      final pts = m.points;
      if (!bounds.isOverlapping(m.box)) continue;
      final color = limitColor(m.corridor.limitKmh);
      lines.add(Polyline(
        points: pts,
        strokeWidth: m.inList ? 5 : 3,
        color: m.inList ? color : color.withValues(alpha: 0.45),
        borderStrokeWidth: m.inList ? 1.5 : 0,
        borderColor: Colors.black54,
        pattern: m.isUser
            ? StrokePattern.dashed(segments: const [14, 8])
            : const StrokePattern.solid(),
      ));
    }
    return PolylineLayer(polylines: lines);
  }
}

/// Her koridorun ortasında hız sınırı tabelası (yakınlaşınca görünür).
class _LimitLabels extends StatelessWidget {
  final List<MapCorridor> items;
  final double minZoom;
  final void Function(MapCorridor) onTap;
  const _LimitLabels(this.items, {required this.minZoom, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    if (cam.zoom < minZoom) return const SizedBox.shrink();
    final bounds = cam.visibleBounds;
    final size = cam.zoom >= 12 ? 34.0 : 28.0;
    final markers = <Marker>[];
    for (final m in items) {
      final p = m.labelPoint;
      if (!bounds.contains(p)) continue;
      markers.add(Marker(
        point: p,
        width: size + 8,
        height: size + 8,
        child: GestureDetector(
          onTap: () => onTap(m),
          child: Opacity(
            opacity: m.inList ? 1 : 0.6,
            child: Center(child: LimitSign(m.corridor.limitKmh, size: size, user: m.isUser, shadow: true)),
          ),
        ),
      ));
    }
    return MarkerLayer(markers: markers);
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 12, color: K.soft);
    return KCard(
      color: K.surface.withValues(alpha: 0.94),
      radius: 14,
      border: K.line,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              for (final (kmh, label) in _legend)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Column(
                      children: [
                        Container(
                          height: 5,
                          decoration: BoxDecoration(
                              color: limitColor(kmh), borderRadius: BorderRadius.circular(3)),
                        ),
                        const SizedBox(height: 4),
                        Text(label, style: small, maxLines: 1),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('km/s · kesik: senin eklediğin', style: TextStyle(fontSize: 12, color: K.muted)),
              Text('soluk: listende yok', style: TextStyle(fontSize: 12, color: K.muted)),
            ],
          ),
        ],
      ),
    );
  }
}

/// OpenStreetMap kullanım koşulları gereği harita üzerindeki atıf.
class OsmAttribution extends StatelessWidget {
  const OsmAttribution({super.key});

  @override
  Widget build(BuildContext context) {
    return const SimpleAttributionWidget(
      source: Text('© OpenStreetMap katkıcıları'),
      backgroundColor: Colors.white70,
    );
  }
}
