// Yeni arayüz: arama/süzgeç yardımcıları ve ekranların küçük ve büyük
// telefonda taşma olmadan çizildiğinin denetimi.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:koridor/main.dart';
import 'package:koridor/models.dart';
import 'package:koridor/screens/corridors_screen.dart';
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

/// Koridor izinin ilk [fraction] kadarını [kmh] hızla, şu anda bitecek
/// şekilde sürer.
void _driveInto(Corridor c, {required double fraction, required double kmh}) {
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
  final use = pts.sublist(0, (pts.length * fraction).round());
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
        expect(find.text('ORTALAMA'), findsOneWidget);
        expect(find.text('SONA KADAR EN FAZLA'), findsOneWidget);
        expect(find.text(status), findsOneWidget);
        await shot(label);
      }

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
