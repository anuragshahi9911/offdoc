import 'package:flutter_test/flutter_test.dart';
import 'package:offdoc/tools/pdf_more.dart';

void main() {
  test('form field names read like words', () {
    expect(fieldLabel('full_name'), 'Full name');
    expect(fieldLabel('applicant.dateOfBirth'), 'Date of birth');
    expect(fieldLabel('city[0]'), 'City');
    expect(fieldLabel('PIN-code'), 'Pin code');
    expect(fieldLabel('___'), '___');
  });

  test('PDF dates read like dates', () {
    expect(readableDate('2026-12-12T22:12:57+05:30'), matches(RegExp(r'^1[23] Dec 2026, \d\d:\d\d$')));
    expect(readableDate('D:20261212'), 'D:20261212');
  });
}
