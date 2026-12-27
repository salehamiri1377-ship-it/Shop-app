import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';
import 'invoice.dart';
import 'main.dart';
import 'samples.dart';
import 'ui.dart';

double similar(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  var row = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    var diagonal = row[0];
    row[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = diagonal + (a[i - 1] == b[j - 1] ? 0 : 1);
      diagonal = row[j];
      row[j] = min(cost, min(row[j] + 1, row[j - 1] + 1));
    }
  }
  return 1 - row[b.length] / max(a.length, b.length);
}

/// حافظه یادگیری هر کسب‌وکار: نوشته کاربر یا مشتری ← نام کالا. فقط روی همین گوشی.
Future<void> memory() => db.execute('CREATE TABLE IF NOT EXISTS learned(raw TEXT PRIMARY KEY, product TEXT)');

final qtyPattern = RegExp(r'(\d+)\s*(عدد|تا|نخ|متر|شاخه|کیلو|بسته)(?![آ-ی])');

String phrase(String line) => norm(line)
    .replaceAll('½', '1/2')
    .replaceAll('¾', '3/4')
    .replaceAll('٫', '.')
    .replaceFirst(qtyPattern, ' ')
    .split(RegExp(r'[\s_\-،,:]+'))
    .where((w) => w.isNotEmpty && w != 'سایز')
    .join(' ');

Future<void> learn(String raw, String product) async {
  final key = phrase(raw);
  if (key.isEmpty || key == product) return;
  await memory();
  await db.rawInsert('INSERT OR REPLACE INTO learned(raw, product) VALUES(?, ?)', [key, product]);
}

Set<String> digits(String s) => RegExp(r'[\d./]+').allMatches(s).map((m) => m[0]!).toSet();

/// کالاها به ترتیب شباهت؛ سایز و عدد باید دقیقاً یکی باشد.
List<MapEntry<double, Map<String, Object?>>> rank(String key, List<Map<String, Object?>> products) {
  final words = key.split(' ');
  final numbers = digits(key);
  final out = <MapEntry<double, Map<String, Object?>>>[];
  for (final pr in products) {
    final have = phrase('${pr['name']}').split(' ');
    if (!digits(have.join(' ')).containsAll(numbers)) continue;
    var sum = 0.0;
    for (final w in words) {
      var best = 0.0;
      for (final h in have) {
        best = max(best, similar(w, h));
      }
      if (best >= .6) sum += best;
    }
    if (sum > 0) out.add(MapEntry(sum / words.length + sum / have.length, pr));
  }
  out.sort((a, b) => b.key.compareTo(a.key));
  return out;
}

Future<List<Map<String, dynamic>>> match(String text) async {
  await memory();
  final products = await db.query('prices');
  final learned = await db.query('learned');
  final rows = <Map<String, dynamic>>[];
  for (final raw in text.split('\n')) {
    final key = phrase(raw);
    if (key.isEmpty) continue;
    final q = qtyPattern.firstMatch(norm(raw));
    Map<String, Object?>? pick;
    var sure = false;
    var closest = .8;
    for (final m in learned) {
      final old = '${m['raw']}';
      if (!digits(old).containsAll(digits(key)) || !digits(key).containsAll(digits(old))) continue;
      final s = similar(key, old);
      if (s < closest) continue;
      final found = products.where((p) => p['name'] == m['product']);
      if (found.isEmpty) continue;
      closest = s;
      pick = found.first;
      sure = s == 1;
    }
    if (pick == null) {
      final r = rank(key, products);
      if (r.isNotEmpty && r.first.key >= .8) {
        pick = r.first.value;
        sure = r.first.key > 1.99 && (r.length == 1 || r[1].key < r.first.key);
      }
    }
    final state = pick == null ? 2 : (sure && q != null ? 0 : 1);
    rows.add({'raw': raw.trim(), 'name': pick?['name'] ?? key, 'base': pick?['price'] ?? 0,
      'manual': pick == null, 'qty': q?[1] ?? '1', 'unit': q == null || q[2] == 'تا' ? 'عدد' : q[2], 'state': state, 'ok': state == 0});
  }
  return rows;
}

class Scan extends StatefulWidget {
  const Scan({super.key});
  @override
  State<Scan> createState() => _ScanState();
}

class _ScanState extends State<Scan> {
  final text = TextEditingController();
  final quick = TextEditingController();
  final truth = TextEditingController();
  final results = GlobalKey();
  List<Map<String, dynamic>> rows = [];
  List<Map<String, Object?>> suggestions = [];
  File? photo;
  bool busy = false;

  Future<void> suggest(String q) async {
    final key = phrase(q);
    final r = key.isEmpty ? [] : rank(key, await db.query('prices'));
    if (mounted) setState(() => suggestions = [for (final e in r.take(6)) e.value as Map<String, Object?>]);
  }

  void addQuick(Map<String, Object?> pr) {
    final q = qtyPattern.firstMatch(norm(quick.text));
    setState(() {
      rows.add({'raw': quick.text, 'name': pr['name'], 'base': pr['price'], 'manual': false,
        'qty': q?[1] ?? '1', 'unit': 'عدد', 'state': 0, 'ok': true});
      quick.clear();
      suggestions = [];
    });
  }

  Future<void> pick(ImageSource s) async {
    final f = await ImagePicker().pickImage(source: s, maxWidth: 1600, imageQuality: 85);
    if (f != null) setState(() => photo = File(f.path));
  }

  Future<void> fromBale() async {
    final token = await getSetting('token') ?? '';
    if (token.isEmpty) return say(context, 'توکن بازوی بله در تنظیمات وارد نشده است.');
    setState(() => busy = true);
    try {
      final res = await http.get(Uri.parse('https://tapi.bale.ai/bot$token/getUpdates')).timeout(const Duration(seconds: 20));
      final updates = (jsonDecode(utf8.decode(res.bodyBytes))['result'] as List)
          .where((u) => u['message']?['photo'] != null)
          .toList()
          .reversed
          .take(8)
          .toList();
      if (!mounted) return;
      if (updates.isEmpty) return say(context, 'عکس تازه‌ای به بازو نرسیده است.');
      final chosen = await showDialog<dynamic>(
          context: context,
          builder: (c) => SimpleDialog(title: const Text('عکس‌های رسیده'), children: [
                for (final u in updates)
                  SimpleDialogOption(
                      onPressed: () => Navigator.pop(c, u),
                      child: Text('${u['message']['chat']['first_name'] ?? 'مشتری'} - پیام ${u['message']['message_id']}'))
              ]));
      if (chosen == null) return;
      final id = (chosen['message']['photo'] as List).last['file_id'];
      final info = await http.get(Uri.parse('https://tapi.bale.ai/bot$token/getFile?file_id=$id'));
      final path = jsonDecode(info.body)['result']['file_path'];
      final file = await http.get(Uri.parse('https://tapi.bale.ai/file/bot$token/$path'));
      final saved = File('${Directory.systemTemp.path}/bale.jpg')..writeAsBytesSync(file.bodyBytes);
      setState(() => photo = saved);
    } catch (_) {
      if (mounted) say(context, 'دریافت از بله انجام نشد. اینترنت را بررسی کنید.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> readTyped() async {
    setState(() => busy = true);
    try {
      final read = await FlutterTesseractOcr.extractText(photo!.path, language: 'fas', args: {'psm': '6'});
      final found = await match(read);
      for (final r in found) {
        r['ok'] = false;
        if (r['state'] == 0) r['state'] = 1;
      }
      if (!mounted) return;
      setState(() {
        text.text = read.trim();
        rows.addAll(found);
      });
      say(context, found.isEmpty ? 'متنی خوانده نشد.' : '${found.length} ردیف خوانده شد؛ بررسی کنید.');
    } catch (_) {
      if (mounted) say(context, 'خواندن عکس انجام نشد.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> create() async {
    if (photo != null) {
      final label = [for (final r in rows) '${r['qty']} ${r['unit']} ${r['name']}'].join('\n');
      await saveSample(context, photo!, label);
    }
    for (final r in rows) {
      if (r['manual'] != true) await learn('${r['raw']}', '${r['name']}');
    }
    final lines = [
      for (var i = 0; i < rows.length; i++)
        {'key': DateTime.now().microsecondsSinceEpoch + i, 'name': rows[i]['name'], 'base': rows[i]['base'],
          'price': rows[i]['manual'] ? '' : null, 'manual': rows[i]['manual'], 'qty': rows[i]['qty'],
          'unit': rows[i]['unit'], 'discount': ''}
    ];
    final data = <String, dynamic>{'percent': '0', 'round': true, 'lines': lines};
    final id = await db.insert('invoices', {'data': jsonEncode(data)});
    if (mounted) Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => Editor(id, data)));
  }

  Widget row(Map<String, dynamic> r) {
    final ok = r['ok'] == true;
    final color = ok ? Colors.green : (r['state'] == 2 ? Colors.red : Colors.amber);
    return Card(
        key: ObjectKey(r),
        shape: RoundedRectangleBorder(side: BorderSide(color: color, width: 2), borderRadius: BorderRadius.circular(18)),
        child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('خوانده شد: ${r['raw']}'),
              if (r['state'] == 2) const Text('در لیست قیمت پیدا نشد', style: TextStyle(color: Colors.red)),
              input(r, 'name', 'نام کالا', () => setState(() => r['ok'] = false)),
              Row(children: [
                Expanded(child: input(r, 'qty', 'تعداد', () => setState(() => r['ok'] = false))),
                Expanded(child: input(r, 'unit', 'واحد', () {})),
                IconButton(
                    tooltip: 'تأیید',
                    icon: Icon(ok ? Icons.check_circle : Icons.check_circle_outline, color: color),
                    onPressed: () async {
                      final p = await db.query('prices', where: 'name = ?', whereArgs: [norm('${r['name']}')]);
                      setState(() {
                        r['ok'] = true;
                        r['manual'] = p.isEmpty;
                        r['base'] = p.isEmpty ? 0 : p.first['price'];
                      });
                    }),
                IconButton(tooltip: 'حذف', icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => rows.remove(r))),
              ]),
            ])));
  }

  @override
  Widget build(BuildContext context) {
    final ready = rows.isNotEmpty && rows.every((r) => r['ok'] == true);
    return Scaffold(
      appBar: AppBar(title: const Text('عکس به پیش‌فاکتور'), actions: [
        IconButton(tooltip: 'ارسال نمونه‌ها به بله', icon: const Icon(Icons.school_outlined), onPressed: () => sendSamples(context)),
        IconButton(
            tooltip: 'آرشیو عکس‌ها',
            icon: const Icon(Icons.photo_library_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const Photos()))),
      ]),
      bottomNavigationBar: rows.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton(
                      onPressed: ready ? create : null,
                      child: Text(ready ? 'ساخت پیش‌فاکتور' : 'اول ردیف‌های زرد و قرمز را تأیید کنید')))),
      body: SingleChildScrollView(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHero(Icons.document_scanner_outlined, 'عکس و ثبت سریع'),
        if (busy) const LinearProgressIndicator(),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          FilledButton.icon(onPressed: busy ? null : () => pick(ImageSource.camera), icon: const Icon(Icons.photo_camera), label: const Text('دوربین')),
          OutlinedButton.icon(onPressed: busy ? null : () => pick(ImageSource.gallery), icon: const Icon(Icons.image), label: const Text('گالری')),
          OutlinedButton.icon(onPressed: busy ? null : fromBale, icon: const Icon(Icons.chat), label: const Text('عکس مشتری از بله')),
        ]),
        if (photo != null) SizedBox(height: 260, child: InteractiveViewer(maxScale: 6, child: Image.file(photo!, key: UniqueKey()))),
        if (photo != null)
          FilledButton.icon(
              onPressed: busy ? null : readTyped,
              icon: const Icon(Icons.text_snippet_outlined),
              label: const Text('خواندن متن تایپی (آزمایشی)')),
        if (photo != null)
          ExpansionTile(title: const Text('ذخیره برای آموزش دست‌خط'), children: [
            TextField(controller: truth, minLines: 3, maxLines: 10,
                decoration: const InputDecoration(hintText: 'دقیقاً همان‌طور که روی برگه نوشته شده، هر سطر در یک خط')),
            TextButton.icon(
                icon: const Icon(Icons.save_outlined),
                label: const Text('ذخیره نمونه'),
                onPressed: () async {
                  await saveSample(context, photo!, truth.text);
                  if (truth.text.trim().isNotEmpty) truth.clear();
                }),
          ]),
        const SizedBox(height: 8),
        TextField(controller: quick, decoration: const InputDecoration(labelText: 'ثبت سریع', hintText: '۱۰ تا زانو ۲'), onChanged: suggest),
        for (final pr in suggestions)
          ListTile(title: Text('${pr['name']}'), trailing: const Icon(Icons.add_circle, color: orange), onTap: () => addQuick(pr)),
        ExpansionTile(title: const Text('چسباندن متن کامل سفارش'), children: [
          TextField(controller: text, minLines: 3, maxLines: 8, decoration: const InputDecoration(hintText: 'هر کالا در یک خط')),
          TextButton.icon(
              icon: const Icon(Icons.search),
              label: const Text('تطبیق با لیست قیمت'),
              onPressed: () async {
                final r = await match(text.text);
                setState(() => rows.addAll(r));
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  final c = results.currentContext;
                  if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 400));
                });
              }),
        ]),
        SizedBox(key: results),
        for (final r in rows.reversed) row(r),
      ])),
    );
  }
}
