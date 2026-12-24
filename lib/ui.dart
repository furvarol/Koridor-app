import 'package:flutter/material.dart';

/// Uygulamanın ortak renkleri, yazı stilleri ve küçük parçaları.
class K {
  static const bg = Color(0xFF0A0E13);
  static const navBg = Color(0xFF0D1219);
  static const surface = Color(0xFF121821);
  static const surface2 = Color(0xFF1A222E);
  static const line = Color(0xFF263142);
  static const text = Color(0xFFEEF2F6);
  static const soft = Color(0xFFC6CFDB);
  static const muted = Color(0xFF93A0B4);
  static const green = Color(0xFF35D69B);
  static const amber = Color(0xFFFFB534);
  static const red = Color(0xFFFF6B63);
  static const blue = Color(0xFF7DB4FF);
  static const signRed = Color(0xFFE0312B);
  static const signBlue = Color(0xFF3D8BFF);
  static const greenBg = Color(0xFF10241E);
  static const amberBg = Color(0xFF2A2110);
  static const redBg = Color(0xFF2A1517);
  static const blueBg = Color(0xFF112038);

  static const condensed = 'BarlowCondensed';

  /// Rakamlar ve başlıklar için dar yazı tipi.
  static TextStyle num(double size, {Color color = text, FontWeight weight = FontWeight.w600}) =>
      TextStyle(fontFamily: condensed, fontSize: size, height: 1.0, fontWeight: weight, color: color);

  /// Küçük, aralıklı büyük harf etiket.
  static TextStyle cap({Color color = muted}) =>
      TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600, color: color);

  static const body = TextStyle(fontSize: 15, color: text);
  static const small = TextStyle(fontSize: 13, color: muted);

  static ThemeData theme() {
    final scheme = ColorScheme.fromSeed(seedColor: green, brightness: Brightness.dark).copyWith(
      surface: bg,
      onSurface: text,
      primary: text,
      onPrimary: bg,
      secondary: green,
      outline: line,
      surfaceContainerHighest: surface2,
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    const btnText = TextStyle(fontFamily: 'Barlow', fontSize: 16, fontWeight: FontWeight.w600);
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: 'Barlow',
      scaffoldBackgroundColor: bg,
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle:
            TextStyle(fontFamily: condensed, fontSize: 24, fontWeight: FontWeight.w600, color: text),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: text,
          foregroundColor: bg,
          disabledBackgroundColor: surface2,
          disabledForegroundColor: muted,
          minimumSize: const Size(0, 52),
          shape: shape,
          textStyle: btnText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: surface,
          foregroundColor: text,
          disabledForegroundColor: muted,
          side: const BorderSide(color: line),
          minimumSize: const Size(0, 52),
          shape: shape,
          textStyle: btnText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: text, textStyle: btnText.copyWith(fontSize: 15)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: navBg,
        indicatorColor: surface2,
        height: 68,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
              fontSize: 12,
              fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
              color: s.contains(WidgetState.selected) ? text : muted,
            )),
        iconTheme: WidgetStateProperty.resolveWith(
            (s) => IconThemeData(color: s.contains(WidgetState.selected) ? text : muted)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle:
            const TextStyle(fontFamily: condensed, fontSize: 26, fontWeight: FontWeight.w600, color: text),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surface,
        showDragHandle: true,
        dragHandleColor: line,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surface2,
        contentTextStyle: const TextStyle(fontFamily: 'Barlow', fontSize: 15, color: text),
        actionTextColor: green,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        labelStyle: TextStyle(color: muted),
        enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: line)),
        focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: text)),
      ),
      dividerColor: line,
    );
  }
}

/// Ortalama hızın limite göre durumu: renk ve koyu zemin rengi.
enum Tone {
  ok(K.green, K.greenBg),
  near(K.amber, K.amberBg),
  over(K.red, K.redBg);

  final Color color;
  final Color bg;
  const Tone(this.color, this.bg);

  /// Limitin üstünde kırmızı, limite 3 km/s kala sarı, yoksa yeşil.
  static Tone of(double avgKmh, int limitKmh) =>
      avgKmh > limitKmh ? over : (avgKmh > limitKmh - 3 ? near : ok);
}

/// Hız sınırı tabelası: beyaz zemin, kırmızı çerçeve, içinde limit.
/// Kullanıcının kendi eklediği koridorlarda çerçeve mavidir.
class LimitSign extends StatelessWidget {
  final int kmh;
  final double size;
  final bool user;
  final bool shadow;
  const LimitSign(this.kmh, {super.key, required this.size, this.user = false, this.shadow = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: user ? K.signBlue : K.signRed, width: size * 0.11),
        boxShadow: shadow ? const [BoxShadow(blurRadius: 3, color: Colors.black45)] : null,
      ),
      child: Text(
        '$kmh',
        textScaler: TextScaler.noScaling,
        style: K.num(size * (kmh >= 100 ? 0.40 : 0.46), color: K.bg, weight: FontWeight.w700),
      ),
    );
  }
}

/// Koyu, yuvarlak köşeli kutu.
class KCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final double radius;
  final Color? border;
  const KCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.color = K.surface,
    this.radius = 18,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: border == null ? null : Border.all(color: border!),
      ),
      child: child,
    );
  }
}

/// Etiket + büyük değer kutusu (Anlık, Süre, Kalan...).
class StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  const StatTile(this.label, this.value, {super.key, this.unit});

  @override
  Widget build(BuildContext context) {
    return KCard(
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: K.muted)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(text: value, children: [
                if (unit != null) TextSpan(text: ' $unit', style: K.num(18, color: K.muted)),
              ]),
              style: K.num(30),
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Küçük renkli etiket (Resmi, Senin eklediğin, Limit altı...).
class KTag extends StatelessWidget {
  final String text;
  final Color color;
  final Color bg;
  const KTag(this.text, {super.key, this.color = K.soft, this.bg = K.surface2});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
    );
  }
}

/// Kare, çerçeveli ikon düğmesi (ses, küçük pencere).
class KIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color color;
  const KIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = K.text,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: K.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: K.line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          child: SizedBox(width: 44, height: 44, child: Icon(icon, size: 20, color: color)),
        ),
      ),
    );
  }
}

/// Sayıları Türkçe biçimde (ondalık virgül) yazar: 21.4 → "21,4".
String trNum(double v, [int digits = 1]) => v.toStringAsFixed(digits).replaceAll('.', ',');

/// Süre: 24:31 (dakika:saniye).
String fmtDuration(Duration d) =>
    '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
