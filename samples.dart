import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'invoice.dart';
import 'main.dart';

/// نمونه‌های آموزشی دست‌خط: عکس به همراه متن دقیق آن. روی همین گوشی می‌ماند.
Future<Directory> folder(String name) async =>
    Directory(p.join((await getApplicationDocumentsDirectory()).path, name)).create(recursive: true);

Future<List<File>> waiting() async => (await folder('samples'))
    .listSync()
    .whereType<File>()
    .where((f) => f.path.endsWith('.jpg'))
    .toList();

Future<void> saveSample(BuildContext context, File photo, String text) async {
  if (text.trim().isEmpty) return say(context, 'اول متن دقیق روی برگه را بنویسید.');
  final dir = await folder('samples');
  final name = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}');
  await photo.copy('$name.jpg');
  await File('$name.txt').writeAsString(text.trim());
  final count = (await waiting()).length;
  if (context.mounted) say(context, 'نمونه ذخیره شد. نمونه‌های ارسال‌نشده: $count');
}

Future<void> sendSamples(BuildContext context) async {
  final token = await getSetting('token') ?? '';
  final chats = await db.query('chats', orderBy: 'name');
  final files = await waiting();
  if (!context.mounted) return;
  if (token.isEmpty || chats.isEmpty) return say(context, 'اول یک بار پیش‌فاکتور را با بله ارسال کنید.');
  if (files.isEmpty) return say(context, 'نمونه ارسال‌نشده‌ای نیست.');
  final chat = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (c) => SimpleDialog(title: Text('ارسال ${files.length} نمونه به (فقط حساب خودتان):'), children: [
            for (final x in chats)
              SimpleDialogOption(onPressed: () => Navigator.pop(c, x), child: Text('${x['name']}'))
          ]));
  if (chat == null) return;
  final sent = await folder('samples_sent');
  var ok = 0;
  try {
    for (final file in files) {
      final note = File(p.setExtension(file.path, '.txt'));
      final caption = await note.readAsString();
      final req = http.MultipartRequest('POST', Uri.parse('https://tapi.bale.ai/bot$token/sendDocument'))
        ..fields['chat_id'] = '${chat['id']}'
        ..fields['caption'] = caption.length > 1000 ? caption.substring(0, 1000) : caption
        ..files.add(await http.MultipartFile.fromPath('document', file.path));
      final res = await req.send().timeout(const Duration(seconds: 60));
      if (jsonDecode(await res.stream.bytesToString())['ok'] != true) break;
      await file.rename(p.join(sent.path, p.basename(file.path)));
      await note.rename(p.join(sent.path, p.basename(note.path)));
      ok++;
    }
  } catch (_) {}
  if (context.mounted) say(context, '$ok از ${files.length} نمونه ارسال شد.');
}
