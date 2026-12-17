import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows runner retains 1280 by 720 minimum constraints', () {
    final String main = File('windows/runner/main.cpp').readAsStringSync();
    final String window = File('windows/runner/win32_window.cpp')
        .readAsStringSync();
    final String header = File('windows/runner/win32_window.h')
        .readAsStringSync();

    expect(main, contains('kMinimumWindowWidth'));
    expect(main, contains('kMinimumWindowHeight'));
    expect(header, contains('kMinimumWindowWidth = 1280'));
    expect(header, contains('kMinimumWindowHeight = 720'));
    expect(window, contains('WM_GETMINMAXINFO'));
    expect(window, contains('ptMinTrackSize'));
    expect(window, contains('FlutterDesktopGetDpiForMonitor'));
  });
}
