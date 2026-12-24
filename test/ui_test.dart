// Yeni arayüz: arama/süzgeç yardımcıları ve ekranların küçük ve büyük
// telefonda taşma olmadan çizildiğinin denetimi.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:koridor/ahead.dart';
import 'package:koridor/main.dart';
import 'package:koridor/models.dart';
import 'package:koridor/screens/corridors_screen.dart';
import 'package:koridor/screens/drive_screen.dart';
import 'package:koridor/ui.dart';

Corridor _c(String id, String name, {String? verify, bool corrected = false}) => Corridor(
      id: id,
      name: name,
      startLat: 39,
      startLng: 32,
      startBearing: 270,
      endLat: 39,
      endLng: 32.1,
      limitKmh: 110,
      lengthM: 8500,
      verify: verify,
      corrected: corrected,
    );

/// Uygulamanın yazı tiplerini yükler; yoksa test yazı tipi her harfi kare
/// çizer ve gerçekte olmayan taşmalar görünür.
Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await l.load();
  }

  await load('Barlow', [
    'assets/fonts/Barlow-Regular.ttf',
    'assets/fonts/Barlow-Medium.ttf',
    'assets/fonts/Barlow-SemiBold.ttf',
  ]);
  await load('BarlowCondensed', [
    'assets/fonts/BarlowCondensed-Medium.ttf',
    'assets/fonts/BarlowCondensed-SemiBold.ttf',
    'assets/fonts/BarlowCondensed-Bold.ttf',
  ]);
  final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await load('MaterialIcons', [icons.path]);
}

/// Koridor izinin [from]–[fraction] arasını [kmh] hızla, şu anda bitecek
/// şekilde sürer.
void _driveInto(Corridor c, {required double fraction, required double kmh, double from = 0}) {
  final t = c.track;
  final ms = kmh / 3.6;
  final pts = <(double, double, double, double)>[]; // lat, lng, yön, sonraki noktaya metre
  for (var i = 1; i < t.length; i++) {
    final a = t[i - 1], b = t[i];
    final d = Geolocator.distanceBetween(a[0], a[1], b[0], b[1]);
    if (d < 0.5) continue;
    final br = Geolocator.bearingBetween(a[0], a[1], b[0], b[1]) % 360;
    final n = (d / 25).ceil();
    for (var k = 0; k < n; k++) {
      pts.add((a[0] + (b[0] - a[0]) * k / n, a[1] + (b[1] - a[1]) * k / n, br, d / n));
    }
  }
  final use = pts.sublist((pts.length * from).round(), (pts.length * fraction).round());
  // Son nokta şu ana denk gelsin diye süreler sondan geriye toplanır.
  final ago = List<double>.filled(use.length, 0);
  for (var i = use.length - 2; i >= 0; i--) {
    ago[i] = ago[i + 1] + use[i].$4 / ms;
  }
  final end = DateTime.now();
  for (var i = 0; i < use.length; i++) {
    final (lat, lng, br, _) = use[i];
    tracker.feed(Position(
      latitude: lat,
      longitude: lng,
      timestamp: end.subtract(Duration(milliseconds: (ago[i] * 1000).round())),
      accuracy: 4, altitude: 0, altitudeAccuracy: 0,
      heading: br, headingAccuracy: 0, speed: ms, speedAccuracy: 0,
    ));
  }
}

/// Koridor girişinin [m] metre gerisinde, koridor yönünde 108 km/s giden konum.
Position _before(Corridor c, double m) {
  final back = (c.startBearing + 180) * pi / 180;
  return Position(
    latitude: c.startLat + m * cos(back) / 111320,
    longitude: c.startLng + m * sin(back) / (111320 * cos(c.startLat * pi / 180)),
    timestamp: DateTime.now(),
    accuracy: 4, altitude: 0, altitudeAccuracy: 0,
    heading: c.startBearing, headingAccuracy: 0, speed: 30, speedAccuracy: 0,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tmp = Directory.systemTemp.createTempSync('koridor-ui');
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
  m.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (c) async => 1);
  m.setMockMethodCallHandler(const MethodChannel('wakelock_plus'), (c) async => null);

  // SHOTS=<klasör> verilirse her ekranın görüntüsü oraya yazılır.
  final shots = Platform.environment['SHOTS'];
  late List<Corridor> official;

  setUpAll(() async {
    await _loadFonts();
    await initializeDateFormatting('tr_TR');
    final list = jsonDecode(File('koridor-verisi/ankara-izmir.json').readAsStringSync()) as List;
    official = [for (final e in list) Corridor.fromJson(e)];
  });

  test('arama Türkçe harf ve büyük/küçük harf farkını yok sayar', () {
    final all = [
      _c('icisleri-1', 'Uşak Merkez (İzmir Yolu) – Manisa Kula'),
      _c('icisleri-2', 'Manisa Kula – Manisa Ahmetli', verify: 'ok'),
      _c('1700000000000', 'Siirt–Kurtalan'),
      _c('icisleri-3', 'Diyarbakır Bismil – Batman Merkez', corrected: true),
    ];
    List<String> ids(CorridorFilter f, String q) => [for (final c in filterCorridors(all, f, q)) c.id];

    expect(ids(CorridorFilter.all, ''), hasLength(4));
    expect(ids(CorridorFilter.all, 'usak'), ['icisleri-1']);
    expect(ids(CorridorFilter.all, 'IZMIR'), ['icisleri-1']);
    expect(ids(CorridorFilter.all, 'kula manisa'), ['icisleri-1', 'icisleri-2']);
    expect(ids(CorridorFilter.all, 'diyarbakir bismil'), ['icisleri-3']);
    expect(ids(CorridorFilter.all, 'ankara'), isEmpty);
    expect(ids(CorridorFilter.mine, ''), ['1700000000000']);
    expect(ids(CorridorFilter.official, ''), ['icisleri-1', 'icisleri-2', 'icisleri-3']);
    expect(ids(CorridorFilter.verified, ''), ['icisleri-2', 'icisleri-3']);
    expect(ids(CorridorFilter.verified, 'kula'), ['icisleri-2']);
  });

  test('yön adı ve renk durumu', () {
    expect(bearingName(0), 'kuzeye');
    expect(bearingName(350), 'kuzeye');
    expect(bearingName(90), 'doğuya');
    expect(bearingName(268), 'batıya');
    expect(bearingName(225), 'güneybatıya');
    expect(Tone.of(100, 110), Tone.ok);
    expect(Tone.of(108, 110), Tone.near);
    expect(Tone.of(110.4, 110), Tone.over);
    expect(trNum(21.44), '21,4');
    expect(fmtDuration(const Duration(minutes: 24, seconds: 31)), '24:31');
  });

  test('ilerideki koridorlar: yalnızca gidiş yönünde ve önde olanlar', () {
    final c = _c('icisleri-9', 'Batıya giden'); // giriş 39, 32; yön 270 (batı)
    List<String> at(double lat, double lng, double heading) =>
        [for (final a in corridorsAhead([c], lat, lng, heading)) a.corridor.id];

    // Girişin 5 km doğusunda, batıya giderken: önde.
    expect(at(39, 32.058, 270), ['icisleri-9']);
    final d = corridorsAhead([c], 39, 32.058, 270).single.distanceM;
    expect(d, closeTo(5000, 200));
    // Aynı yerde doğuya giderken (koridor arkada): yok.
    expect(at(39, 32.058, 90), isEmpty);
    // Girişin batısında (geçilmiş), batıya giderken: yok.
    expect(at(39, 31.95, 270), isEmpty);
    // Karşıdan gelen şerit: koridor önde ama yönü ters.
    final rev = _c('icisleri-10', 'Doğuya giden')..startBearing = 90;
    expect([for (final a in corridorsAhead([rev], 39, 32.058, 270)) a.corridor.id], isEmpty);
    // 30 km'den uzaktaki listelenmez.
    expect(at(39, 32.5, 270), isEmpty);
    // Zaten ölçülen koridor atlanır.
    expect(corridorsAhead([c], 39, 32.058, 270, skip: {'icisleri-9'}), isEmpty);
  });

  for (final (name, size) in [('küçük telefon', const Size(360, 640)), ('büyük telefon', const Size(412, 915))]) {
    testWidgets('ekranlar taşmadan çizilir: $name', (tester) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      final key = GlobalKey();
      Future<void> shot(String file) async {
        if (shots == null) return;
        await tester.runAsync(() async {
          final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: 2);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$shots/${size.width.round()}-$file.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      tracker.runs.clear();
      tracker.corridors = [
        ...official,
        _c('1700000000000', 'Siirt–Kurtalan'),
      ];
      official[1].verify = 'ok';
      official[2].verify = 'fail';
      official[2].verifyStartM = 420;
      official[2].verifyEndM = 1300;
      tracker.passages = [
        for (final (i, kmh) in [106.0, 108.0, 113.0, 103.0, 107.0].indexed)
          Passage(
            corridorId: official[i].id,
            corridorName: official[i].name,
            startedAt: DateTime(2026, 12, 5, 14 - i, 20),
            endedAt: DateTime(2026, 12, 5, 14 - i, 20)
                .add(Duration(seconds: (official[i].lengthM / (kmh / 3.6)).round())),
            distanceM: official[i].lengthM,
            limitKmh: 110,
            maxSpeedKmh: kmh + 15,
          ),
      ];

      await tester.pumpWidget(RepaintBoundary(key: key, child: const KoridorApp()));
      await tester.pump();
      expect(find.text('ANLIK HIZ'), findsOneWidget);
      await shot('1-bekleme');

      // Koridor içinde: limitin altında, limite yakın ve limitin üstünde.
      final c = official.firstWhere((c) => c.lengthM > 50000 && c.lengthM < 80000);
      for (final (label, kmh, status) in [
        ('2-koridor-alti', 100.0, 'Limitin altındasın'),
        ('3-koridor-yakin', 109.0, 'Limite yaklaşıyorsun'),
        ('4-koridor-ustu', 118.0, 'Ortalama limitin üstünde'),
      ]) {
        tracker.runs.clear();
        tracker.running = true;
        _driveInto(c, fraction: 0.6, kmh: kmh);
        await tester.pump();
        expect(tracker.primary, isNotNull, reason: 'koridora girilmeliydi');
        // Giriş onayı kısa süre görünür, sonra kendiliğinden sürüş ekranına geçer.
        expect(find.text('Ölçüm başladı'), findsOneWidget);
        expect(find.text('Geri al'), findsOneWidget);
        if (kmh == 100.0) await shot('2a-giris');
        await tester.pump(DriveScreen.entryFor + const Duration(seconds: 1));
        expect(find.text('Ölçüm başladı'), findsNothing);
        expect(find.text('ORTALAMA'), findsOneWidget);
        expect(find.text('SONA KADAR EN FAZLA'), findsOneWidget);
        expect(find.text(status), findsOneWidget);
        await shot(label);
      }

      // "Geri al": ölçüm düşer, geçmişe kayıt yazılmaz, hemen yeniden başlamaz.
      tracker.runs.clear();
      await tester.pump();
      final before = tracker.passages.length;
      _driveInto(c, fraction: 0.3, kmh: 100);
      await tester.pump();
      await tester.tap(find.text('Geri al'));
      await tester.pump();
      expect(tracker.runs, isEmpty);
      expect(tracker.passages, hasLength(before));
      expect(find.text('ANLIK HIZ'), findsOneWidget);
      _driveInto(c, from: 0.3, fraction: 0.32, kmh: 100);
      await tester.pump();
      expect(tracker.visibleRuns, isEmpty, reason: 'geri alınan koridor hemen yeniden başlamamalı');
      await tester.pump(const Duration(seconds: 5)); // bildirim çubuğu kapansın
      await tester.pumpAndSettle();

      // Yaklaşma: girişe 1,2 km kala, koridor yönünde giderken geri sayım.
      final far = official.firstWhere((o) => o.id != c.id && o.lengthM > 50000);
      tracker.feed(_before(far, 9000));
      await tester.pump();
      expect(find.text('YOLUNDAKİ KORİDORLAR'), findsOneWidget);
      expect(find.text(far.name), findsOneWidget);
      await shot('1b-yoldaki');
      tracker.feed(_before(far, 1200));
      await tester.pump();
      expect(find.text('KORİDORA YAKLAŞIYORSUN'), findsOneWidget);
      expect(find.text('sonra ölçüm başlıyor'), findsOneWidget);
      await shot('1c-yaklasma');

      // Çıkış özeti: yeni geçiş eklenince görünür, kendiliğinden kapanır.
      final start = DateTime.now().subtract(const Duration(minutes: 36, seconds: 10));
      tracker.passages.insert(
          0,
          Passage(
            corridorId: c.id,
            corridorName: c.name,
            startedAt: start,
            endedAt: start.add(Duration(seconds: (c.lengthM / (106 / 3.6)).round())),
            distanceM: c.lengthM,
            limitKmh: 110,
            maxSpeedKmh: 121,
          ));
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      tracker.notifyListeners();
      await tester.pump();
      expect(find.text('KORİDOR BİTTİ'), findsOneWidget);
      expect(find.text('km/s · limitin 4 altında'), findsOneWidget);
      expect(find.text('Geçmişe kaydedildi'), findsOneWidget);
      await shot('4b-cikis');
      await tester.pump(DriveScreen.exitFor + const Duration(seconds: 1));
      expect(find.text('KORİDOR BİTTİ'), findsNothing);
      tracker.passages.removeAt(0);

      await tester.tap(find.text('Koridorlar'));
      await tester.pumpAndSettle();
      expect(find.text('Haritada gör'), findsOneWidget);
      expect(find.text('Senin eklediğin'), findsNothing); // listenin sonunda, henüz çizilmedi
      await shot('5-koridorlar');

      await tester.tap(find.text('Senin'));
      await tester.pumpAndSettle();
      expect(find.text('Siirt–Kurtalan'), findsOneWidget);
      expect(find.text('Senin eklediğin'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'ankara');
      await tester.pumpAndSettle();
      expect(find.text('Bu aramaya uyan koridor yok.'), findsOneWidget);
      await shot('6-koridorlar-bos');

      await tester.tap(find.text('Geçmiş'));
      await tester.pumpAndSettle();
      expect(find.text('geçiş limitin altında'), findsOneWidget);
      expect(find.text('Limit üstü'), findsOneWidget);
      await shot('7-gecmis');

      tracker.runs.clear();
      tracker.running = false;
    });
  }
}
