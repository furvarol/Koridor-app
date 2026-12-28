import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../main.dart';
import '../models.dart';
import '../official.dart';
import '../ui.dart';
import 'overview_map_screen.dart';

/// Liste süzgeci.
enum CorridorFilter {
  all('Tümü'),
  official('Resmi'),
  mine('Senin'),
  verified('Doğrulanan');

  final String label;
  const CorridorFilter(this.label);

  bool matches(Corridor c) => switch (this) {
        all => true,
        official => c.isOfficial,
        mine => !c.isOfficial,
        verified => c.corrected || c.verify == 'ok',
      };
}

/// Aramada büyük/küçük harf ve Türkçe harf farkını yok sayar
/// ("usak" yazınca "Uşak" bulunur).
String foldTr(String s) {
  const from = 'İIıŞşĞğÜüÖöÇçÂâÎîÛû';
  const to = 'iiissgguuooccaaiiuu';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch.toLowerCase());
  }
  return b.toString();
}

/// Koridorları süzgece ve arama metnine göre süzer (her kelime adda geçmeli).
List<Corridor> filterCorridors(List<Corridor> all, CorridorFilter filter, String query) {
  final words = foldTr(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  return [
    for (final c in all)
      if (filter.matches(c))
        if (words.isEmpty || _hasAll(foldTr(c.name), words)) c,
  ];
}

bool _hasAll(String name, List<String> words) => words.every(name.contains);

/// Giriş yönünün adı: 270° → "batıya".
String bearingName(double deg) {
  const names = [
    'kuzeye',
    'kuzeydoğuya',
    'doğuya',
    'güneydoğuya',
    'güneye',
    'güneybatıya',
    'batıya',
    'kuzeybatıya'
  ];
  return names[(((deg % 360) + 22.5) ~/ 45) % 8];
}

/// Kayıtlı koridorların listesi; dokununca haritada gösterir, düzenler, siler.
class CorridorsScreen extends StatefulWidget {
  const CorridorsScreen({super.key});

  @override
  State<CorridorsScreen> createState() => _CorridorsScreenState();
}

class _CorridorsScreenState extends State<CorridorsScreen> {
  final _search = TextEditingController();
  CorridorFilter _filter = CorridorFilter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: tracker,
      builder: (context, _) {
        final all = tracker.corridors;
        final cs = filterCorridors(all, _filter, _search.text);
        final official = all.where((c) => c.isOfficial).length;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              sliver: SliverList.list(children: [
                _header(context, official, all.length - official),
                const SizedBox(height: 12),
                _searchBox(),
                const SizedBox(height: 12),
                _filters(),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const OverviewMapScreen()),
                  ),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Haritada gör'),
                ),
                const SizedBox(height: 12),
              ]),
            ),
            if (cs.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      all.isEmpty
                          ? 'Henüz koridor yok.\n\n"Resmileri yükle" ile bakanlık koridorlarını ekle ya da '
                              'sürüş ekranında giriş tabelasında "Koridor başlangıcı", çıkış tabelasında "Bitiş" bas.'
                          : 'Bu aramaya uyan koridor yok.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, height: 1.4, color: K.muted),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                sliver: SliverList.builder(
                  itemCount: cs.length,
                  itemBuilder: (context, i) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _card(context, cs[i]),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _header(BuildContext context, int official, int mine) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Koridorlar', style: K.num(36)),
              const SizedBox(height: 4),
              Text('$official resmi · $mine senin eklediğin',
                  style: const TextStyle(fontSize: 14, color: K.muted)),
            ],
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            textStyle: const TextStyle(fontFamily: 'Barlow', fontSize: 14, fontWeight: FontWeight.w600),
          ),
          onPressed: () => _importOfficial(context),
          child: const Text('Resmileri yükle'),
        ),
      ],
    );
  }

  Widget _searchBox() {
    return TextField(
      controller: _search,
      onChanged: (_) => setState(() {}),
      textInputAction: TextInputAction.search,
      style: const TextStyle(fontSize: 15, color: K.text),
      decoration: InputDecoration(
        hintText: 'İl, ilçe veya koridor adı ara',
        hintStyle: const TextStyle(color: K.muted),
        prefixIcon: const Icon(Icons.search, color: K.muted, size: 20),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Aramayı temizle',
                icon: const Icon(Icons.close, color: K.muted, size: 20),
                onPressed: () => setState(_search.clear),
              ),
        filled: true,
        fillColor: K.surface,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: K.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: K.text),
        ),
      ),
    );
  }

  Widget _filters() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final f in CorridorFilter.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Semantics(
                button: true,
                selected: f == _filter,
                child: Material(
                  color: f == _filter ? K.text : Colors.transparent,
                  shape: StadiumBorder(side: BorderSide(color: f == _filter ? K.text : K.line)),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: () => setState(() => _filter = f),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      child: Text(f.label,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: f == _filter ? K.bg : K.soft)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, Corridor c) {
    return Material(
      color: K.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => CorridorMapScreen(c)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 0, 12),
          child: Row(
            children: [
              LimitSign(c.limitKmh, size: 46, user: !c.isOfficial),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16, height: 1.25, fontWeight: FontWeight.w600, color: K.text)),
                    const SizedBox(height: 4),
                    Text('${trNum(c.lengthM / 1000)} km · ${bearingName(c.startBearing)}', style: K.small),
                    const SizedBox(height: 6),
                    _VerifyBadge(c),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Koridor seçenekleri',
                icon: const Icon(Icons.more_vert, color: K.muted),
                onSelected: (v) async {
                  if (v == 'edit') await _edit(context, c);
                  if (v == 'delete' && context.mounted) await _delete(context, c);
                  if (v == 'restore' && context.mounted) await _restore(context, c);
                  if (v == 'reverse') {
                    final r = await tracker.addReverse(c);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('Ters yön eklendi: ${r.name}')));
                    }
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Düzenle')),
                  const PopupMenuItem(value: 'reverse', child: Text('Ters yönünü ekle')),
                  if (c.corrected) const PopupMenuItem(value: 'restore', child: Text('Resmi haline döndür')),
                  const PopupMenuItem(value: 'delete', child: Text('Sil')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Tabelalara göre düzeltilmiş koridoru bakanlık verisine geri çevirir.
  Future<void> _restore(BuildContext context, Corridor c) async {
    String msg;
    try {
      final orig = (await loadOfficialCorridors()).where((o) => o.id == c.id).firstOrNull;
      if (orig == null) {
        msg = 'Bu koridorun resmi verisi bulunamadı.';
      } else {
        await tracker.restoreOfficial(orig);
        msg = 'Resmi haline döndürüldü: ${c.name}';
      }
    } catch (e) {
      msg = 'Geri alınamadı: $e';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// APK'ya gömülü İçişleri Bakanlığı verisini (koridor-verisi/) ekler.
  Future<void> _importOfficial(BuildContext context) async {
    String msg;
    try {
      final list = await loadOfficialCorridors();
      final n = await tracker.importCorridors(list);
      msg = n == 0
          ? 'Resmi koridorlar zaten yüklü (${list.length} koridor).'
          : '$n resmi koridor eklendi.';
    } catch (e) {
      msg = 'Yüklenemedi: $e';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _edit(BuildContext context, Corridor c) async {
    final nameCtrl = TextEditingController(text: c.name);
    final limitCtrl = TextEditingController(text: '${c.limitKmh}');
    final lenCtrl = TextEditingController(text: (c.lengthM / 1000).toStringAsFixed(2));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Koridoru düzenle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Ad')),
            TextField(
                controller: limitCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Limit (km/s)')),
            TextField(
                controller: lenCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Uzunluk (km)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Kaydet')),
        ],
      ),
    );
    if (ok == true) {
      c.name = nameCtrl.text.trim();
      c.limitKmh = int.tryParse(limitCtrl.text) ?? c.limitKmh;
      final km = double.tryParse(lenCtrl.text.replaceAll(',', '.'));
      if (km != null && km > 0) c.lengthM = km * 1000;
      await tracker.updateCorridor(c);
    }
  }

  Future<void> _delete(BuildContext context, Corridor c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('"${c.name}" silinsin mi?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sil')),
        ],
      ),
    );
    if (ok == true) await tracker.deleteCorridor(c);
  }
}

class CorridorMapScreen extends StatelessWidget {
  final Corridor c;
  const CorridorMapScreen(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    final start = LatLng(c.startLat, c.startLng);
    final end = LatLng(c.endLat, c.endLng);
    final track = c.track.map((p) => LatLng(p[0], p[1])).toList();
    final center = LatLng((c.startLat + c.endLat) / 2, (c.startLng + c.endLng) / 2);
    return Scaffold(
      appBar: AppBar(title: Text(c.name)),
      body: FlutterMap(
        options: MapOptions(initialCenter: center, initialZoom: 12),
        children: [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.furkanvarol.koridor',
            maxNativeZoom: 19,
          ),
          if (track.length > 1)
            PolylineLayer(polylines: [
              Polyline(
                points: track,
                color: limitColor(c.limitKmh),
                strokeWidth: 5,
                borderStrokeWidth: 1.5,
                borderColor: Colors.black54,
              ),
            ]),
          MarkerLayer(markers: [
            Marker(
              point: start,
              width: 44,
              height: 44,
              child: LimitSign(c.limitKmh, size: 40, user: !c.isOfficial, shadow: true),
            ),
            Marker(point: end, child: const Icon(Icons.flag_circle, color: Colors.black87, size: 36)),
          ]),
          const OsmAttribution(),
        ],
      ),
    );
  }
}

/// Koridorun kaynağı ve sahada doğrulanma durumu.
class _VerifyBadge extends StatelessWidget {
  final Corridor c;
  const _VerifyBadge(this.c);

  @override
  Widget build(BuildContext context) {
    String d(double? v) => v == null ? '?' : (v < 1000 ? '${v.round()} m' : '${trNum(v / 1000)} km');
    if (!c.isOfficial) return const KTag('Senin eklediğin', color: K.blue, bg: K.blueBg);
    if (c.corrected) return const KTag('Tabelalara göre düzeltildi', color: K.blue, bg: K.blueBg);
    return switch (c.verify) {
      'ok' => const KTag('Tabelada doğrulandı', color: K.green, bg: K.greenBg),
      'fail' => KTag('Doğrulanmadı: giriş ${d(c.verifyStartM)}, çıkış ${d(c.verifyEndM)} fark',
          color: K.amber, bg: K.amberBg),
      _ => const KTag('Resmi'),
    };
  }
}
