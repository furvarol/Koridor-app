import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'screens/corridors_screen.dart';
import 'screens/drive_screen.dart';
import 'car.dart';
import 'home_widget.dart';
import 'live.dart';
import 'official.dart';
import 'pip.dart';
import 'screens/history_screen.dart';
import 'screens/pip_view.dart';
import 'tracker.dart';
import 'ui.dart';

final tracker = Tracker();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('tr_TR');
  await tracker.init();
  Pip.init();
  // Takip açıkken uygulamadan çıkınca hız PiP penceresinde görünsün.
  var awake = false;
  tracker.addListener(() {
    if (awake != tracker.running) {
      awake = tracker.running;
      _keepScreenOn();
    }
    Pip.setAutoEnter(tracker.running);
    Live.sync(tracker); // durum çubuğu / canlı bildirim
    HomeWidget.sync(tracker); // ana ekran / Android Auto widget'ı
  });
  // Takip ekransız (araçla) başlamış olabilir; ekran açılınca ona göre ayarla.
  AppLifecycleListener(onResume: () {
    _keepScreenOn();
    Pip.resend(tracker.running);
    Car.startIfTapped(tracker);
  });
  runApp(const KoridorApp());
  _syncOfficial();
  await Car.init(tracker);
  // Ekran yokken kare çizilmez, bu yüzden araçla başlatmada buraya gelinmez.
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    await Car.startIfTapped(tracker);
    await tracker.resumeIfNeeded();
  });
}

Future<void> _keepScreenOn() async {
  try {
    await WakelockPlus.toggle(enable: tracker.running);
  } catch (_) {
    // Açık ekran yok.
  }
}

/// Gömülü listedeki yeni resmi koridorlar açılışta kendiliğinden eklenir.
Future<void> _syncOfficial() async {
  try {
    await tracker.syncOfficial(await loadOfficialCorridors());
  } catch (_) {
    // Liste okunamazsa mevcut koridorlarla devam; elle yükleme düğmesi duruyor.
  }
}

class KoridorApp extends StatelessWidget {
  const KoridorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Koridor',
      debugShowCheckedModeBanner: false,
      theme: K.theme(),
      home: const Home(),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: Pip.active,
      builder: (context, inPip, _) => inPip ? const PipView() : _full(),
    );
  }

  Widget _full() {
    final pages = const [DriveScreen(), CorridorsScreen(), HistoryScreen()];
    return Scaffold(
      body: SafeArea(child: pages[_tab]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.speed_outlined), label: 'Sürüş'),
          NavigationDestination(icon: Icon(Icons.add_road), label: 'Koridorlar'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Geçmiş'),
        ],
      ),
    );
  }
}
