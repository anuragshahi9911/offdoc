import 'dart:io';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
Future<void> main(List<String> a) async {
  final doc = pw.Document();
  for (var i = 0; i < 3; i++) {
    doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4, build: (_) => pw.Column(children: [
      pw.Text('A page ${i + 1}', style: const pw.TextStyle(fontSize: 28)),
      pw.Text('The quick brown fox jumps over the lazy dog.'),
    ])));
  }
  await File(a[0]).writeAsBytes(await doc.save());
}
