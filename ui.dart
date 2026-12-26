import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'invoice.dart';
import 'main.dart';
import 'ocr.dart';

const orange = Color(0xFFFF8A1F);
const ink = Color(0xFF1B1008);

ThemeData appTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final card = dark ? const Color(0xFF241E18) : const Color(0xFFFFFCF6);
  final round = RoundedRectangleBorder(borderRadius: BorderRadius.circular(18));
  return ThemeData(
    fontFamily: 'Vazirmatn',
    brightness: b,
    colorScheme: ColorScheme.fromSeed(seedColor: orange, brightness: b)
        .copyWith(primary: dark ? orange : const Color(0xFFA64500), onPrimary: dark ? ink : Colors.white),
    scaffoldBackgroundColor: dark ? const Color(0xFF15120F) : const Color(0xFFF3EDE2),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.android: Slide()}),
    appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent),
    cardTheme: CardThemeData(color: card, shape: round),
    inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: card, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(64, 54), shape: round)),
  );
}

/// حرکت پیوسته از ۰ تا ۱؛ اگر انیمیشن گوشی خاموش باشد ثابت می‌ماند.
class Loop extends StatefulWidget {
  final Duration duration;
  final Widget Function(double t) builder;
  const Loop(this.duration, this.builder, {super.key});
  @override
  State<Loop> createState() => _LoopState();
}

class _LoopState extends State<Loop> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: widget.duration);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.of(context).disableAnimations ? c.stop() : c.repeat();
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: c, builder: (_, __) => widget.builder(c.value));
}

class Flow extends CustomPainter {
  final double t;
  Flow(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    canvas.drawLine(Offset(x, 0), Offset(x, size.height),
        Paint()..color = orange.withValues(alpha: .22)..strokeWidth = 14);
    final dash = Paint()..color = orange..strokeWidth = 4..strokeCap = StrokeCap.round;
    for (var y = -24 + t * 24; y < size.height; y += 24) {
      canvas.drawLine(Offset(x, max(0, y)), Offset(x, max(0, min(size.height, y + 12))), dash);
    }
  }

  @override
  bool shouldRepaint(Flow old) => old.t != t;
}

class Ring extends CustomPainter {
  final double sweep, turn;
  final int parts;
  Ring(this.sweep, {this.turn = 0, this.parts = 1});
  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(8);
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = 10..strokeCap = StrokeCap.round;
    final step = 2 * pi / parts;
    for (var i = 0; i < parts; i++) {
      canvas.drawArc(rect, turn + i * step, step * sweep, false, paint..color = orange);
    }
  }

  @override
  bool shouldRepaint(Ring old) => old.sweep != sweep || old.turn != turn;
}

class Enter extends StatelessWidget {
  final int order;
  final Widget child;
  const Enter(this.order, this.child, {super.key});
  @override
  Widget build(BuildContext context) => MediaQuery.of(context).disableAnimations
      ? child
      : TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: Duration(milliseconds: 300 + order * 90),
          curve: Curves.easeOutCubic,
          child: child,
          builder: (_, v, c) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 24 * (1 - v)), child: c)));
}

Future<void> sentMark(BuildContext context, String text) => showDialog(
    context: context,
    builder: (c) => AlertDialog(
            content: Column(mainAxisSize: MainAxisSize.min, children: [
          TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 700),
              curve: Curves.elasticOut,
              builder: (_, v, __) => Transform.scale(scale: v, child: const Icon(Icons.check_circle, size: 90, color: orange))),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center),
        ]), actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('باشه'))]));

class Start extends StatelessWidget {
  const Start({super.key});
  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
      future: getSetting('store'),
      builder: (_, s) => s.connectionState != ConnectionState.done
          ? const Scaffold()
          : (s.data ?? '').trim().isEmpty
              ? const Setup()
              : const Home());
}

class Setup extends StatefulWidget {
  const Setup({super.key});
  @override
  State<Setup> createState() => _SetupState();
}

class _SetupState extends State<Setup> {
  final name = TextEditingController();
  final job = TextEditingController();
  String? logo;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('معرفی کسب‌وکار')),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'نام فروشگاه یا کسب‌وکار')),
          const SizedBox(height: 12),
          TextField(controller: job, decoration: const InputDecoration(labelText: 'نوع شغل (اختیاری)')),
          const SizedBox(height: 12),
          if (logo != null) Image.file(File(logo!), height: 120),
          OutlinedButton.icon(
              icon: const Icon(Icons.image_outlined),
              label: const Text('انتخاب لوگو (اختیاری)'),
              onPressed: () async {
                final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 600);
                if (f == null) return;
                final dir = await getApplicationDocumentsDirectory();
                final path = p.join(dir.path, 'logo${p.extension(f.path)}');
                await File(f.path).copy(path);
                if (mounted) setState(() => logo = path);
              }),
          const SizedBox(height: 24),
          FilledButton(
              onPressed: () async {
                if (name.text.trim().isEmpty) return;
                await setSetting('store', name.text.trim());
                await setSetting('job', job.text.trim());
                if (logo != null) await setSetting('logo', logo!);
                if (context.mounted) {
                  Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Home()));
                }
              },
              child: const Text('شروع')),
        ]),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String store = '';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final s = await getSetting('store') ?? '';
    if (mounted) setState(() => store = s);
  }

  Widget node(int i, String title, String sub, IconData icon, Widget Function() page, {bool hot = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Enter(
        i,
        SizedBox(
            height: 108,
            child: Row(children: [
              SizedBox(width: 28, height: 108, child: Loop(const Duration(milliseconds: 900), (t) => CustomPaint(painter: Flow(t)))),
              const CircleAvatar(radius: 9, backgroundColor: orange),
              Container(width: 14, height: 4, color: orange.withValues(alpha: .4)),
              Expanded(
                  child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Material(
                          color: hot ? orange : Theme.of(context).cardTheme.color,
                          borderRadius: BorderRadius.circular(24),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                              minTileHeight: 94,
                              textColor: hot ? ink : scheme.onSurface,
                              iconColor: hot ? ink : scheme.primary,
                              title: Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                              subtitle: Text(sub),
                              trailing: Icon(icon, size: 30),
                              onTap: () async {
                                await Navigator.push(context, MaterialPageRoute(builder: (_) => page()));
                                load();
                              })))),
            ])));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(store), actions: [
          IconButton(
              tooltip: 'تم روشن/تیره',
              icon: const Icon(Icons.brightness_6_outlined),
              onPressed: () => theme.value =
                  Theme.of(context).brightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark),
        ]),
        body: ListView(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), children: [
          node(0, 'پیش‌فاکتور جدید', 'ساخت و ارسال', Icons.add_circle_outline, () => const Invoices(startNew: true), hot: true),
          node(1, 'پیش‌فاکتورها', 'سوابق', Icons.receipt_long, () => const Invoices()),
          node(2, 'لیست قیمت', 'کالاها و خدمات', Icons.list_alt, () => const Prices()),
          node(3, 'عکس به پیش‌فاکتور', 'ثبت سریع که از شما یاد می‌گیرد', Icons.document_scanner_outlined, () => const Scan()),
          node(4, 'تنظیمات', 'کسب‌وکار، اثر انگشت، بله', Icons.settings, () => const Settings()),
        ]),
      );
}

class Slide extends PageTransitionsBuilder {
  const Slide();
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> a, Animation<double> b, Widget child) {
    if (MediaQuery.of(context).disableAnimations) return child;
    final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
    return FadeTransition(
        opacity: c,
        child: SlideTransition(
            position: Tween(begin: const Offset(-.25, 0), end: Offset.zero).animate(c),
            child: ScaleTransition(scale: Tween(begin: .94, end: 1.0).animate(c), child: child)));
  }
}

/// سربرگ متحرک صفحه‌ها: حلقه چرخان، عدد شمارنده و خط جریان.
class PageHero extends StatelessWidget {
  final IconData icon;
  final String title;
  final num? value;
  final String unit;
  const PageHero(this.icon, this.title, {super.key, this.value, this.unit = ''});
  @override
  Widget build(BuildContext context) => Enter(
      1,
      Container(
          margin: const EdgeInsets.fromLTRB(4, 4, 4, 16),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
              color: orange,
              borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(8), topRight: Radius.circular(32),
                  bottomLeft: Radius.circular(32), bottomRight: Radius.circular(32))),
          child: Row(children: [
            SizedBox(
                width: 84,
                height: 84,
                child: Stack(alignment: Alignment.center, children: [
                  Positioned.fill(
                      child: Loop(const Duration(seconds: 6),
                          (t) => CustomPaint(painter: _InkRing(t * 6.283)))),
                  Loop(const Duration(seconds: 2),
                      (t) => Transform.scale(scale: 1 + .12 * sin(t * 6.283), child: Icon(icon, size: 36, color: ink))),
                ])),
            const SizedBox(width: 16),
            Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(color: ink, fontSize: 18, fontWeight: FontWeight.bold)),
              if (value != null)
                TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: value!.toDouble()),
                    duration: const Duration(milliseconds: 900),
                    curve: Curves.easeOutCubic,
                    builder: (_, v, __) => Text('${money(v)} $unit',
                        style: const TextStyle(color: ink, fontSize: 26, fontWeight: FontWeight.w900))),
            ])),
          ])));
}

class _InkRing extends CustomPainter {
  final double turn;
  _InkRing(this.turn);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = 7..strokeCap = StrokeCap.round..color = ink;
    for (var i = 0; i < 6; i++) {
      canvas.drawArc((Offset.zero & size).deflate(5), turn + i * pi / 3, .6, false, paint);
    }
  }

  @override
  bool shouldRepaint(_InkRing old) => old.turn != turn;
}

/// ردیفی که کنار خط جریان قرار می‌گیرد.
class FlowTile extends StatelessWidget {
  final int order;
  final Widget child;
  const FlowTile(this.order, this.child, {super.key});
  @override
  Widget build(BuildContext context) => Enter(
      min(order, 7) + 1,
      IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 26, child: Loop(const Duration(milliseconds: 900), (t) => CustomPaint(painter: Flow(t)))),
        Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: child)),
      ])));
}
