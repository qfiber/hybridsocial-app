import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Signing in on Linux and Windows. The browser comes back through the same
/// address as on phones, com.qfiber.hybridsocial://oauth: a localhost address
/// in the sign-in link is refused by the firewall in front of some servers.
///
/// The system opens such a link by starting the app a second time with it.
/// That second one hands the link to the one that waits, and ends ([handOver],
/// called first thing in main).
class DesktopSignIn {
  static const scheme = 'com.qfiber.hybridsocial';
  static const _port = 43823;
  static void Function()? _cancel;

  /// Opens [url] in the browser, and returns the address it came back to.
  /// Anything that arrives without [state] is not an answer to this request.
  static Future<String> authenticate(
    Uri url, {
    required String state,
    Duration timeout = const Duration(minutes: 10),
    @visibleForTesting Future<void> Function()? registerScheme,
    @visibleForTesting Future<bool> Function(Uri url)? open,
  }) async {
    cancel();
    final done = Completer<String>();
    void stop() {
      if (!done.isCompleted) done.completeError(PlatformException(code: 'CANCELED', message: 'canceled'));
    }

    _cancel = stop;
    ServerSocket? server;
    final timer = Timer(timeout, stop);
    // Canceled while still getting ready: nobody is listening yet.
    done.future.ignore();
    try {
      await (registerScheme ?? register)();
      server = await _bind();
      server.listen((client) async {
        try {
          final link = await _read(client);
          if (Uri.tryParse(link)?.queryParameters['state'] == state && !done.isCompleted) done.complete(link);
        } catch (_) {
          // Not from us.
        } finally {
          client.destroy();
        }
      });
      if (!done.isCompleted && !await (open ?? (u) => launchUrl(u, mode: LaunchMode.externalApplication))(url)) {
        throw PlatformException(code: 'NO_BROWSER', message: 'No browser could be opened');
      }
      return await done.future;
    } finally {
      timer.cancel();
      await server?.close();
      if (_cancel == stop) _cancel = null;
    }
  }

  /// Gives up on the sign-in under way, such as when its page was closed.
  static void cancel() => _cancel?.call();

  /// The attempt before this one may still be letting go of the port.
  static Future<ServerSocket> _bind() async {
    for (var i = 0;; i++) {
      try {
        return await ServerSocket.bind(InternetAddress.loopbackIPv4, _port);
      } on SocketException {
        if (i == 5) rethrow;
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  static Future<String> _read(Socket client) async {
    final bytes = <int>[];
    await for (final part in client.timeout(const Duration(seconds: 5))) {
      bytes.addAll(part);
      if (bytes.length > 16384) throw const FormatException('too long');
      if (part.contains(10)) break;
    }
    final link = utf8.decode(bytes).trim();
    if (!link.startsWith('$scheme:')) throw const FormatException('not our address');
    return link;
  }

  /// Whether [args] were a link for an app that is waiting for it, and it has it now.
  static Future<bool> handOver(List<String> args) async {
    final link = args.where((a) => a.startsWith('$scheme:')).firstOrNull;
    if (link == null) return false;
    try {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, _port, timeout: const Duration(seconds: 2));
      socket.write('$link\n');
      await socket.flush();
      await socket.close();
      return true;
    } on SocketException {
      return false; // nobody is signing in: start as usual
    }
  }

  /// Tells the system that this program opens our links, for this user.
  static Future<void> register() async {
    try {
      if (Platform.isWindows) {
        await registerWindows(Platform.resolvedExecutable);
      } else {
        final env = Platform.environment;
        await registerLinux(env['APPIMAGE'] ?? Platform.resolvedExecutable, env['XDG_DATA_HOME'] ?? '${env['HOME']}/.local/share');
      }
    } catch (e) {
      // It may be known already, and the browser says so if it isn't.
      debugPrint('link registration: $e');
    }
  }

  @visibleForTesting
  static Future<void> registerWindows(String program) async {
    const key = 'HKCU\\Software\\Classes\\$scheme';
    for (final args in [
      [key, '/ve', '/d', 'URL:HybridSocial'],
      [key, '/v', 'URL Protocol', '/d', ''],
      ['$key\\shell\\open\\command', '/ve', '/d', '"$program" "%1"'],
    ]) {
      final r = await Process.run('reg', ['add', ...args, '/f']);
      if (r.exitCode != 0) throw ProcessException('reg', args, '${r.stderr}', r.exitCode);
    }
  }

  /// The .deb's own desktop file says it already; an AppImage or an unpacked
  /// build gets one that menus don't show.
  @visibleForTesting
  static Future<void> registerLinux(String program, String dataHome, {Map<String, String>? environment}) async {
    var id = '$scheme.desktop';
    final own = File('$dataHome/applications/$scheme.link.desktop');
    if (program.startsWith('/usr/')) {
      if (own.existsSync()) own.deleteSync();
    } else {
      id = '$scheme.link.desktop';
      own.parent.createSync(recursive: true);
      own.writeAsStringSync('[Desktop Entry]\nType=Application\nName=HybridSocial\nExec=${execQuote(program)} %u\n'
          'Terminal=false\nNoDisplay=true\nMimeType=x-scheme-handler/$scheme;\n');
    }
    final r = await Process.run('xdg-mime', ['default', id, 'x-scheme-handler/$scheme'], environment: environment);
    if (r.exitCode != 0) throw ProcessException('xdg-mime', [id], '${r.stderr}', r.exitCode);
  }

  /// [path] as one word of a desktop file's Exec line.
  @visibleForTesting
  static String execQuote(String path) {
    // xdg-mime doesn't find a program whose plain path is in quotes.
    if (RegExp(r'^[\w/.,+@:-]+$').hasMatch(path)) return path;
    final quoted = path.replaceAllMapped(RegExp(r'["`$\\]'), (m) => '\\${m[0]}').replaceAll('%', '%%');
    // Backslashes are read once more as part of the file's own syntax.
    return '"${quoted.replaceAll('\\', '\\\\')}"';
  }
}
