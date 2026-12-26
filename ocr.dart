import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'invoice.dart';
import 'main.dart';
import 'ui.dart';

const ocrUrl = 'https://farazinapi.ir/api/v3/uncategorized/general/persian-ocr';

/// متن را از پاسخ سرویس بیرون می‌کشد (قالب دقیق پاسخ هنوز معلوم نیست).
String textFrom(dynamic data) {
  final found = <String>[];
  void walk(dynamic x, String key) {
    if (x is Map) x.forEach((k, v) => walk(v, '$k'));
    if (x is List) for (final v in x) walk(v, key);
    if (x is String && key.toLowerCase().contains('text')) found.add(x);
  }

  walk(data, '');
  if (found.isEmpty) return '';
  final full = found.where((s) => s.contains('\n')).toList()..sort((a, b) => b.length - a.length);
  return full.isNotEmpty ? full.first : found.join('\n');
}

Future<List<Map<String, dynamic>>> match(String text) async {
  final products = await db.query('prices');
  final rows = <Map<String, dynamic>>[];
  for (final raw in text.split('\n')) {
    var line = norm(raw).replaceAll('½', '1/2').replaceAll('¾', '3/4').replaceAll('٫', '.');
    if (line.isEmpty) continue;
    var qty = '1', unit = 'عدد';
    var sureQty = false;
    final q = RegExp(r'(\d+)\s*(عدد|تا|نخ|متر|شاخه|کیلو|بسته)(?![آ-ی])').firstMatch(line);
    if (q != null) {
      qty = q[1]!;
      unit = q[2] == 'تا' ? 'عدد' : q[2]!;
      line = line.replaceRange(q.start, q.end, ' ');
      sureQty = true;
    }
    final words = line.split(RegExp(r'[\s_\-،,:]+')).where((w) => w.isNotEmpty && w != 'سایز').toList();
    if (words.isEmpty) continue;
    final numbers = words.where((w) => RegExp(r'\d').hasMatch(w)).toSet();
    var best = 0.0, ties = 0;
    Map<String, Object?>? pick;
    for (final pr in products) {
      final have = norm('${pr['name']}').split(RegExp(r'\s+')).where((w) => w != 'سایز').toList();
      final hit = words.where(have.contains).length;
      if (hit == 0 || !numbers.every(have.contains)) continue;
      final score = hit / words.length + hit / have.length;
      if (score > best) {
        best = score;
        pick = pr;
        ties = 1;
      } else if (score == best) {
        ties++;
      }
    }
    final state = pick == null ? 2 : (best > 1.99 && ties == 1 && sureQty ? 0 : 1);
    rows.add({'raw': raw.trim(), 'name': pick?['name'] ?? line.trim(), 'base': pick?['price'] ?? 0,
      'manual': pick == null, 'qty': qty, 'unit': unit, 'state': state, 'ok': state == 0});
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
  List<Map<String, dynamic>> rows = [];
  File? photo;
  String? problem;
  bool busy = false;

  Future<void> pick(ImageSource s) async {
    final f = await ImagePicker().pickImage(source: s, maxWidth: 1600, imageQuality: 85);
    if (f != null) await read(await f.readAsBytes(), File(f.path));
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
      await read(file.bodyBytes, saved);
    } catch (_) {
      if (mounted) say(context, 'دریافت از بله انجام نشد. اینترنت را بررسی کنید.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> read(List<int> bytes, File file) async {
    final key = await getSetting('ocrKey') ?? '';
    setState(() {
      photo = file;
      problem = null;
      rows = [];
    });
    if (key.isEmpty) return setState(() => problem = 'کلید سرویس خواندن در تنظیمات وارد نشده است. می‌توانید متن را دستی بنویسید.');
    setState(() => busy = true);
    try {
      final res = await http
          .post(Uri.parse(ocrUrl),
              headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $key'},
              body: jsonEncode({'image': base64Encode(bytes)}))
          .timeout(const Duration(seconds: 60));
      final body = utf8.decode(res.bodyBytes, allowMalformed: true);
      var read = '';
      try {
        read = textFrom(jsonDecode(body));
      } catch (_) {}
      if (res.statusCode != 200 || read.isEmpty) {
        problem = 'پاسخ سرویس (${res.statusCode}): ${body.length > 500 ? body.substring(0, 500) : body}';
      } else {
        text.text = read;
        rows = await match(read);
      }
    } catch (_) {
      problem = 'اتصال به سرویس خواندن برقرار نشد.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> create() async {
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
      body: ListView(padding: const EdgeInsets.all(10), children: [
        PageHero(Icons.document_scanner_outlined, busy ? 'در حال خواندن…' : 'عکس یا متن سفارش'),
        if (busy) const LinearProgressIndicator(),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          FilledButton.icon(onPressed: busy ? null : () => pick(ImageSource.camera), icon: const Icon(Icons.photo_camera), label: const Text('دوربین')),
          OutlinedButton.icon(onPressed: busy ? null : () => pick(ImageSource.gallery), icon: const Icon(Icons.image), label: const Text('گالری')),
          OutlinedButton.icon(onPressed: busy ? null : fromBale, icon: const Icon(Icons.chat), label: const Text('عکس مشتری از بله')),
        ]),
        if (photo != null) SizedBox(height: 220, child: InteractiveViewer(maxScale: 5, child: Image.file(photo!, key: UniqueKey()))),
        if (problem != null) Padding(padding: const EdgeInsets.all(8), child: SelectableText(problem!)),
        TextField(controller: text, minLines: 3, maxLines: 8, decoration: const InputDecoration(labelText: 'متن سفارش (هر کالا در یک خط)', hintText: '۱۰ تا زانو ۲')),
        TextButton.icon(
            icon: const Icon(Icons.search),
            label: const Text('تطبیق با لیست قیمت'),
            onPressed: () async {
              final r = await match(text.text);
              setState(() => rows = r);
            }),
        for (final r in rows) row(r),
      ]),
    );
  }
}
