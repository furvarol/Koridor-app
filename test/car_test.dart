// Araca bağlanınca başlama: konum paketi taklit edilir.
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:koridor/car.dart';
import 'package:koridor/storage.dart';
import 'package:koridor/tracker.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _Geo extends GeolocatorPlatform with MockPlatformInterfaceMixin {
  LocationPermission permission = LocationPermission.always;
  int listens = 0;
  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    listens++;
    return const Stream.empty();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final tmp = Directory.systemTemp.createTempSync('koridor');
  final calls = <String>[];
  late _Geo geo;
  m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
  m.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (c) async => 1);
  m.setMockMethodCallHandler(const MethodChannel('koridor/car'), (c) async {
    calls.add(c.method);
    return c.method == 'takePending' ? false : null;
  });
  setUp(() {
    calls.clear();
    GeolocatorPlatform.instance = geo = _Geo();
  });

  test('bağlanınca bir kez başlar ve "açık bırakıldı" diye kaydedilmez', () async {
    await Storage.saveSettings({});
    final t = Tracker();
    await Future.wait([Car.connected(t), Car.connected(t)]);
    expect(t.running, isTrue);
    expect(t.startedByCar, isTrue);
    expect(geo.listens, 1);
    expect((await Storage.loadSettings())['running'], isNull);
  });

  test('konum izni yoksa dokunup başlatma bildirimine düşer', () async {
    geo.permission = LocationPermission.denied;
    final t = Tracker();
    await Car.connected(t);
    expect(t.running, isFalse);
    expect(calls, contains('startFailed'));
  });

  test('kısa kopmada sürer, araçtan inince durur', () {
    fakeAsync((a) {
      final t = Tracker()
        ..running = true
        ..startedByCar = true;
      Car.disconnected(t);
      a.elapse(const Duration(minutes: 1));
      Car.connected(t);
      a.elapse(const Duration(minutes: 5));
      expect(t.running, isTrue);
      Car.disconnected(t);
      a.elapse(const Duration(minutes: 3));
      expect(t.running, isFalse);
    });
  });

  test('elle başlatılmış takibe karışmaz', () {
    fakeAsync((a) {
      final t = Tracker()..running = true;
      Car.connected(t);
      a.flushMicrotasks();
      Car.disconnected(t);
      a.elapse(const Duration(hours: 1));
      expect(t.running, isTrue);
    });
  });
}
