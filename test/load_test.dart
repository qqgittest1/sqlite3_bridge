import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:sqlite3_bridge/index.dart' as lib;
import 'package:test/test.dart';

void main() {
  test('loads native library', () {
    final versionPtr = lib.sqlite3_libversion();

    expect(versionPtr, isNot(nullptr));

    final versionString = versionPtr.cast<Utf8>().toDartString();

    expect(versionString, isNotEmpty);
  });
}
