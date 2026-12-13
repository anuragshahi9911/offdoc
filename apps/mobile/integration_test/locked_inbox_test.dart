// A password-protected PDF opened in OffDoc should offer Remove password first.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/core/native.dart';
import 'package:offdoc/main.dart';
import 'package:offdoc/ui/common.dart';
import 'package:offdoc/ui/home.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('locked PDF puts Remove password first', (tester) async {
    await Store.init();
    final dir = await Store.scratch();
    final plain = p.join(dir.path, 'Bank statement.pdf');
    await File(plain).writeAsBytes(await (pw.Document()..addPage(pw.Page(build: (_) => pw.Text('Statement')))).save());
    final locked = await Native.instance.protect(plain, 'pass123', p.join(dir.path, 'Locked statement.pdf'));

    await tester.pumpWidget(const OffDocApp());
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(HomeShell));
    showInbox(ctx, [locked]);
    for (var i = 0; i < 30 && find.text('This PDF needs a password to open.').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('This PDF needs a password to open.'), findsOneWidget);
    final first = tester.widgetList<ToolRow>(find.descendant(of: find.byType(InboxSheet), matching: find.byType(ToolRow))).first;
    expect(first.title, 'Remove password');

    // An ordinary PDF gets no lock note.
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    showInbox(ctx, [plain]);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('This PDF needs a password to open.'), findsNothing);
  });
}
