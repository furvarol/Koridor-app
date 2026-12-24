import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';

import 'models.dart';
import 'storage.dart';

enum TrackerMode { idle, inCorridor, recording }

/// Konumu sürekli dinler; koridor girişini otomatik yakalar, ortalama hızı
/// hesaplar, gerekirse sesli uyarır ve çıkışta geçişi kaydeder.
class Tracker extends ChangeNotifier {
  // --- Ayarlar ---
  static const double triggerRadiusM = 80; // giriş/çıkış yakalama yarıçapı
  static const double maxBearingDiff = 35; // yön toleransı (derece)
  static const double maxAccuracyM = 40; // daha kötü GPS noktaları atlanır
  static const double minSpeedForHeading = 3; // m/s, yön güvenilirliği için
  static const Duration retriggerCooldown = Duration(minutes: 3);
  // Giriş, başlangıç noktasının yanı sıra izin ilk bu kadar metresinde de
  // (o noktadaki yol yönüyle) yakalanır. Resmi verideki kaymış girişler için.
  static const double entryWindowM = 1500;
  // Takip yeni başladıysa ya da konum bir süre kesildiyse (tünel, uygulamanın
  // uykuya alınması) giriş kaçırılmış olabilir. Bundan sonraki bu kadar metre
  // içinde koridora ortasından da girilir; ölçüm o noktadan başlar.
  static const double lateJoinWindowM = 1500;
  static const double lateJoinMinLeftM = 1500; // kalan yol azsa ortadan girme
  static const Duration gapTime = Duration(seconds: 20);
  static const double gapDistanceM = 300;
  static const double maxPlausibleMs = 70; // bundan hızlı "sıçramalar" GPS hatası
  // Aday (henüz onaylanmamış) koridor: izden bu kadar uzakta bu kadar yol
  // gidilirse sessizce bırakılır.
  static const double candidateOffM = 150;
  static const double candidateOffRunM = 150;
  // Onaylı koridor: izden bu kadar uzakta bu kadar yol gidilirse bırakılır.
  // Yeni yapılan yollar resmi izden yer yer 1 km'den fazla ayrılabildiği için
  // epey yol gidildikten sonra daha geniş pay tanınır.
  static const double offTrackM = 250;
  static const double offTrackFarM = 3000;
  // Onaylı koridor izinden bu kadar yol boyunca ayrı kalırsa ekrandan ve sesli
  // uyarılardan çekilir; ize dönülürse kaldığı yerden sürer.
  static const double hideAfterM = 1000;
  static const double farAfterM = 3000;
  static const double offTrackRunM = 400;
  // İz üzerinde ters yönde bu kadar yol gidilirse koridor bırakılır
  // (kavşak ilmekleri ve dönüş cepleri bundan kısadır).
  static const double wrongDirRunM = 700;
  // Aday koridor, iz üzerinde doğru yönde bu kadar gidilince onaylanır
  // (anons ve ekran ondan sonra; ortalama yine giriş anından hesaplanır).
  static const double confirmM = 200;
  static const double lateConfirmM = 400;
  // Dururken GPS'in oynaması yol sayılmaz.
  static const double standstillMs = 1;
  static const double standstillM = 15;
  // Çıkışa en az bu kadar yaklaşıp uzaklaşılırsa koridor bitmiş sayılır.
  static const double endPassM = 300;
  // Koridor sonuna bu mesafeler kala sesli uyarı (m). Yolda bitiş tabelası
  // olmadığı için sürücü bitişi bunlardan anlar.
  static const List<double> endWarningsM = [5000, 1000, 500];

  final FlutterTts _tts = FlutterTts();
  StreamSubscription<Position>? _sub;

  List<Corridor> corridors = [];
  List<Passage> passages = [];

  bool _recording = false;
  Position? lastPos;
  Position? _lastGood; // son kullanılabilir (yeterince doğru) konum
  Position? _headPos; // yönün iki konumdan hesaplanmasında kullanılan ilk nokta
  double _sinceBlindM = 0; // takip başladığından / son kesintiden beri gidilen yol
  double? heading; // derece
  String status = 'Hazır';
  bool running = false;
  bool startedByCar = false;
  bool _resume = false;
  bool voiceOn = true; // sesli uyarılar açık mı

  /// İzlenen koridorlar: onaylanmış olanlar ve henüz sessiz adaylar.
  final List<CorridorRun> runs = [];

  /// Onaylanmış (ekranda gösterilen, uyarı veren) koridorlar.
  List<CorridorRun> get confirmedRuns => runs.where((r) => r.confirmed).toList();

  /// Onaylı olup güzergâhından ayrılmamış koridorlar.
  List<CorridorRun> get visibleRuns =>
      runs.where((r) => r.confirmed && r.awayM < hideAfterM).toList();
  DateTime? _lastWarning;
  final Map<String, DateTime> _lastFinished = {};
  final Map<String, TrackGeo> _geo = {};

  // Kayıt modu durumu
  Position? _recStart;
  double? _recBearing;
  DateTime? _recStartedAt;
  Position? _recEnd; // "Bitiş"e basıldığı an (çıkış tabelası)
  double _recLenM = 0;
  final List<List<double>> _recTrack = [];

  TrackerMode get mode => _recording
      ? TrackerMode.recording
      : visibleRuns.isNotEmpty
          ? TrackerMode.inCorridor
          : TrackerMode.idle;

  /// Ekranda gösterilen koridor: kalan yolda izin verilen hızı en düşük olan.
  CorridorRun? get primary {
    final list = visibleRuns;
    if (list.isEmpty) return null;
    final now = DateTime.now();
    final sorted = list
      ..sort((a, b) {
        final c = a.allowedKmh(now).compareTo(b.allowedKmh(now));
        return c != 0 ? c : a.remainingM.compareTo(b.remainingM);
      });
    return sorted.first;
  }

  /// Ekrandaki koridor dışındaki paralel koridorlar.
  List<CorridorRun> get others {
    final p = primary;
    return visibleRuns.where((r) => !identical(r, p)).toList();
  }

  // --- Türetilmiş değerler (ekrandaki koridor için) ---
  Corridor? get active => primary?.corridor;
  Duration get elapsed => primary?.elapsed(DateTime.now()) ?? Duration.zero;
  double get avgKmh => primary?.avgKmh(DateTime.now()) ?? 0;
  double get currentKmh => (lastPos?.speed ?? 0) * 3.6;
  double get distanceM => primary?.distanceM ?? 0;
  double get remainingM => primary?.remainingM ?? 0;
  double get allowedKmh => primary?.allowedKmh(DateTime.now()) ?? 0;
  double get progress => primary?.progress ?? 0;

  Future<void> init() async {
    corridors = await Storage.loadCorridors();
    passages = await Storage.loadPassages();
    final settings = await Storage.loadSettings();
    voiceOn = settings['voiceOn'] as bool? ?? true;
    _resume = settings['running'] == true;
    await _tts.setLanguage('tr-TR');
    await _tts.setSpeechRate(0.5);
    notifyListeners();
  }

  // ---------------- Konum akışı ----------------

  /// [byCar]: araca bağlanınca ekransız başlatıldı. O durumda uygulamayı
  /// CarService ayakta tutar, konum paketinin bildirimi açılmaz.
  Future<String?> start({bool byCar = false}) async {
    if (running) return null;
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied && !byCar) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return 'Konum izni verilmedi.';
    }
    if (!await Geolocator.isLocationServiceEnabled()) {
      return 'Konum servisi kapalı.';
    }
    final settings = AndroidSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 3,
      intervalDuration: Duration(seconds: 1),
      foregroundNotificationConfig: byCar ? null : ForegroundNotificationConfig(
        notificationTitle: 'Koridor aktif',
        notificationText: 'Ortalama hız koridorları izleniyor',
        enableWakeLock: true,
        notificationIcon: AndroidResource(name: 'ic_launcher', defType: 'mipmap'),
      ),
    );
    _resetSession();
    _sub = Geolocator.getPositionStream(locationSettings: settings)
        .listen(_onPosition, onError: (e) {
      status = 'Konum hatası: $e';
      notifyListeners();
    });
    running = true;
    startedByCar = byCar;
    status = 'Koridor bekleniyor';
    notifyListeners();
    if (!byCar) await _saveSetting('running', true);
    return null;
  }

  /// Takip, uygulama en son kapandığında açıktıysa kendiliğinden yeniden başlar
  /// ("Durdur"a basılmadıkça). İzin istemez; izin yoksa sessizce vazgeçer.
  Future<bool> resumeIfNeeded() async {
    if (running || !_resume) return false;
    final perm = await Geolocator.checkPermission();
    if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) return false;
    return await start() == null;
  }

  void _resetSession() {
    lastPos = null;
    _lastGood = null;
    _headPos = null;
    heading = null;
    _sinceBlindM = 0;
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    running = false;
    startedByCar = false;
    // Bekleme süresi konmaz: koridor içinde durdurup yeniden başlatan sürücü
    // ölçüme hemen devam edebilmeli.
    runs.clear();
    _lastFinished.clear();
    status = 'Durduruldu';
    notifyListeners();
    await _saveSetting('running', false);
  }

  /// Testler için: konum akışı yerine elle konum verir.
  @visibleForTesting
  void feed(Position p) => _onPosition(p);

  void _onPosition(Position p) {
    final usable = p.accuracy <= maxAccuracyM;
    if (usable) {
      _updateHeading(p);
      final prev = _lastGood;
      final still = _standing(p);
      final step = still ? 0.0 : _step(p);
      // Önce süren koridorlar (çıkış), sonra yeni girişler: arka arkaya
      // koridorlarda çıkış noktası bir sonrakinin girişi olabilir.
      final confirmedNow = <CorridorRun>[];
      for (final r in List.of(runs)) {
        _advance(r, p, prev, step, confirmedNow);
      }
      _checkEntry(p, confirmedNow);
      _announce(confirmedNow);
      for (final r in visibleRuns) {
        if (!confirmedNow.contains(r)) _maybeWarnEnd(r, p.timestamp);
      }
      if (_recording && _recEnd == null && lastPos != null) {
        final prev = _recTrack.last;
        _recLenM += Geolocator.distanceBetween(prev[0], prev[1], p.latitude, p.longitude);
        _recTrack.add([p.latitude, p.longitude]);
      }
      final pr = primary;
      if (pr != null) _maybeWarn(pr);
      // Dururken başvuru noktası sabit kalır; ağır ilerleme böylece kaybolmaz.
      if (!still) _lastGood = p;
    }
    lastPos = p;
    notifyListeners();
  }

  /// Yön: hızlıyken GPS başlığı; yavaşken ya da telefon başlık vermiyorsa
  /// (geolocator bu durumda 0 bildirir) önceki noktadan hesaplanır.
  void _updateHeading(Position p) {
    final h = _headPos;
    final moved = h == null
        ? 0.0
        : Geolocator.distanceBetween(h.latitude, h.longitude, p.latitude, p.longitude);
    if (p.speed >= minSpeedForHeading && p.heading > 0) {
      heading = p.heading % 360;
      _headPos = p;
    } else if (h == null) {
      _headPos = p;
    } else if (moved > 10) {
      heading = Geolocator.bearingBetween(h.latitude, h.longitude, p.latitude, p.longitude) % 360;
      _headPos = p;
    }
  }

  bool _standing(Position p) {
    final l = _lastGood;
    return l != null &&
        p.speed < standstillMs &&
        Geolocator.distanceBetween(l.latitude, l.longitude, p.latitude, p.longitude) < standstillM;
  }

  /// Önceki konumdan bu yana gidilen yol (m). GPS sıçraması 0 sayılır; konum
  /// uzun süre kesildiyse girişler kaçırılmış olabileceği işaretlenir.
  double _step(Position p) {
    final l = _lastGood;
    if (l == null) return 0;
    final step = Geolocator.distanceBetween(l.latitude, l.longitude, p.latitude, p.longitude);
    final dt = p.timestamp.difference(l.timestamp);
    if (step > gapDistanceM && dt >= gapTime) {
      _sinceBlindM = 0; // kesintide alınan yol pencereden düşülmez
    } else {
      _sinceBlindM += step;
    }
    final s = dt.inMilliseconds / 1000.0;
    if (step > gapDistanceM && (s <= 0 || step / s > maxPlausibleMs)) return 0;
    return step;
  }

  // ---------------- Otomatik tetikleme ----------------

  TrackGeo _geoOf(Corridor c) => _geo.putIfAbsent(c.id, () => TrackGeo(c));

  void _checkEntry(Position p, List<CorridorRun> confirmedNow) {
    final h = heading;
    if (h == null) return;
    for (final c in corridors) {
      final g = _geoOf(c);
      // Ön eleme: tüm Türkiye yüklüyken her konumda yüzlerce koridorun izini
      // taramamak için, izinin kutusu dışında kalan koridorlara hiç bakma.
      if (!g.near(p.latitude, p.longitude)) continue;
      if (runs.any((r) => r.corridor.id == c.id)) continue;
      final last = _lastFinished[c.id];
      if (last != null && p.timestamp.difference(last).abs() < retriggerCooldown) continue;
      final hit = _entry(c, g, p, h);
      if (hit == null) continue;
      final (offset, late) = hit;
      final r = CorridorRun(c, p.timestamp, offset, g, late: late);
      r.joinToEndM = Geolocator.distanceBetween(p.latitude, p.longitude, c.endLat, c.endLng);
      runs.add(r);
      // İzi olmayan (eski) koridorlar doğrulanamaz; hemen onaylanır.
      if (g.n < 2) {
        r.confirmed = true;
        confirmedNow.add(r);
      }
    }
  }

  void _announce(List<CorridorRun> entered) {
    if (entered.isEmpty) return;
    _lastWarning = null;
    final all = visibleRuns;
    status = all.length == 1 ? '${all.first.corridor.name} koridorundasın' : '${all.length} koridor izleniyor';
    final first = entered.first;
    final limit = first.corridor.limitKmh;
    _speak(entered.length > 1
        ? '${entered.length} koridora girdin. Limit $limit.'
        : first.late
            ? '${first.corridor.name} koridorunun içindesin. Ölçüm buradan başladı. Limit $limit.'
            : '${first.corridor.name} koridoruna girdin. Limit $limit.');
  }

  /// Bu konumda koridora girilmişse (iz üzerindeki konum (m), ortadan mı), değilse null.
  (double, bool)? _entry(Corridor c, TrackGeo g, Position p, double h) {
    final d0 = Geolocator.distanceBetween(p.latitude, p.longitude, c.startLat, c.startLng);
    if (!g.trimmed && d0 <= triggerRadiusM && bearingDiff(h, c.startBearing) <= maxBearingDiff) {
      return (0, false);
    }
    if (g.n < 2) return null;
    final late = _sinceBlindM <= lateJoinWindowM;
    final along = g.join(p.latitude, p.longitude, h,
        radius: triggerRadiusM, maxDiff: maxBearingDiff, maxAlong: late ? null : g.entryWindowM);
    if (along == null) return null;
    if (along <= g.entryWindowM) return (along, false);
    return g.total - along >= lateJoinMinLeftM ? (along, true) : null;
  }

  void _advance(CorridorRun r, Position p, Position? prev, double step,
      List<CorridorRun> confirmedNow) {
    final c = r.corridor;
    r.distanceM += step;
    final kmh = p.speed * 3.6;
    if (kmh > r.maxSpeedKmh) r.maxSpeedKmh = kmh;
    final dEnd = Geolocator.distanceBetween(p.latitude, p.longitude, c.endLat, c.endLng);

    if (r.geo.n < 2) {
      if (dEnd <= triggerRadiusM && r.distanceM > r.lengthM * 0.5) {
        _finish(r, p.timestamp, r.distanceM);
        return;
      }
    } else {
      final at = r.geo.locate(p.latitude, p.longitude, heading, expected: r.alongM + step);
      final onTrack = at.distance <= candidateOffM;
      if (step > gapDistanceM && prev != null) {
        if (_finishInGap(r, p, prev, step, dEnd, at)) return;
        // Kesintide kuş uçuşu yerine iz boyunca gidilen yolu say.
        final d = at.along - r.alongM;
        if (onTrack && r.onTrack && d > step && d < step * 2) r.distanceM += d - step;
      }
      if (onTrack && at.sameDir) r.alongM = at.along;
      r.onTrack = onTrack;
      r.awayM = at.distance > offTrackM ? r.awayM + step : 0;

      // Çıkış: bitiş noktasına en yakın an kaydedilir. Bitişe varılınca ya da
      // yanından geçilip uzaklaşılınca koridor o anki değerlerle biter.
      final nearEnd = r.geo.total - r.alongM <= max(endPassM, r.geo.total * 0.1);
      if (r.confirmed && r.distanceM > r.joinToEndM * 0.5 && (nearEnd || !onTrack)) {
        if (dEnd <= endPassM && dEnd < r.bestEndM) {
          r.bestEndM = dEnd;
          r.bestEndAt = p.timestamp;
          r.bestEndDistanceM = r.distanceM;
        }
        if (dEnd <= triggerRadiusM && at.sameDir) {
          _finish(r, p.timestamp, r.distanceM);
          return;
        }
        if (r.bestEndAt != null && dEnd > r.bestEndM + 100) {
          _finish(r, r.bestEndAt!, r.bestEndDistanceM);
          return;
        }
      }

      // İzden uzaklaşma ya da ters yönde gitme: yanlış aday veya yoldan çıkış.
      final limit = !r.confirmed
          ? candidateOffM
          : r.offsetM + r.distanceM >= farAfterM
              ? offTrackFarM
              : offTrackM;
      r.offRunM = at.distance > limit ? r.offRunM + step : 0;
      r.wrongRunM = onTrack && !at.sameDir ? r.wrongRunM + step : 0;
      if (r.offRunM >= (r.confirmed ? offTrackRunM : candidateOffRunM) ||
          r.wrongRunM >= wrongDirRunM) {
        _drop(r, 'Koridor güzergâhından çıkıldı');
        return;
      }
      if (!r.confirmed && at.distance <= triggerRadiusM && at.sameDir) {
        // Çok kısa koridorlarda onay için yolun yarısı yeter.
        final need = r.late ? lateConfirmM : min(confirmM, r.lengthM * 0.5);
        // Yalnızca gidilen yol değil, iz üzerindeki ilerleme de yetmeli.
        if (r.distanceM >= need && r.alongM - r.offsetM >= need * 0.8) {
          r.confirmed = true;
          confirmedNow.add(r);
        }
      }
    }
    // Koridordan çıkılmış görünüyor (uzunluğun 2 katı gidildi): iptal
    if (r.distanceM > r.lengthM * 2 + 2000) {
      _drop(r, 'Koridor çıkışı bulunamadı, iptal edildi');
    }
  }

  /// Çıkış, konumun kesildiği sırada (tünel vb.) geçildiyse koridoru, bitişe
  /// varış anını kesinti boyunca sabit hız varsayarak bitirir.
  bool _finishInGap(
      CorridorRun r, Position p, Position prev, double step, double dEnd, TrackPoint at) {
    if (!r.onTrack || r.distanceM - step < 0) return false;
    final left = r.geo.total - r.alongM;
    // Hâlâ koridorun içindeyiz.
    if (at.distance <= candidateOffM && at.sameDir && r.geo.total - at.along > triggerRadiusM) {
      return false;
    }
    final toEnd = Geolocator.distanceBetween(
        prev.latitude, prev.longitude, r.corridor.endLat, r.corridor.endLng);
    // Çıkış, kesintinin iki ucu arasında kabaca yol üstünde olmalı.
    if (toEnd + dEnd > step * 1.3 + 200 || left > step * 2 + 300) return false;
    final ms = p.timestamp.difference(prev.timestamp).inMilliseconds;
    final f = left / max(1, left + dEnd);
    _finish(r, prev.timestamp.add(Duration(milliseconds: (ms * f).round())),
        r.distanceM - step + left);
    return true;
  }

  /// Sona 5 km / 1 km / 500 m kala bir kez anons. Onaylandığında zaten
  /// geride kalmış eşikler sessizce atlanır.
  void _maybeWarnEnd(CorridorRun r, DateTime now) {
    final rem = r.remainingM;
    for (final t in endWarningsM) {
      if (r.endWarned.contains(t)) continue;
      if (rem > t) continue;
      r.endWarned.add(t);
      // Eşiğin hemen altında değilsek (ör. koridor kısa ya da geç onaylandı) sessiz geç.
      if (rem < t - 300) continue;
      final dist = t >= 1000 ? '${(t / 1000).round()} kilometre' : '${t.round()} metre';
      final avg = r.avgKmh(now).round();
      _speak('${r.corridor.endName} bitişine $dist kaldı. Ortalama $avg.');
      _lastWarning = DateTime.now();
      break;
    }
  }

  void _maybeWarn(CorridorRun r) {
    final now = DateTime.now();
    if (_lastWarning != null && now.difference(_lastWarning!) < const Duration(seconds: 20)) {
      return;
    }
    if (r.elapsed(now) < const Duration(seconds: 15)) return;
    final avg = r.avgKmh(now);
    final limit = r.corridor.limitKmh;
    if (avg > limit) {
      _lastWarning = now;
      final a = r.allowedKmh(now).round();
      _speak(a <= 0
          ? 'Dikkat, ortalama ${avg.round()}. Limit aşıldı, yavaşla.'
          : 'Dikkat, ortalama ${avg.round()}. En fazla $a ile git.');
    } else if (avg > limit - 3) {
      _lastWarning = now;
      _speak('Ortalama limite yaklaştı, ${avg.round()}.');
    }
  }

  void _finish(CorridorRun r, DateTime endedAt, double distanceM) {
    final c = r.corridor;
    final pas = Passage(
      corridorId: c.id,
      corridorName: c.name,
      startedAt: r.startedAt,
      endedAt: endedAt,
      distanceM: distanceM,
      limitKmh: c.limitKmh,
      maxSpeedKmh: r.maxSpeedKmh,
      partial: r.late,
    );
    passages.insert(0, pas);
    Storage.savePassages(passages);
    runs.remove(r);
    _lastFinished[c.id] = endedAt;
    _speak(pas.withinLimit
        ? '${c.name} bitti. Ortalama ${pas.avgKmh.round()}, limitin altında.'
        : '${c.name} bitti. Ortalama ${pas.avgKmh.round()}, limit aşıldı.');
    status = 'Son geçiş: ${c.name} — ort. ${pas.avgKmh.round()} km/s';
  }

  /// Sürücü "yanlış algılama" dedi (karşı şerit, yan yol): ölçüm kayıt
  /// bırakmadan düşer ve aynı koridor bir süre yeniden başlamaz.
  void dismissRun(CorridorRun r) {
    if (!runs.remove(r)) return;
    _lastFinished[r.corridor.id] = lastPos?.timestamp ?? DateTime.now();
    if (visibleRuns.isEmpty) status = 'Koridor bekleniyor';
    notifyListeners();
  }

  void _drop(CorridorRun r, String why) {
    runs.remove(r);
    if (!r.confirmed) return; // sessiz aday: iz bırakmadan düşer
    // Bekleme süresi yok: yanlış yöne sapıp dönen sürücü aynı girişten
    // geçince ölçüm yeniden başlamalı.
    if (confirmedRuns.isEmpty) status = why;
  }

  // ---------------- Koridor kaydı (sürerken) ----------------

  String? beginRecording() {
    if (lastPos == null) return 'Henüz konum alınamadı.';
    if (heading == null) return 'Yön belirlenemedi; biraz ilerleyip tekrar dene.';
    if (_recording) return 'Zaten kayıt yapılıyor.';
    // Koridor içindeyken de kayıt yapılabilir (resmi koridorla karşılaştırmak için).
    _recording = true;
    _recStart = lastPos;
    _recBearing = heading;
    _recStartedAt = lastPos!.timestamp;
    _recLenM = 0;
    _recTrack
      ..clear()
      ..add([lastPos!.latitude, lastPos!.longitude]);
    status = 'Koridor kaydediliyor…';
    _speak('Koridor başlangıcı kaydedildi.');
    notifyListeners();
    return null;
  }

  /// "Bitiş"e basıldı: çıkış tabelasının konumunu sabitler, izi dondurur.
  void markRecordingEnd() {
    if (_recording && lastPos != null) _recEnd ??= lastPos;
    notifyListeners();
  }

  /// "Bitiş" diyaloğundan vazgeçildi: kayıt sürer.
  void resumeRecording() {
    _recEnd = null;
    notifyListeners();
  }

  // ---------------- Resmi koridor doğrulama ----------------

  static const double verifyToleranceM = 200; // tabela ile resmi nokta arası
  static const double verifyMatchMaxM = 2000; // eşleşme için en fazla uzaklık

  /// Tabelalar resmi uç noktalardan uzak olsa da resmi izin üzerindeyse
  /// (bu kadar metre içinde) koridor yine eşleşir ve düzeltilebilir.
  static const double onTrackM = 250;

  /// Kaydedilen giriş/çıkış tabelalarına en uygun resmi koridoru bulur.
  /// Önce uç noktalara yakınlık, yoksa iki tabelanın da resmi izin üzerinde
  /// (doğru sırada) olması aranır.
  VerifyMatch? findOfficialMatch() {
    final s = _recStart;
    final e = _recEnd ?? lastPos;
    if (!_recording || s == null || e == null) return null;
    final recBearing =
        Geolocator.bearingBetween(s.latitude, s.longitude, e.latitude, e.longitude) % 360;
    VerifyMatch? best;
    double bestScore = double.infinity;
    for (final c in corridors.where((c) => c.isOfficial)) {
      final dS = Geolocator.distanceBetween(s.latitude, s.longitude, c.startLat, c.startLng);
      final dE = Geolocator.distanceBetween(e.latitude, e.longitude, c.endLat, c.endLng);
      double? score;
      if (dS <= verifyMatchMaxM && dE <= verifyMatchMaxM) {
        final cb = Geolocator.bearingBetween(c.startLat, c.startLng, c.endLat, c.endLng) % 360;
        if (bearingDiff(recBearing, cb) <= 45) score = dS + dE;
      }
      if (score == null) {
        final g = _geoOf(c);
        if (g.n >= 2) {
          final (tS, iS) = g.nearest(s.latitude, s.longitude);
          final (tE, iE) = g.nearest(e.latitude, e.longitude);
          if (tS <= onTrackM && tE <= onTrackM && g.along[iE] - g.along[iS] >= 500) {
            // Uç noktalara yakın eşleşmeler her zaman önce gelsin.
            score = 2 * verifyMatchMaxM + tS + tE;
          }
        }
      }
      if (score != null && score < bestScore) {
        bestScore = score;
        best = VerifyMatch(c, dS, dE, recordingLengthM, [s.latitude, s.longitude],
            [e.latitude, e.longitude]);
      }
    }
    return best;
  }

  /// Resmi koridorun giriş/çıkışını ve izini sürücünün işaretlediği tabelalara
  /// ve sürülen yola göre değiştirir; kaydı bitirir. Geri almak için
  /// Koridorlar ekranında "Resmi haline döndür".
  Future<void> applyCorrection(VerifyMatch m) async {
    await applyVerification(m);
    final c = m.corridor;
    final track = _thin(_recTrack.isNotEmpty ? _recTrack : [m.signStart, m.signEnd], 50);
    if (track.isEmpty || track.first[0] != m.signStart[0] || track.first[1] != m.signStart[1]) {
      track.insert(0, List.of(m.signStart));
    }
    final last = track.last;
    if (last[0] != m.signEnd[0] || last[1] != m.signEnd[1]) track.add(List.of(m.signEnd));
    double len = 0;
    for (var i = 1; i < track.length; i++) {
      len += Geolocator.distanceBetween(track[i - 1][0], track[i - 1][1], track[i][0], track[i][1]);
    }
    c.startLat = m.signStart[0];
    c.startLng = m.signStart[1];
    c.endLat = m.signEnd[0];
    c.endLng = m.signEnd[1];
    c.track = track;
    c.lengthM = len;
    c.startBearing = _startBearingOf(track, c.startLat, c.startLng, c.startBearing);
    c.corrected = true;
    _geo.remove(c.id);
    _lastFinished[c.id] = DateTime.now();
    runs.removeWhere((r) => r.corridor.id == c.id);
    await Storage.saveCorridors(corridors);
    _recording = false;
    _recEnd = null;
    status = '${c.name}: tabelalara göre düzeltildi (${(len / 1000).toStringAsFixed(1)} km)';
    _speak('Koridor tabelalara göre düzeltildi.');
    notifyListeners();
  }

  /// Resmi veriyle değiştirir (düzeltmeyi ve doğrulamayı geri alır).
  Future<void> restoreOfficial(Corridor original) async {
    final i = corridors.indexWhere((c) => c.id == original.id);
    if (i < 0) return;
    corridors[i] = original;
    _geo.remove(original.id);
    runs.removeWhere((r) => r.corridor.id == original.id);
    await Storage.saveCorridors(corridors);
    notifyListeners();
  }

  /// İzi en az [stepM] aralıklı noktalara seyreltir (ilk ve son nokta kalır).
  static List<List<double>> _thin(List<List<double>> t, double stepM) {
    if (t.length < 3) return t.map((p) => List<double>.of(p)).toList();
    final out = [List<double>.of(t.first)];
    for (var i = 1; i < t.length - 1; i++) {
      final a = out.last;
      if (Geolocator.distanceBetween(a[0], a[1], t[i][0], t[i][1]) >= stepM) {
        out.add(List<double>.of(t[i]));
      }
    }
    out.add(List<double>.of(t.last));
    return out;
  }

  /// Doğrulama sonucunu resmi koridora işler. [finish] ise kaydı da bitirir
  /// (elle kayıt ayrı koridor olarak saklanmaz).
  Future<void> applyVerification(VerifyMatch m, {bool finish = false}) async {
    final c = m.corridor;
    c.verify = m.ok ? 'ok' : 'fail';
    c.verifyStartM = m.startDiffM;
    c.verifyEndM = m.endDiffM;
    c.verifyLenM = m.recordedLenM;
    c.verifiedAt = DateTime.now().toIso8601String();
    c.signStart = m.signStart;
    c.signEnd = m.signEnd;
    await Storage.saveCorridors(corridors);
    if (finish) {
      _recording = false;
      _recEnd = null;
      status = '${c.name}: ${m.ok ? 'doğrulandı' : 'doğrulanmadı'}';
      _speak(m.ok ? 'Resmi koridor doğrulandı.' : 'Resmi koridor doğrulanmadı.');
    }
    notifyListeners();
  }

  /// Kaydı bitirir ve koridoru döndürür (isim/limit sonra ekranda sorulur).
  Corridor? endRecording(String name, int limitKmh) {
    if (!_recording || _recStart == null || lastPos == null) return null;
    final end = _recEnd ?? lastPos!;
    double len = 0;
    for (var i = 1; i < _recTrack.length; i++) {
      len += Geolocator.distanceBetween(
          _recTrack[i - 1][0], _recTrack[i - 1][1], _recTrack[i][0], _recTrack[i][1]);
    }
    final c = Corridor(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: name,
      startLat: _recStart!.latitude,
      startLng: _recStart!.longitude,
      startBearing: _recBearing!,
      endLat: end.latitude,
      endLng: end.longitude,
      limitKmh: limitKmh,
      lengthM: len,
      track: List.of(_recTrack),
    );
    // Çift yön: aynı yolun ters yönü için de koridor oluştur.
    final r = reverseOf(c, id: '${c.id}r');
    corridors.addAll([c, r]);
    Storage.saveCorridors(corridors);
    _lastFinished[c.id] = DateTime.now();
    _lastFinished[r.id] = DateTime.now();
    _recording = false;
    _recEnd = null;
    status = 'Koridor iki yönlü kaydedildi: ${(len / 1000).toStringAsFixed(1)} km';
    _speak('Koridor iki yönlü kaydedildi.');
    notifyListeners();
    return c;
  }

  void cancelRecording() {
    if (_recording) {
      _recording = false;
      _recEnd = null;
      status = 'Kayıt iptal edildi';
      notifyListeners();
    }
  }

  double get recordingLengthM => _recLenM;

  Duration get recordingElapsed => _recStartedAt == null
      ? Duration.zero
      : DateTime.now().difference(_recStartedAt!);

  /// Kayıt başladığından beri ortalama hız.
  double get recordingAvgKmh {
    final s = recordingElapsed.inMilliseconds / 1000.0;
    return s < 1 ? 0 : _recLenM / s * 3.6;
  }

  // ---------------- Ters yön ----------------

  /// Bir koridorun ters yönü: çıkış noktası giriş olur, iz ters çevrilir.
  Corridor reverseOf(Corridor c, {String? id}) {
    final track = c.track.reversed.map((p) => List<double>.of(p)).toList();
    return Corridor(
      id: id ?? '${DateTime.now().millisecondsSinceEpoch}r',
      name: reverseName(c.name),
      startLat: c.endLat,
      startLng: c.endLng,
      startBearing: _startBearingOf(track, c.endLat, c.endLng, (c.startBearing + 180) % 360),
      endLat: c.startLat,
      endLng: c.startLng,
      limitKmh: c.limitKmh,
      lengthM: c.lengthM,
      track: track,
    );
  }

  /// Var olan bir koridora ters yönünü ekler.
  Future<Corridor> addReverse(Corridor c) async {
    final r = reverseOf(c);
    corridors.add(r);
    await Storage.saveCorridors(corridors);
    notifyListeners();
    return r;
  }

  /// İzin başından ~60 m ilerideki noktaya göre giriş yönü; iz yoksa yedek değer.
  static double _startBearingOf(
      List<List<double>> track, double lat, double lng, double fallback) {
    double acc = 0;
    for (var i = 1; i < track.length; i++) {
      acc += Geolocator.distanceBetween(
          track[i - 1][0], track[i - 1][1], track[i][0], track[i][1]);
      if (acc >= 60) {
        return Geolocator.bearingBetween(lat, lng, track[i][0], track[i][1]) % 360;
      }
    }
    if (track.length > 1 && acc > 10) {
      return Geolocator.bearingBetween(lat, lng, track.last[0], track.last[1]) % 360;
    }
    return fallback;
  }

  /// "Siirt–Kurtalan" -> "Kurtalan–Siirt"; ayraç yoksa "(dönüş)" eklenir.
  static String reverseName(String name) {
    for (final sep in ['–', '—', '-']) {
      final parts = name.split(sep);
      if (parts.length == 2 && parts[0].trim().isNotEmpty && parts[1].trim().isNotEmpty) {
        return '${parts[1].trim()}$sep${parts[0].trim()}';
      }
    }
    return '$name (dönüş)';
  }

  // ---------------- Ses ----------------

  Future<void> setVoice(bool on) async {
    voiceOn = on;
    if (!on) {
      try {
        await _tts.stop();
      } catch (_) {}
    }
    notifyListeners();
    await _saveSetting('voiceOn', on);
  }

  Future<void> _saveSetting(String key, Object value) async {
    final s = await Storage.loadSettings();
    s[key] = value;
    await Storage.saveSettings(s);
  }

  // ---------------- Koridor yönetimi ----------------

  /// APK'ya gömülü resmi koridor listesini ekler; aynı kimlikli olanları atlar.
  /// Eklenen koridor sayısını döndürür.
  /// Resmi listeden yalnızca henüz olmayan koridorları ekler. Kullanıcının
  /// kendi kaydettiği koridorlara ve tabelaya göre düzelttiği resmi
  /// koridorlara dokunulmaz.
  static List<Corridor> newCorridors(List<Corridor> existing, List<Corridor> list) {
    final ids = existing.map((c) => c.id).toSet();
    return list.where((c) => ids.add(c.id)).toList();
  }

  Future<int> importCorridors(List<Corridor> list) async {
    final fresh = newCorridors(corridors, list);
    if (fresh.isEmpty) return 0;
    corridors.addAll(fresh);
    await Storage.saveCorridors(corridors);
    notifyListeners();
    return fresh.length;
  }

  /// Uygulamayla gelen resmi listeyi telefondakiyle eşitler: daha önce hiç
  /// eklenmemiş koridorlar eklenir (kullanıcının sildikleri geri gelmez),
  /// konumu ya da izi düzeltilmiş olanlar güncellenir. Kullanıcının kendi
  /// koridorlarına, tabelaya göre düzelttiklerine ve verdiği ad/limite
  /// dokunulmaz. Eklenen koridor sayısını döndürür.
  Future<int> syncOfficial(List<Corridor> list) async {
    final byId = {for (final c in list) c.id: c};
    var changed = false;
    for (final c in corridors) {
      final o = byId[c.id];
      if (o == null || !c.isOfficial || c.corrected || _sameShape(c, o)) continue;
      c
        ..startLat = o.startLat
        ..startLng = o.startLng
        ..startBearing = o.startBearing
        ..endLat = o.endLat
        ..endLng = o.endLng
        ..lengthM = o.lengthM
        ..track = o.track;
      _geo.remove(c.id);
      runs.removeWhere((r) => r.corridor.id == c.id);
      changed = true;
    }
    final seen = {...((await Storage.loadSettings())['officialSeen'] as List? ?? []).cast<String>()};
    final fresh = newCorridors(corridors, list.where((c) => !seen.contains(c.id)).toList());
    corridors.addAll(fresh);
    if (changed || fresh.isNotEmpty) {
      await Storage.saveCorridors(corridors);
      notifyListeners();
    }
    if (!seen.containsAll(byId.keys)) {
      await _saveSetting('officialSeen', {...seen, ...byId.keys}.toList());
    }
    return fresh.length;
  }

  static bool _sameShape(Corridor a, Corridor b) {
    if (a.track.length != b.track.length ||
        a.startLat != b.startLat ||
        a.startLng != b.startLng ||
        a.endLat != b.endLat ||
        a.endLng != b.endLng) {
      return false;
    }
    for (var i = 0; i < a.track.length; i++) {
      if (a.track[i][0] != b.track[i][0] || a.track[i][1] != b.track[i][1]) return false;
    }
    return true;
  }

  Future<void> updateCorridor(Corridor c) async {
    _geo.remove(c.id);
    await Storage.saveCorridors(corridors);
    notifyListeners();
  }

  Future<void> deleteCorridor(Corridor c) async {
    corridors.removeWhere((x) => x.id == c.id);
    runs.removeWhere((r) => r.corridor.id == c.id);
    _geo.remove(c.id);
    await Storage.saveCorridors(corridors);
    notifyListeners();
  }

  Future<void> clearPassages() async {
    passages.clear();
    await Storage.savePassages(passages);
    notifyListeners();
  }

  Future<void> _speak(String text) async {
    if (!voiceOn) return;
    try {
      await _tts.speak(text);
    } catch (_) {}
  }
}

/// Elle kaydedilen tabelaların bir resmi koridorla karşılaştırması.
class VerifyMatch {
  final Corridor corridor;
  final double startDiffM, endDiffM, recordedLenM;
  final List<double> signStart, signEnd;
  VerifyMatch(this.corridor, this.startDiffM, this.endDiffM, this.recordedLenM, this.signStart,
      this.signEnd);

  bool get ok =>
      startDiffM <= Tracker.verifyToleranceM && endDiffM <= Tracker.verifyToleranceM;
}

/// Süren bir koridor geçişi.
class CorridorRun {
  final Corridor corridor;
  final DateTime startedAt;
  /// Giriş izin başından değil de içinden yakalandıysa, atlanan kısım (m).
  final double offsetM;
  final TrackGeo geo;
  /// Koridora ortasından girildi: ortalama yalnızca o noktadan sonrası için.
  final bool late;
  double distanceM = 0;
  double maxSpeedKmh = 0;
  /// İz üzerindeki son konum (m) ve hâlâ izin üzerinde miyiz.
  double alongM;
  bool onTrack = true;
  double joinToEndM = 0; // girilen nokta ile çıkış arası kuş uçuşu
  double offRunM = 0;
  double awayM = 0; // izden ayrı (offTrackM'den uzakta) aralıksız gidilen yol
  double wrongRunM = 0;
  /// Çıkışa en yakın geçilen an.
  double bestEndM = double.infinity;
  DateTime? bestEndAt;
  double bestEndDistanceM = 0;
  bool confirmed = false;
  /// Anonsu yapılmış "sona X m kaldı" eşikleri.
  final Set<double> endWarned = {};

  CorridorRun(this.corridor, this.startedAt, this.offsetM, this.geo, {this.late = false})
      : alongM = offsetM;

  /// Kullanıcı uzunluğu elle değiştirdiyse iz ona göre orantılanır. Fark çok
  /// büyükse (verideki uzunluk hatalı, ör. 600 m'lik koridorda 7 m) iz esastır.
  double get _scale {
    final k = corridor.lengthM / geo.rawTotal;
    return k > 0.7 && k < 1.5 ? k : 1;
  }

  /// Bu geçişte gidilecek uzunluk.
  double get lengthM {
    if (geo.n < 2) return max(1, corridor.lengthM - offsetM);
    final full = geo.total * _scale;
    return (full - offsetM).clamp(1, double.infinity).toDouble();
  }

  Duration elapsed(DateTime now) => now.difference(startedAt);

  double avgKmh(DateTime now) {
    final s = elapsed(now).inMilliseconds / 1000.0;
    return s < 1 ? 0 : distanceM / s * 3.6;
  }

  /// Bitişe kalan yol: iz üzerindeki konumdan. İzden ayrı bir yoldaysa (ya da
  /// iz yoksa) gidilen yoldan.
  double get remainingM {
    if (geo.n < 2 || !onTrack) return (lengthM - distanceM).clamp(0, double.infinity).toDouble();
    return ((geo.total - alongM) * _scale).clamp(0, double.infinity).toDouble();
  }

  /// Bu geçişin toplam yolu: gidilen + kalan.
  double get totalM => max(1, distanceM + remainingM);

  double get progress => (distanceM / totalM).clamp(0, 1).toDouble();

  /// Kalan mesafede ortalamayı limitin altında tutmak için izin verilen azami hız.
  /// Zaten limit aşılmışsa 0, kalan yol yoksa 999.
  double allowedKmh(DateTime now) {
    final limitMs = corridor.limitKmh / 3.6;
    final remainingS = totalM / limitMs - elapsed(now).inMilliseconds / 1000.0;
    if (remainingM < 1) return 999;
    if (remainingS <= 0) return 0;
    return (remainingM / remainingS * 3.6).clamp(0, 999).toDouble();
  }
}

/// Bir konumun koridor izi üzerindeki yeri.
class TrackPoint {
  final double distance; // ize uzaklık (m)
  final double along; // iz boyunca konum (m)
  final bool sameDir; // gidiş yönü izle aynı mı (yön bilinmiyorsa true)
  const TrackPoint(this.distance, this.along, this.sameDir);
}

/// Koridor izinin önceden hesaplanmış geometrisi (iz boyunca mesafe, yerel yön).
class TrackGeo {
  final List<double> lat = [], lng = [], along = [], bearing = [];
  double _minLat = 90, _maxLat = -90, _minLng = 180, _maxLng = -180;
  /// Verideki izin (kırpılmamış) uzunluğu.
  double rawTotal = 0;
  /// Baştaki/sondaki gidiş-dönüş kolu atıldı mı.
  bool trimmed = false;
  int get n => lat.length;
  double get total => n == 0 ? 0 : along.last;

  /// Girişin yakalanabileceği kısım; kısa koridorlarda izin ilk üçte biri.
  double get entryWindowM => min(Tracker.entryWindowM, total / 3);

  TrackGeo(Corridor c) {
    if (c.track.length >= 2) {
      // Verideki iz bazen giriş/çıkışa varmadan bitiyor; uçları tamamla.
      final f = c.track.first, l = c.track.last;
      if (_fastDist(c.startLat, c.startLng, f[0], f[1]) > Tracker.triggerRadiusM) {
        _add(c.startLat, c.startLng);
      }
      for (final p in c.track) {
        _add(p[0], p[1]);
      }
      if (_fastDist(c.endLat, c.endLng, l[0], l[1]) > Tracker.triggerRadiusM) {
        _add(c.endLat, c.endLng);
      }
    } else {
      _box(c.startLat, c.startLng);
    }
    rawTotal = n == 0 ? 0 : along.last;
    if (n >= 2 && c.isOfficial && !c.corrected) _trimUturns();
    for (var i = 0; i < n - 1; i++) {
      bearing.add(Geolocator.bearingBetween(lat[i], lng[i], lat[i + 1], lng[i + 1]) % 360);
    }
  }

  /// Bakanlık verisinde giriş/çıkış noktası bazen bölünmüş yolun karşı
  /// şeridine düşüyor; iz de önce ters yöne gidip ilk dönüş yerinden geri
  /// geliyor. Koridor aslında aynı yerden ikinci (doğru yöndeki) geçişte
  /// başladığı için baştaki ve sondaki bu gidiş-dönüş kolları atılır. Yoksa
  /// karşı yöndeki sürücüye bu koridor için yanlış anons yapılır.
  void _trimUturns() {
    final limit = min(8000, rawTotal * 0.75);
    double dir(int i) =>
        Geolocator.bearingBetween(lat[i], lng[i], lat[i + 1], lng[i + 1]) % 360;
    // Aynı yerden ilkinin tersi yönde geçiş.
    bool uturn(int i, int first) => bearingDiff(dir(i), dir(first)) > 120;
    var from = 0, to = n - 1;
    for (var i = 1; i < n - 1 && along[i] <= limit; i++) {
      if (along[i] > 60 && _passes(i, 0) && uturn(i, 0)) from = i;
    }
    for (var i = n - 2; i > from && rawTotal - along[i] <= limit; i--) {
      if (rawTotal - along[i] > 60 && _passes(i - 1, n - 1) && uturn(i - 1, n - 2)) to = i;
    }
    if (from == 0 && to == n - 1 || to - from < 1) return;
    final a0 = along[from];
    for (final l in [lat, lng, along]) {
      l.removeRange(to + 1, l.length);
      l.removeRange(0, from);
    }
    for (var i = 0; i < n; i++) {
      along[i] -= a0;
    }
    trimmed = true;
  }

  /// İzin [i]. parçası [at]. noktanın yanından (karşı şerit payıyla) geçiyor mu.
  bool _passes(int i, int at) =>
      i >= 0 &&
      i < n - 1 &&
      _project(i, lat[at], lng[at], cos(lat[at] * pi / 180)).$1 <= Tracker.triggerRadiusM;

  void _add(double la, double lo) {
    final a = n == 0 ? 0.0 : along.last + _fastDist(lat.last, lng.last, la, lo);
    lat.add(la);
    lng.add(lo);
    along.add(a);
    _box(la, lo);
  }

  void _box(double la, double lo) {
    _minLat = min(_minLat, la);
    _maxLat = max(_maxLat, la);
    _minLng = min(_minLng, lo);
    _maxLng = max(_maxLng, lo);
  }

  /// Konum, izi çevreleyen kutunun içinde mi (~200 m payla).
  bool near(double la, double lo) =>
      la > _minLat - 0.002 && la < _maxLat + 0.002 && lo > _minLng - 0.003 && lo < _maxLng + 0.003;

  /// Konumun [i]. doğru parçasına uzaklığı ve o parçadaki yeri (iz boyunca m).
  (double, double) _project(int i, double la, double lo, double k) {
    final ax = (lng[i] - lo) * k, ay = lat[i] - la;
    final dx = (lng[i + 1] - lng[i]) * k, dy = lat[i + 1] - lat[i];
    final len2 = dx * dx + dy * dy;
    final t = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
    final px = ax + t * dx, py = ay + t * dy;
    return (sqrt(px * px + py * py) * 111195, along[i] + (along[i + 1] - along[i]) * t);
  }

  /// Konum izin üzerinde ve yön uygunsa iz boyunca yeri (m); [maxAlong]
  /// sonrasına bakılmaz. Noktalara değil doğru parçalarına bakılır, çünkü düz
  /// yollarda izin iki noktası arasında kilometreler olabiliyor.
  double? join(double la, double lo, double heading,
      {required double radius, required double maxDiff, double? maxAlong}) {
    final k = cos(la * pi / 180);
    double? best;
    var bestD = radius;
    for (var i = 0; i < n - 1; i++) {
      if (maxAlong != null && along[i] > maxAlong) break;
      if (bearingDiff(heading, bearing[i]) > maxDiff) continue;
      final (d, a) = _project(i, la, lo, k);
      if (maxAlong != null && a > maxAlong) continue;
      // Giriş penceresindeki bir yer, izin ilerideki daha yakın yerine tercih edilir.
      if (d <= bestD || (best == null && d <= radius)) {
        if (best != null && best <= entryWindowM && a > entryWindowM) continue;
        best = a;
        bestD = d;
      }
    }
    return best;
  }

  /// Konumun iz üzerindeki yeri. İz kendi üzerinden geri dönebildiği için
  /// (gidiş-dönüş kolları, kavşak ilmekleri) yakınlığın yanında gidiş yönü ve
  /// beklenen yer ([expected], iz boyunca m) de hesaba katılır.
  TrackPoint locate(double la, double lo, double? heading, {double? expected}) {
    final k = cos(la * pi / 180);
    var best = double.infinity;
    var at = const TrackPoint(double.infinity, 0, false);
    for (var i = 0; i < n - 1; i++) {
      final (d, a) = _project(i, la, lo, k);
      if (d >= best) continue;
      final same = heading == null || bearingDiff(heading, bearing[i]) <= 90;
      var cost = d + (same ? 0 : 100);
      if (expected != null) cost += min(60, (a - expected).abs() * 0.05);
      if (cost < best) {
        best = cost;
        at = TrackPoint(d, a, same);
      }
    }
    return at;
  }

  /// İze en yakın uzaklık (m) ve o doğru parçasının başındaki nokta.
  (double, int) nearest(double la, double lo) {
    final k = cos(la * pi / 180);
    var best = double.infinity;
    var bi = 0;
    for (var i = 0; i < n - 1; i++) {
      final (d, _) = _project(i, la, lo, k);
      if (d < best) {
        best = d;
        bi = i;
      }
    }
    return (best, bi);
  }
}

/// Kısa mesafeler için hızlı yaklaşık uzaklık (m).
double _fastDist(double la1, double lo1, double la2, double lo2) {
  final k = cos((la1 + la2) / 2 * pi / 180);
  final dx = (lo2 - lo1) * k, dy = la2 - la1;
  return sqrt(dx * dx + dy * dy) * 111195;
}
