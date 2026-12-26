import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shamsi_date/shamsi_date.dart';
import 'main.dart';
import 'ui.dart';

String norm(String s) {
  for (var i = 0; i < 10; i++) {
    s = s.replaceAll('۰۱۲۳۴۵۶۷۸۹'[i], '$i').replaceAll('٠١٢٣٤٥٦٧٨٩'[i], '$i');
  }
  return s.replaceAll('ي', 'ی').replaceAll('ك', 'ک').trim();
}

double number(String s) => double.tryParse(norm(s).replaceAll(RegExp('[,٬]'), '').replaceAll('٫', '.')) ?? 0;

String money(num v) => v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');

num unitPrice(Map line, Map inv) {
  if (line['manual'] == true) return line['base'] as num;
  var v = (line['base'] as num) * (100 + number('${inv['percent']}')) / 100;
  if (inv['round'] == true) v = ((v - 0.001) / 500).ceil() * 500;
  return v.round();
}

num lineTotal(Map line, Map inv) => unitPrice(line, inv) * number('${line['qty']}') - number('${line['discount']}');

num total(Map inv) => (inv['lines'] as List).fold<num>(0, (s, l) => s + lineTotal(l as Map, inv));

void say(BuildContext c, String t) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));

Widget input(Map m, String key, String label, VoidCallback changed, {int lines = 1}) => Padding(
    padding: const EdgeInsets.all(4),
    child: TextFormField(
        initialValue: '${m[key] ?? ''}',
        maxLines: lines,
        decoration: InputDecoration(labelText: label),
        onChanged: (v) {
          m[key] = v;
          changed();
        }));

class Invoices extends StatefulWidget {
  final bool startNew;
  const Invoices({super.key, this.startNew = false});
  @override
  State<Invoices> createState() => _InvoicesState();
}

class _InvoicesState extends State<Invoices> {
  List<Map<String, Object?>> rows = [];
  @override
  void initState() {
    super.initState();
    load();
    if (widget.startNew) WidgetsBinding.instance.addPostFrameCallback((_) => create());
  }

  Future<void> load() async {
    final r = await db.query('invoices', orderBy: 'id DESC');
    if (mounted) setState(() => rows = r);
  }

  Future<void> go(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    load();
  }

  Future<void> create() async {
    final data = {'percent': '0', 'round': true, 'lines': []};
    final id = await db.insert('invoices', {'data': jsonEncode(data)});
    await go(Editor(id, data));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('پیش‌فاکتورها')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: create, icon: const Icon(Icons.add), label: const Text('پیش‌فاکتور جدید')),
        body: ListView(padding: const EdgeInsets.fromLTRB(10, 0, 10, 100), children: [
          PageHero(Icons.receipt_long, 'جمع همه پیش‌فاکتورها',
              value: rows.fold<num>(0, (sum, r) => sum + total(jsonDecode(r['data'] as String) as Map)), unit: 'ریال'),
          if (rows.isEmpty) const Center(child: Text('هنوز پیش‌فاکتوری ندارید.')),
          for (var n = 0; n < rows.length; n++)
            Builder(builder: (_) {
              final r = rows[n];
              final d = jsonDecode(r['data'] as String) as Map<String, dynamic>;
              return FlowTile(
                  n,
                  Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                          minTileHeight: 84,
                          leading: CircleAvatar(backgroundColor: orange, foregroundColor: ink, child: Text('${r['id']}')),
                          title: Text('${d['buyer'] ?? 'بدون نام'}', style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text('${money(total(d))} ریال  •  ${(d['lines'] as List).length} قلم'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => go(Editor(r['id'] as int, d)))),
                  key: ValueKey(r['id']));
            })
        ]),
      );
}

class Prices extends StatefulWidget {
  const Prices({super.key});
  @override
  State<Prices> createState() => _PricesState();
}

class _PricesState extends State<Prices> {
  final text = TextEditingController();
  int count = 0;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.rawQuery('SELECT COUNT(*) AS n FROM prices');
    if (mounted) setState(() => count = r.first['n'] as int);
  }

  Future<void> save() async {
    final pattern = RegExp(r'^(.*?)[\s;|]+(\d[\d,٬]*)$');
    final batch = db.batch();
    final bad = <String>[];
    var ok = 0;
    for (final raw in text.text.split('\n')) {
      final line = norm(raw);
      if (line.isEmpty) continue;
      final m = pattern.firstMatch(line);
      if (m == null) {
        bad.add(raw);
        continue;
      }
      batch.rawInsert('INSERT OR REPLACE INTO prices(name, price) VALUES(?, ?)', [m[1]!.trim(), number(m[2]!)]);
      ok++;
    }
    await batch.commit(noResult: true);
    text.text = bad.join('\n');
    await load();
    if (mounted) say(context, '$ok کالا ثبت شد؛ ${bad.length} خط خوانده نشد.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('لیست قیمت ($count کالا)')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          PageHero(Icons.list_alt, 'کالاهای ثبت‌شده', value: count, unit: 'کالا'),
          const Text('هر خط: نام کالا، فاصله، قیمت به ریال. می‌توانید دو ستون را از Excel کپی کنید.'),
          TextField(controller: text, maxLines: 12, decoration: const InputDecoration(border: OutlineInputBorder())),
          const SizedBox(height: 12),
          FilledButton(onPressed: save, child: const Text('ثبت در لیست')),
          TextButton(
              onPressed: () async {
                final yes = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(title: const Text('همه لیست قیمت پاک شود؟'), actions: [
                          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('خیر')),
                          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('بله، پاک شود')),
                        ]));
                if (yes == true) {
                  await db.delete('prices');
                  load();
                }
              },
              child: const Text('پاک کردن لیست')),
        ]),
      );
}

class Settings extends StatefulWidget {
  const Settings({super.key});
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  Map<String, String>? values;
  @override
  void initState() {
    super.initState();
    () async {
      final v = {'store': await getSetting('store') ?? '', 'token': await getSetting('token') ?? '', 'bio': await getSetting('bio') ?? '0', 'ocrKey': await getSetting('ocrKey') ?? ''};
      if (mounted) setState(() => values = v);
    }();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تنظیمات')),
        body: values == null
            ? const SizedBox()
            : ListView(padding: const EdgeInsets.all(16), children: [
                const PageHero(Icons.settings, 'تنظیمات کسب‌وکار'),
                input(values!, 'store', 'نام کسب‌وکار', () => setSetting('store', values!['store']!)),
                input(values!, 'token', 'توکن بازوی بله', () => setSetting('token', values!['token']!.trim())),
                input(values!, 'ocrKey', 'کلید سرویس خواندن عکس', () => setSetting('ocrKey', values!['ocrKey']!.trim())),
                SwitchListTile(
                    title: const Text('ورود با اثر انگشت'),
                    value: values!['bio'] == '1',
                    onChanged: (on) async {
                      if (on && !await fingerprint()) {
                        if (context.mounted) say(context, 'اثر انگشت تأیید نشد. آن را در تنظیمات گوشی بررسی کنید.');
                        return;
                      }
                      await setSetting('bio', on ? '1' : '0');
                      if (mounted) setState(() => values!['bio'] = on ? '1' : '0');
                    }),
              ]),
      );
}

class Editor extends StatefulWidget {
  final int id;
  final Map<String, dynamic> inv;
  const Editor(this.id, this.inv, {super.key});
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  List<Map<String, Object?>> found = [];
  final search = TextEditingController();
  bool busy = false;
  Map<String, dynamic> get inv => widget.inv;
  List get lines => inv['lines'] as List;

  void changed() {
    setState(() {});
    db.update('invoices', {'data': jsonEncode(inv)}, where: 'id = ?', whereArgs: [widget.id]);
  }

  Future<void> find(String q) async {
    final words = norm(q).split(' ').where((w) => w.isNotEmpty).toList();
    final r = words.isEmpty
        ? <Map<String, Object?>>[]
        : await db.query('prices',
            where: words.map((_) => 'name LIKE ?').join(' AND '),
            whereArgs: words.map((w) => '%$w%').toList(),
            limit: 8);
    if (mounted) setState(() => found = r);
  }

  void add(String name, num base, bool manual) {
    lines.add({'key': DateTime.now().microsecondsSinceEpoch, 'name': name, 'base': base, 'manual': manual, 'qty': '1', 'unit': 'عدد', 'discount': ''});
    search.clear();
    found = [];
    changed();
  }

  Future<File> makePdf() async {
    final store = await getSetting('store') ?? '';
    final logoPath = await getSetting('logo');
    ui.Image? logo;
    if (logoPath != null && await File(logoPath).exists()) {
      final codec = await ui.instantiateImageCodec(await File(logoPath).readAsBytes());
      logo = (await codec.getNextFrame()).image;
    }
    final d = Jalali.now();
    final doc = pw.Document();
    const perPage = 22;
    final pages = (lines.length / perPage).ceil();
    for (var page = 0; page < pages; page++) {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawRect(const Rect.fromLTWH(0, 0, 1240, 1754), Paint()..color = Colors.white);
      void write(String t, double right, double y, double width, {double size = 24}) {
        final tp = TextPainter(
            text: TextSpan(text: t, style: TextStyle(fontFamily: 'Vazirmatn', fontSize: size, color: Colors.black)),
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.right)
          ..layout(minWidth: width, maxWidth: width);
        tp.paint(c, Offset(right - width, y));
      }

      write(store, 1180, 60, 1120, size: 40);
      if (logo != null) {
        paintImage(canvas: c, rect: const Rect.fromLTWH(60, 40, 180, 130), image: logo, fit: BoxFit.contain);
      }
      write('پیش‌فاکتور شماره ${widget.id}    تاریخ ${d.year}/${d.month}/${d.day}    صفحه ${page + 1} از $pages', 1180, 130, 1120);
      write('خریدار: ${inv['buyer'] ?? ''}    تلفن: ${inv['phone'] ?? ''}', 1180, 175, 1120);
      write('نشانی: ${inv['address'] ?? ''}', 1180, 220, 1120);
      const widths = [70.0, 440.0, 90.0, 180.0, 140.0, 200.0];
      var y = 290.0;
      void tableRow(List<String> cells) {
        var x = 1180.0;
        for (var i = 0; i < 6; i++) {
          write(cells[i], x - 8, y, widths[i] - 16, size: 21);
          x -= widths[i];
        }
        y += 58;
        c.drawLine(Offset(60, y - 8), Offset(1180, y - 8), Paint()..color = Colors.grey);
      }

      tableRow(['ردیف', 'نام کالا', 'تعداد', 'قیمت واحد', 'تخفیف', 'مبلغ کل']);
      for (var i = page * perPage; i < lines.length && i < (page + 1) * perPage; i++) {
        final l = lines[i] as Map;
        tableRow(['${i + 1}', '${l['name']}', '${l['qty']} ${l['unit'] ?? ''}', money(unitPrice(l, inv)), money(number('${l['discount']}')), money(lineTotal(l, inv))]);
      }
      if (page == pages - 1) {
        write('جمع کل: ${money(total(inv))} ریال', 1180, y + 20, 1120, size: 30);
        write('توضیحات: ${inv['note'] ?? ''}', 1180, y + 80, 1120);
      }
      final image = await rec.endRecording().toImage(1240, 1754);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero, build: (_) => pw.Image(pw.MemoryImage(png))));
    }
    final dir = await getApplicationDocumentsDirectory();
    return File(p.join(dir.path, 'invoice-${widget.id}.pdf')).writeAsBytes(await doc.save());
  }

  Future<void> send() async {
    final token = await getSetting('token') ?? '';
    if (!mounted) return;
    if (token.isEmpty) return say(context, 'اول توکن بازوی بله را در تنظیمات وارد کنید.');
    if (lines.isEmpty) return say(context, 'پیش‌فاکتور خالی است.');
    if (lines.any((l) => (l['base'] as num) == 0)) return say(context, 'قیمت بعضی ردیف‌ها وارد نشده است.');
    setState(() => busy = true);
    try {
      final api = 'https://tapi.bale.ai/bot$token';
      final res = await http.get(Uri.parse('$api/getUpdates')).timeout(const Duration(seconds: 20));
      final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map;
      if (body['ok'] != true) throw 'توکن پذیرفته نشد';
      for (final u in body['result'] as List) {
        final chat = (u as Map)['message']?['chat'];
        if (chat != null) {
          await db.rawInsert('INSERT OR REPLACE INTO chats(id, name) VALUES(?, ?)',
              ['${chat['id']}', '${chat['first_name'] ?? chat['title'] ?? chat['id']} ${chat['last_name'] ?? ''}']);
        }
      }
      final chats = await db.query('chats', orderBy: 'name');
      if (!mounted) return;
      if (chats.isEmpty) return say(context, 'هنوز کسی به بازو پیام نداده است.');
      final chat = await showDialog<Map<String, Object?>>(
          context: context,
          builder: (c) => SimpleDialog(title: const Text('تأیید و ارسال به:'), children: [
                for (final x in chats)
                  SimpleDialogOption(onPressed: () => Navigator.pop(c, x), child: Text('${x['name']}'))
              ]));
      if (chat == null) return;
      final file = await makePdf();
      final req = http.MultipartRequest('POST', Uri.parse('$api/sendDocument'))
        ..fields['chat_id'] = '${chat['id']}'
        ..files.add(await http.MultipartFile.fromPath('document', file.path));
      final sent = await req.send().timeout(const Duration(seconds: 60));
      final answer = jsonDecode(await sent.stream.bytesToString()) as Map;
      if (answer['ok'] != true) throw '${answer['description']}';
      if (mounted) await sentMark(context, 'برای ${chat['name']} ارسال شد.');
    } catch (e) {
      // متن خطا ممکن است نشانی حاوی توکن داشته باشد
      if (mounted) say(context, e is String ? 'ارسال نشد: $e' : 'ارسال نشد. اینترنت را بررسی کنید.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('پیش‌فاکتور ${widget.id}'), actions: [
          IconButton(
              tooltip: 'دیدن PDF',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: () {
                if (lines.isEmpty) return say(context, 'پیش‌فاکتور خالی است.');
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => Scaffold(
                            appBar: AppBar(title: const Text('پیش‌نمایش')),
                            body: PdfPreview(
                                build: (_) async => (await makePdf()).readAsBytes(),
                                canChangePageFormat: false,
                                canChangeOrientation: false,
                                canDebug: false))));
              }),
          TextButton.icon(
              icon: const Icon(Icons.check),
              label: const Text('ثبت'),
              onPressed: () {
                changed();
                say(context, 'پیش‌فاکتور ثبت شد.');
                Navigator.pop(context);
              }),
        ]),
        bottomNavigationBar: SafeArea(
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    TweenAnimationBuilder<double>(
                        key: ValueKey(total(inv)),
                        tween: Tween(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 700),
                        curve: Curves.easeOut,
                        builder: (_, v, __) => SizedBox(width: 56, height: 56, child: CustomPaint(painter: Ring(v, turn: -1.571)))),
                    const SizedBox(width: 14),
                    Flexible(
                        child: Text('جمع کل: ${money(total(inv))} ریال', style: Theme.of(context).textTheme.titleLarge)),
                  ]),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                      onPressed: busy ? null : send,
                      icon: const Icon(Icons.send),
                      label: Text(busy ? 'صبر کنید…' : 'ساخت PDF و ارسال با بله')),
                ]))),
        body: ListView(padding: const EdgeInsets.all(8), children: [
          PageHero(Icons.edit_note, 'جمع این پیش‌فاکتور', value: total(inv), unit: 'ریال'),
          input(inv, 'buyer', 'نام خریدار', changed),
          input(inv, 'phone', 'تلفن', changed),
          input(inv, 'address', 'نشانی', changed),
          input(inv, 'percent', 'درصد افزایش (برای کاهش، منفی)', changed),
          SwitchListTile(
              title: const Text('گرد کردن رو به بالا تا ۵۰۰ ریال'),
              value: inv['round'] == true,
              onChanged: (v) {
                inv['round'] = v;
                changed();
              }),
          TextField(controller: search, decoration: const InputDecoration(labelText: 'جست‌وجوی کالا'), onChanged: find),
          for (final f in found)
            ListTile(
                title: Text('${f['name']}'),
                subtitle: Text(money(f['price'] as num)),
                onTap: () => add('${f['name']}', f['price'] as num, false)),
          TextButton(
              onPressed: () => add(search.text, 0, true),
              child: const Text('افزودن ردیف دستی (کالای خارج از لیست)')),
          for (final l in lines.cast<Map>())
            Enter(
                1,
                key: ValueKey(l['key']),
                Card(child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(children: [
                      if (l['manual'] == true) ...[
                        input(l, 'name', 'نام کالا', changed),
                        input(l, 'price', 'قیمت واحد (ریال)', () {
                          l['base'] = number('${l['price']}');
                          changed();
                        }),
                      ] else
                        Text('${l['name']}  |  ${money(unitPrice(l, inv))}'),
                      Row(children: [
                        Expanded(child: input(l, 'qty', 'تعداد', changed)),
                        Expanded(child: input(l, 'unit', 'واحد', changed)),
                        Expanded(child: input(l, 'discount', 'تخفیف (ریال)', changed)),
                        IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () {
                              lines.remove(l);
                              changed();
                            }),
                      ]),
                      Text('مبلغ: ${money(lineTotal(l, inv))}'),
                    ])))),
          input(inv, 'note', 'توضیحات', changed, lines: 2),
        ]),
      );
}
