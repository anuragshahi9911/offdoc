import 'dart:isolate';

enum DiffOp { same, added, removed }

class DiffLine {
  const DiffLine(this.op, this.text);
  final DiffOp op;
  final String text;
}

/// Line-by-line differences between two texts (longest common subsequence), run off the UI thread.
Future<List<DiffLine>> diffLines(String a, String b) => Isolate.run(() {
      List<String> lines(String s) => s.replaceAll('\u000C', '\n').split('\n').map((l) => l.trimRight()).where((l) => l.trim().isNotEmpty).toList();
      final x = lines(a), y = lines(b);
      // Common start and end are cheap to strip and keep the table small.
      var pre = 0;
      while (pre < x.length && pre < y.length && x[pre] == y[pre]) {
        pre++;
      }
      var suf = 0;
      while (suf < x.length - pre && suf < y.length - pre && x[x.length - 1 - suf] == y[y.length - 1 - suf]) {
        suf++;
      }
      final xs = x.sublist(pre, x.length - suf), ys = y.sublist(pre, y.length - suf);
      final out = <DiffLine>[for (final l in x.take(pre)) DiffLine(DiffOp.same, l)];
      if (xs.length * ys.length > 9000000) {
        // Too big to align: report the middle as replaced.
        out.addAll([for (final l in xs) DiffLine(DiffOp.removed, l), for (final l in ys) DiffLine(DiffOp.added, l)]);
      } else {
        final n = xs.length, m = ys.length;
        final t = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
        for (var i = n - 1; i >= 0; i--) {
          for (var j = m - 1; j >= 0; j--) {
            t[i][j] = xs[i] == ys[j] ? t[i + 1][j + 1] + 1 : (t[i + 1][j] >= t[i][j + 1] ? t[i + 1][j] : t[i][j + 1]);
          }
        }
        var i = 0, j = 0;
        while (i < n && j < m) {
          if (xs[i] == ys[j]) {
            out.add(DiffLine(DiffOp.same, xs[i++]));
            j++;
          } else if (t[i + 1][j] >= t[i][j + 1]) {
            out.add(DiffLine(DiffOp.removed, xs[i++]));
          } else {
            out.add(DiffLine(DiffOp.added, ys[j++]));
          }
        }
        while (i < n) {
          out.add(DiffLine(DiffOp.removed, xs[i++]));
        }
        while (j < m) {
          out.add(DiffLine(DiffOp.added, ys[j++]));
        }
      }
      out.addAll([for (final l in x.sublist(x.length - suf)) DiffLine(DiffOp.same, l)]);
      return out;
    });
