import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:image_picker/image_picker.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'ui.dart';

late Database db;
final theme = ValueNotifier(ThemeMode.dark);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = await openDatabase(p.join(await getDatabasesPath(), 'project.db'), version: 2, onUpgrade: (d, a, b) => createV2(d),
      onCreate: (d, v) async {
    await d.execute('CREATE TABLE settings(k TEXT PRIMARY KEY, v TEXT)');
    await d.execute('CREATE TABLE requests(id INTEGER PRIMARY KEY, image TEXT, kind TEXT, created TEXT)');
    await d.execute('CREATE TABLE items(id INTEGER PRIMARY KEY, request INTEGER, name TEXT, qty TEXT, unit TEXT)');
    await createV2(d);
  });
  runApp(const App());
}

Future<void> createV2(Database d) async {
  await d.execute('CREATE TABLE prices(name TEXT PRIMARY KEY, price REAL)');
  await d.execute('CREATE TABLE invoices(id INTEGER PRIMARY KEY, data TEXT)');
  await d.execute('CREATE TABLE chats(id TEXT PRIMARY KEY, name TEXT)');
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: theme,
      builder: (_, mode, __) => MaterialApp(
            title: 'Project',
            theme: appTheme(Brightness.light),
            darkTheme: appTheme(Brightness.dark),
            themeMode: mode,
            locale: const Locale('fa'),
            supportedLocales: const [Locale('fa')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Login(),
          ));
}

Future<String?> getSetting(String k) async {
  final r = await db.query('settings', where: 'k = ?', whereArgs: [k]);
  return r.isEmpty ? null : r.first['v'] as String;
}

Future<void> setSetting(String k, String v) => db.insert('settings', {'k': k, 'v': v},
    conflictAlgorithm: ConflictAlgorithm.replace);

String hash(String secret, String salt) {
  var bytes = utf8.encode('$salt:$secret');
  for (var i = 0; i < 50000; i++) {
    bytes = Uint8List.fromList(sha256.convert(bytes).bytes);
  }
  return base64Encode(bytes);
}

String randomCode(int length) {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final r = Random.secure();
  return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
}

Future<bool> fingerprint() async {
  try {
    return await LocalAuthentication().authenticate(
        localizedReason: 'اثر انگشت خود را بزنید',
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true));
  } catch (_) {
    return false;
  }
}

class Login extends StatefulWidget {
  const Login({super.key});
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  final pass = TextEditingController();
  final code = TextEditingController();
  bool? isNew;
  bool recovering = false;
  bool bio = false;

  Future<void> bioLogin() async {
    if (await fingerprint() && mounted) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Start()));
    }
  }
  String? error;

  @override
  void initState() {
    super.initState();
    () async {
      final fresh = await getSetting('pass') == null;
      final on = !fresh && await getSetting('bio') == '1';
      if (!mounted) return;
      setState(() {
        isNew = fresh;
        bio = on;
      });
      if (on) bioLogin();
    }();
  }

  Future<void> submit() async {
    final salt = await getSetting('salt') ?? randomCode(16);
    if (isNew! || recovering) {
      if (recovering && hash(code.text.trim().toUpperCase(), salt) != await getSetting('recovery')) {
        return setState(() => error = 'کد بازیابی درست نیست.');
      }
      if (pass.text.length < 6) {
        return setState(() => error = 'رمز باید حداقل ۶ نویسه باشد.');
      }
      final recovery = randomCode(12);
      await setSetting('salt', salt);
      await setSetting('pass', hash(pass.text, salt));
      await setSetting('recovery', hash(recovery, salt));
      if (!mounted) return;
      await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
                title: const Text('کد بازیابی'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('این کد را بیرون از گوشی یادداشت کنید. دوباره نمایش داده نمی‌شود.'),
                  const SizedBox(height: 12),
                  SelectableText(recovery,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(fontSize: 24, letterSpacing: 2)),
                ]),
                actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('یادداشت کردم'))],
              ));
    } else if (hash(pass.text, salt) != await getSetting('pass')) {
      return setState(() => error = 'رمز درست نیست.');
    }
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Start()));
  }

  @override
  Widget build(BuildContext context) {
    if (isNew == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final creating = isNew! || recovering;
    return Scaffold(
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(28), children: [
        Center(
            child: SizedBox(
                width: 220,
                height: 220,
                child: Stack(alignment: Alignment.center, children: [
                  Positioned.fill(
                      child: Loop(const Duration(seconds: 14),
                          (t) => CustomPaint(painter: Ring(.65, turn: t * 6.283, parts: 8)))),
                  IconButton.filled(
                      tooltip: 'ورود با اثر انگشت',
                      iconSize: 76,
                      padding: const EdgeInsets.all(30),
                      onPressed: bio && !recovering ? bioLogin : null,
                      icon: Icon(bio ? Icons.fingerprint : Icons.lock_outline)),
                ]))),
        const SizedBox(height: 16),
        Text(isNew! ? 'ساخت رمز' : 'خوش آمدید',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
        const SizedBox(height: 24),
        if (recovering) ...[
          TextField(controller: code, decoration: const InputDecoration(labelText: 'کد بازیابی')),
          const SizedBox(height: 12),
        ],
        TextField(
            controller: pass,
            obscureText: true,
            decoration: InputDecoration(labelText: creating ? 'رمز جدید' : 'رمز', errorText: error)),
        const SizedBox(height: 16),
        FilledButton(onPressed: submit, child: Text(creating ? 'ذخیره رمز' : 'ورود')),
        if (!isNew!)
          TextButton(
              onPressed: () => setState(() {
                    recovering = !recovering;
                    error = null;
                  }),
              child: Text(recovering ? 'بازگشت به ورود' : 'رمز را فراموش کرده‌ام')),
      ])),
    );
  }
}

class Photos extends StatefulWidget {
  const Photos({super.key});
  @override
  State<Photos> createState() => _PhotosState();
}

class _PhotosState extends State<Photos> {
  List<Map<String, Object?>> requests = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.query('requests', orderBy: 'id DESC');
    if (mounted) setState(() => requests = r);
  }

  Future<void> open(Map<String, Object?> r) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => Detail(request: r)));
    load();
  }

  Future<void> add(ImageSource source) async {
    final photo = await ImagePicker().pickImage(source: source);
    if (photo == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}${p.extension(photo.path)}');
    await File(photo.path).copy(path);
    final row = {'image': path, 'kind': 'دست‌نویس', 'created': DateTime.now().toIso8601String()};
    final id = await db.insert('requests', row);
    if (mounted) await open({'id': id, ...row});
  }

  Future<void> export() async {
    final all = [
      for (final r in requests)
        {...r, 'items': await db.query('items', where: 'request = ?', whereArgs: [r['id']])}
    ];
    await Clipboard.setData(ClipboardData(text: jsonEncode(all)));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('متن ردیف‌ها کپی شد (بدون عکس‌ها).')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('عکس‌ها'), actions: [
          IconButton(tooltip: 'کپی ردیف‌ها', icon: const Icon(Icons.copy_outlined), onPressed: export),
        ]),
        body: ListView(padding: const EdgeInsets.all(10), children: [
                PageHero(Icons.photo_camera_outlined, 'عکس درخواست مشتری‌ها', value: requests.length, unit: 'عکس'),
                for (final r in requests)
                  ListTile(
                    leading: Image.file(File(r['image'] as String), width: 56, fit: BoxFit.cover, cacheWidth: 150),
                    title: Text('درخواست ${r['id']}'),
                    subtitle: Text(r['kind'] as String),
                    onTap: () => open(r),
                  )
              ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Expanded(
                  child: FilledButton.icon(
                      onPressed: () => add(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: const Text('دوربین'))),
              const SizedBox(width: 12),
              Expanded(
                  child: OutlinedButton.icon(
                      onPressed: () => add(ImageSource.gallery),
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('گالری'))),
            ]),
          ),
        ),
      );
}

class Detail extends StatefulWidget {
  final Map<String, Object?> request;
  const Detail({super.key, required this.request});
  @override
  State<Detail> createState() => _DetailState();
}

class _DetailState extends State<Detail> {
  List<Map<String, Object?>> items = [];
  late String kind = widget.request['kind'] as String;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.query('items', where: 'request = ?', whereArgs: [widget.request['id']]);
    if (mounted) setState(() => items = r.map((e) => {...e}).toList());
  }

  Widget field(Map<String, Object?> item, String key, String label, int flex) => Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: TextFormField(
          initialValue: item[key] as String,
          decoration: InputDecoration(labelText: label),
          onChanged: (v) => db.update('items', {key: v}, where: 'id = ?', whereArgs: [item['id']]),
        ),
      ));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('درخواست ${widget.request['id']}')),
        body: Column(children: [
          Expanded(
              child: InteractiveViewer(
                  maxScale: 6, child: Image.file(File(widget.request['image'] as String)))),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'دست‌نویس', label: Text('دست‌نویس')),
              ButtonSegment(value: 'تایپی', label: Text('تایپی')),
            ],
            selected: {kind},
            onSelectionChanged: (s) {
              setState(() => kind = s.first);
              db.update('requests', {'kind': kind}, where: 'id = ?', whereArgs: [widget.request['id']]);
            },
          ),
          Expanded(
              child: ListView(padding: const EdgeInsets.all(8), children: [
            for (final item in items)
              Row(key: ValueKey(item['id']), children: [
                field(item, 'name', 'نام کالا', 5),
                field(item, 'qty', 'تعداد', 2),
                field(item, 'unit', 'واحد', 2),
                IconButton(
                    tooltip: 'حذف ردیف',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      await db.delete('items', where: 'id = ?', whereArgs: [item['id']]);
                      load();
                    }),
              ]),
            TextButton.icon(
                onPressed: () async {
                  await db.insert('items', {'request': widget.request['id'], 'name': '', 'qty': '', 'unit': ''});
                  load();
                },
                icon: const Icon(Icons.add),
                label: const Text('افزودن ردیف')),
          ])),
        ]),
      );
}
