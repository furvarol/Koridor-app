import 'package:flutter/material.dart';

import '../car.dart';
import '../ui.dart';

/// Hangi araca bağlanınca takibin kendiliğinden başlayacağı ve gereken izinler.
class CarScreen extends StatefulWidget {
  const CarScreen({super.key});
  @override
  State<CarScreen> createState() => _CarScreenState();
}

class _CarScreenState extends State<CarScreen> {
  CarState? _state;
  bool _loaded = false;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    // İzin pencerelerinden dönünce durum yenilensin.
    _life = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = await Car.state();
    if (mounted) {
      setState(() {
        _state = s;
        _loaded = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    return Scaffold(
      appBar: AppBar(title: const Text('Araçla başlat')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          const Text(
            'Telefonun seçtiğin araca Bluetooth ile bağlanınca takip kendiliğinden başlar, '
            'araçtan inince durur. Android Auto kullanan araçlar da bu listede görünür.',
            style: TextStyle(fontSize: 15, height: 1.4, color: K.soft),
          ),
          const SizedBox(height: 16),
          if (_loaded && s == null)
            const Text('Bu cihazda kullanılamıyor.', style: K.body)
          else if (s != null) ...[
            if (!s.connect)
              _Step(
                title: 'Araçları görmek için izin ver',
                text: 'Yakındaki cihazlar izni, eşleşmiş araçları listelemek için gerekli.',
                button: 'İzin ver',
                onPressed: () => Car.request('Connect'),
              )
            else ...[
              Text('EŞLEŞMİŞ CİHAZLAR', style: K.cap()),
              const SizedBox(height: 8),
              if (s.devices.isEmpty)
                const Text('Eşleşmiş cihaz yok. Bluetooth açık mı, telefon araçla eşleşti mi bak.',
                    style: K.body),
              for (final d in s.devices)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(d.car ? Icons.directions_car_outlined : Icons.bluetooth,
                      color: d.selected ? K.green : K.muted),
                  title: Text(d.name, style: K.body),
                  value: d.selected,
                  activeTrackColor: K.green,
                  onChanged: (v) async {
                    await Car.select(d.address, v);
                    await _load();
                  },
                ),
              if (s.anySelected && !s.background)
                _Step(
                  title: 'Konuma "Her zaman" izni ver',
                  text: 'Telefon cebindeyken takibin başlayabilmesi için gerekli. '
                      'Verilmezse araca binince dokunup başlatacağın bir bildirim gelir.',
                  button: 'İzin ver',
                  onPressed: () => Car.request('Background'),
                ),
              if (s.anySelected && s.background && !s.battery)
                _Step(
                  title: 'Pil kısıtlamasını kaldır',
                  text: 'Android, pil kısıtlaması olan uygulamaların arka planda '
                      'başlamasını engelleyebiliyor.',
                  button: 'Kaldır',
                  onPressed: () => Car.request('Battery'),
                ),
              if (s.anySelected && s.background && s.battery)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Hazır. Araca binince takip başlayacak.',
                      style: TextStyle(fontSize: 15, color: K.green)),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final String title, text, button;
  final VoidCallback onPressed;
  const _Step(
      {required this.title, required this.text, required this.button, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: KCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: K.text)),
            const SizedBox(height: 4),
            Text(text, style: const TextStyle(fontSize: 14, height: 1.4, color: K.soft)),
            const SizedBox(height: 12),
            FilledButton(onPressed: onPressed, child: Text(button)),
          ],
        ),
      ),
    );
  }
}
