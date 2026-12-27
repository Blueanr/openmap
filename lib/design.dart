import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

const pine = Color(0xff006b59);
const deep = Color(0xff073f38);
const mint = Color(0xffb9f68b);

ThemeData appTheme(Brightness brightness) {
  final night = brightness == Brightness.dark;
  final surface = night ? const Color(0xff172523) : Colors.white;
  final scheme = ColorScheme.fromSeed(seedColor: pine, brightness: brightness)
      .copyWith(
        surface: surface,
        primary: night ? const Color(0xff83e4c5) : pine,
        onPrimary: night ? deep : Colors.white,
        onSurface: night ? const Color(0xfff2f7f5) : const Color(0xff152f2b),
        onSurfaceVariant: night
            ? const Color(0xffc3d6cf)
            : const Color(0xff53665f),
        surfaceContainerLow: night
            ? const Color(0xff243431)
            : const Color(0xfff2f6f5),
        primaryContainer: night
            ? const Color(0xff135747)
            : const Color(0xffd9f5e9),
      );
  return ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: night
        ? const Color(0xff101c1b)
        : const Color(0xfff3f6f5),
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size.square(48)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.circular(16),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

void message(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<void> openLink(BuildContext context, String url) async {
  try {
    if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
      return;
    }
  } catch (_) {}
  await Clipboard.setData(ClipboardData(text: url));
  if (context.mounted) message(context, '无法打开浏览器，已复制链接');
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String detail,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<T?> pushPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.radius = 22,
    this.padding = EdgeInsets.zero,
    this.color,
  });
  final Widget child;
  final double radius;
  final EdgeInsets padding;
  final Color? color;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      boxShadow: const [
        BoxShadow(
          color: Color(0x190e3229),
          blurRadius: 20,
          offset: Offset(0, 5),
        ),
        BoxShadow(color: Color(0x0d0e3229), blurRadius: 3),
      ],
    ),
    child: Material(
      color: color ?? Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    ),
  );
}

class BrandIcon extends CustomPainter {
  const BrandIcon();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 100, 100),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff008970), Color(0xff004438)],
        ).createShader(const Rect.fromLTWH(0, 0, 100, 100)),
    );
    final route = Path()
      ..moveTo(27, 26)
      ..lineTo(68, 26)
      ..quadraticBezierTo(81, 26, 71, 36)
      ..lineTo(29, 64)
      ..quadraticBezierTo(19, 74, 32, 74)
      ..lineTo(72, 74);
    canvas.drawPath(
      route,
      Paint()
        ..color = Colors.white
        ..strokeWidth = 11
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(const Offset(26, 26), 10, Paint()..color = mint);
    canvas.drawPath(
      Path()
        ..moveTo(85, 74)
        ..lineTo(60, 59)
        ..lineTo(64, 74)
        ..lineTo(60, 89)
        ..close(),
      Paint()..color = mint,
    );
  }

  @override
  bool shouldRepaint(BrandIcon oldDelegate) => false;
}

class Brand extends StatelessWidget {
  const Brand({super.key});
  @override
  Widget build(BuildContext context) => const Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.all(Radius.circular(11)),
        child: CustomPaint(size: Size.square(38), painter: BrandIcon()),
      ),
      SizedBox(width: 9),
      Text(
        '择途',
        style: TextStyle(
          fontSize: 23,
          letterSpacing: 1.5,
          fontWeight: FontWeight.w900,
        ),
      ),
    ],
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.bold,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}
