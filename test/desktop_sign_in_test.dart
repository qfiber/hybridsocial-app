import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/desktop_sign_in.dart';

void main() {
  final url = Uri.https('example.social', '/oauth/authorize');
  Future<void> nothing() async {}

  test('no server address is sent as the way back: firewalls refuse those', () {
    expect(redirectUri, 'com.qfiber.hybridsocial://oauth');
  });

  test('the second start hands its link to the one that waits; other links are ignored', () async {
    final got = await DesktopSignIn.authenticate(url, state: 'right', registerScheme: nothing, open: (_) async {
      expect(await DesktopSignIn.handOver(['$redirectUri?code=x&state=wrong']), isTrue);
      expect(await DesktopSignIn.handOver(['$redirectUri?code=abc&state=right']), isTrue);
      return true;
    });
    expect(Uri.parse(got).queryParameters['code'], 'abc');
  });

  test('an ordinary start, or a link nobody waits for, opens the app', () async {
    expect(await DesktopSignIn.handOver([]), isFalse);
    expect(await DesktopSignIn.handOver(['$redirectUri?code=x&state=y']), isFalse);
  });

  test('canceling ends the wait, and signing in again works at once', () async {
    final canceled = throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'CANCELED'));
    final first = DesktopSignIn.authenticate(url, state: 'a', registerScheme: nothing, open: (_) async => true);
    final firstEnds = expectLater(first, canceled);
    await Future.delayed(const Duration(milliseconds: 50));
    final second = DesktopSignIn.authenticate(url, state: 'b', registerScheme: nothing, open: (_) async => true);
    final secondEnds = expectLater(second, canceled);
    await firstEnds;
    await Future.delayed(const Duration(milliseconds: 300));
    DesktopSignIn.cancel();
    await secondEnds;
  });

  test('Linux: the system opens our links with this program', () async {
    expect(DesktopSignIn.execQuote(r'/a b/50%/$x'), r'"/a b/50%%/\\$x"');
    final home = Directory.systemTemp.createTempSync('links');
    addTearDown(() => home.deleteSync(recursive: true));
    final env = {'HOME': home.path, 'XDG_DATA_HOME': '${home.path}/data', 'XDG_CONFIG_HOME': '${home.path}/config', 'XDG_CURRENT_DESKTOP': 'X-Generic'};
    Directory('${home.path}/config').createSync();
    // A program that is there: links to a missing one go to the installed app.
    final program = File('${home.path}/HybridSocial.AppImage')..createSync(recursive: true);
    Process.runSync('chmod', ['+x', program.path]);
    await DesktopSignIn.registerLinux(program.path, '${home.path}/data', environment: env);
    final r = await Process.run('xdg-mime', ['query', 'default', 'x-scheme-handler/com.qfiber.hybridsocial'], environment: env);
    expect('${r.stdout}'.trim(), 'com.qfiber.hybridsocial.link.desktop');
  }, skip: !Platform.isLinux || !File('/usr/bin/xdg-mime').existsSync());

  test('Windows: the system opens our links with this program', () async {
    const program = r'C:\Program Files\HybridSocial\hybridsocial.exe';
    await DesktopSignIn.registerWindows(program);
    final r = await Process.run('reg', ['query', r'HKCU\Software\Classes\com.qfiber.hybridsocial\shell\open\command', '/ve']);
    expect('${r.stdout}', contains('"$program" "%1"'));
  }, skip: !Platform.isWindows);
}
