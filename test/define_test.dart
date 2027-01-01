import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:sqlite3_bridge/index.dart' as lib;
import 'package:test/test.dart';

void main() {
  test('compiled-in options match tool/defines.txt', () {
    final compileOptions = <String, String>{};
    var index = 0;
    while (true) {
      // sqlite3_compileoption_get возвращает строки без префикса SQLITE_
      final pointer = lib.sqlite3_compileoption_get(index);
      if (pointer == nullptr) {
        break;
      }
      final optionValue = pointer.cast<Utf8>().toDartString();
      final match = RegExp(r'^([^=]*)(?:=(.*))?$').firstMatch(optionValue);
      final key = match!.group(1)!;
      final value = match.group(2) ?? '1';
      compileOptions[key] = value;
      index++;
    }

    final expectedOptions = <String, String>{};
    for (final line in File('tool/defines.txt').readAsLinesSync()) {
      var define = line.split('#').first.trim();
      if (define.isEmpty) {
        continue;
      }
      define = define.replaceFirst('-DSQLITE_', '');
      final match = RegExp(r'^([^=]*)(?:=(.*))?$').firstMatch(define);
      final key = match!.group(1)!;
      final value = match.group(2) ?? '1';
      expectedOptions[key] = value;
    }

    final missing = <String>[];
    final different = <String>[];

    for (final expected in expectedOptions.entries) {
      final actual = compileOptions[expected.key];
      if (actual == null) {
        missing.add('- ${expected.key} (expected: ${expected.value})');
      } else if (actual != expected.value) {
        different.add(
          '- ${expected.key}: expected ${expected.value}, actual $actual',
        );
      }
    }

    if (missing.isEmpty && different.isEmpty) {
      return;
    }

    final message = StringBuffer();
    if (missing.isNotEmpty) {
      message
        ..writeln()
        ..writeln('Missing options:')
        ..writeln(missing.join('\n'));
    }
    if (different.isNotEmpty) {
      message
        ..writeln()
        ..writeln('Different options:')
        ..writeln(different.join('\n'));
    }

    fail(message.toString());
  });
}
