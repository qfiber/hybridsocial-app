import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A version as the releases are tagged: 0.1.0-beta.13, v1.0.0.
@immutable
class Version implements Comparable<Version> {
  final int major, minor, patch;

  /// What follows the "-": empty for a stable version.
  final List<Object> pre;
  const Version(this.major, this.minor, this.patch, [this.pre = const []]);

  static final _form = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+.*)?$');

  static Version? parse(String s) {
    final m = _form.firstMatch(s.trim());
    if (m == null) return null;
    return Version(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), [
      for (final p in (m[4] ?? '').split('.'))
        if (p.isNotEmpty) int.tryParse(p) ?? p,
    ]);
  }

  bool get stable => pre.isEmpty;

  /// As semantic versioning orders them: 1.0.0-beta.2 < 1.0.0-beta.10 < 1.0.0.
  @override
  int compareTo(Version o) {
    for (final (a, b) in [(major, o.major), (minor, o.minor), (patch, o.patch)]) {
      if (a != b) return a.compareTo(b);
    }
    if (pre.isEmpty || o.pre.isEmpty) return pre.isEmpty == o.pre.isEmpty ? 0 : (pre.isEmpty ? 1 : -1);
    for (var i = 0; i < pre.length && i < o.pre.length; i++) {
      final a = pre[i], b = o.pre[i];
      if (a is int && b is int) {
        if (a != b) return a.compareTo(b);
      } else if (a is int) {
        return -1;
      } else if (b is int) {
        return 1;
      } else if (a != b) {
        return (a as String).compareTo(b as String);
      }
    }
    return pre.length.compareTo(o.pre.length);
  }

  bool operator >(Version o) => compareTo(o) > 0;

  @override
  bool operator ==(Object o) => o is Version && compareTo(o) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, Object.hashAll(pre));

  @override
  String toString() => '$major.$minor.$patch${pre.isEmpty ? '' : '-${pre.join('.')}'}';
}

class ReleaseAsset {
  final String name, url;
  final int size;
  const ReleaseAsset(this.name, this.url, this.size);
}

class Release {
  final Version version;
  final String tag, notes, page;
  final List<ReleaseAsset> assets;
  const Release({required this.version, required this.tag, this.notes = '', this.page = '', this.assets = const []});

  bool get stable => version.stable;

  ReleaseAsset? asset(String name) => assets.where((a) => a.name == name).firstOrNull;

  /// From GitHub's list; drafts, odd tags and releases without checksums are left out.
  static List<Release> listFrom(Object? json) => [
        for (final r in json is List ? json : const [])
          if (r is Map && r['draft'] != true)
            if (Version.parse('${r['tag_name']}') case final v?)
              Release(
                version: v,
                tag: '${r['tag_name']}',
                notes: '${r['body'] ?? ''}',
                page: '${r['html_url'] ?? ''}',
                assets: [
                  for (final a in r['assets'] is List ? r['assets'] as List : const [])
                    if (a is Map && a['name'] is String && a['browser_download_url'] is String)
                      ReleaseAsset(a['name'], a['browser_download_url'], a['size'] is int ? a['size'] : 0),
                ],
              ),
      ];
}

/// How this copy was put on the computer or phone, so how it is updated.
enum InstallKind {
  /// Android: the APK for this phone's processor, installed by Android after the person agrees.
  apk,

  /// GNU/Linux AppImage: the file replaces itself.
  appImage,

  /// GNU/Linux .deb: the system's package manager, after the person's password.
  deb,

  /// Windows installer: run quietly; it starts the app again.
  windowsSetup,

  /// Windows portable folder, or anything else: the file is downloaded and its folder shown.
  manual,

  /// iPhone, Mac, a store's copy: no updates from here.
  none,
}

enum UpdateStep { idle, checking, upToDate, available, downloading, ready, installing, failed }

/// Updates from the project's GitHub releases for the copies that don't come
/// from a store, after GT-SHARIK's updater (docs/UPDATES.md):
///
///  * only GitHub is asked, and nothing about the person is sent;
///  * two kinds, each switchable: stable versions and test versions;
///  * a download that breaks off goes on from where it stopped, now or later;
///  * nothing is installed unless its SHA-256 is the one in the release's
///    SHA256SUMS.txt; on Android also the same app, signed with the same key,
///    and newer.
///
/// A store's copy is built with --dart-define=NO_UPDATES=true.
class Updates extends ChangeNotifier {
  Updates({http.Client? client, String? current, InstallKind? kind, Future<String> Function()? abi, Future<Directory> Function()? dir})
      : _http = client ?? http.Client(),
        _current = current,
        _kind = kind,
        _abi = abi,
        _dirFor = dir;

  static final instance = Updates();

  static const inThisBuild = !bool.fromEnvironment('NO_UPDATES');
  static const repo = 'qfiber/hybridsocial-app';
  static const _hosts = {'api.github.com', 'github.com', 'objects.githubusercontent.com', 'release-assets.githubusercontent.com'};
  static const _channel = MethodChannel('hybridsocial/updates');

  final http.Client _http;
  final String? _current;
  InstallKind? _kind;
  final Future<String> Function()? _abi;
  final Future<Directory> Function()? _dirFor;

  /// The running version; set by the app at start-up.
  static String appVersion = '0.0.0';

  bool stable = true, beta = true;
  UpdateStep step = UpdateStep.idle;
  Release? found;
  ReleaseAsset? file;
  int got = 0, total = 0;
  String? error;

  /// A stable version has come out: the person may want to stop test versions.
  bool stableSeen = false;
  String? _ready;
  bool _cancel = false;

  Version get current => Version.parse(_current ?? appVersion) ?? const Version(0, 0, 0);
  double? get progress => total > 0 ? (got / total).clamp(0.0, 1.0) : null;
  String? get readyPath => _ready;

  InstallKind get kind => _kind ??= _detect();

  static InstallKind _detect() {
    if (!inThisBuild || kIsWeb) return InstallKind.none;
    if (Platform.isAndroid) return InstallKind.apk;
    if (Platform.isLinux) {
      if ((Platform.environment['APPIMAGE'] ?? '').isNotEmpty) return InstallKind.appImage;
      if (File('/var/lib/dpkg/info/hybridsocial.list').existsSync()) return InstallKind.deb;
      return InstallKind.manual;
    }
    if (Platform.isWindows) {
      // Inno Setup leaves its uninstaller beside the program; the portable zip doesn't.
      final dir = File(Platform.resolvedExecutable).parent;
      return File('${dir.path}\\unins000.exe').existsSync() ? InstallKind.windowsSetup : InstallKind.manual;
    }
    return InstallKind.none;
  }

  bool get offered => kind != InstallKind.none;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    stable = p.getBool('updates.stable') ?? true;
    beta = p.getBool('updates.beta') ?? true;
    notifyListeners();
  }

  Future<void> setStable(bool on) async {
    stable = on;
    (await SharedPreferences.getInstance()).setBool('updates.stable', on);
    _forget();
  }

  Future<void> setBeta(bool on) async {
    beta = on;
    (await SharedPreferences.getInstance()).setBool('updates.beta', on);
    _forget();
  }

  void _forget() {
    if (step != UpdateStep.downloading && step != UpdateStep.installing) {
      found = null;
      file = null;
      step = UpdateStep.idle;
    }
    notifyListeners();
  }

  // ---- Asking GitHub ---------------------------------------------------------

  /// Gets [url], following redirects only to GitHub's own hosts.
  Future<http.StreamedResponse> _get(String url, {Map<String, String> headers = const {}}) async {
    var u = Uri.parse(url);
    for (var hop = 0; hop < 6; hop++) {
      if (u.scheme != 'https' || !_hosts.contains(u.host)) throw UpdateError('host');
      final r = http.Request('GET', u)
        ..followRedirects = false
        ..headers.addAll({
          'User-Agent': 'HybridSocial-updater',
          'Accept': u.host == 'api.github.com' ? 'application/vnd.github+json' : 'application/octet-stream',
          ...headers,
        });
      final res = await _http.send(r).timeout(const Duration(seconds: 30));
      if (res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400)) {
        final to = res.headers['location'];
        await res.stream.drain<void>();
        if (to == null) throw UpdateError('redirect');
        u = u.resolve(to);
        continue;
      }
      return res;
    }
    throw UpdateError('redirect');
  }

  Future<String> _text(String url) async {
    final r = await _get(url);
    if (r.statusCode != 200) {
      await r.stream.drain<void>();
      throw UpdateError('http ${r.statusCode}');
    }
    final bytes = await r.stream.toBytes();
    if (bytes.length > 4 << 20) throw UpdateError('size');
    return utf8.decode(bytes);
  }

  /// The release file for this copy, by the names packaging gives them.
  Future<ReleaseAsset?> assetFor(Release r) async {
    final v = r.version;
    return switch (kind) {
      InstallKind.apk => r.asset('HybridSocial-$v-${await (_abi ?? _deviceAbi)()}.apk') ?? r.asset('HybridSocial-$v-arm64-v8a.apk'),
      InstallKind.appImage => r.asset('HybridSocial-$v-x86_64.AppImage'),
      InstallKind.deb => r.asset('HybridSocial-$v-amd64.deb'),
      InstallKind.windowsSetup => r.asset('HybridSocial-$v-windows-x64-setup.exe'),
      InstallKind.manual when !kIsWeb && Platform.isWindows => r.asset('HybridSocial-$v-windows-x64.zip'),
      InstallKind.manual => r.asset('HybridSocial-$v-x86_64.AppImage'),
      InstallKind.none => null,
    };
  }

  static Future<String> _deviceAbi() async => await _channel.invokeMethod<String>('abi') ?? 'arm64-v8a';

  /// Looks for a newer version of the kinds the person wants. [releases] is
  /// for tests: GitHub's answer.
  Future<Release?> check({Object? releases}) async {
    if (!offered || step == UpdateStep.downloading || step == UpdateStep.installing) return found;
    if (!stable && !beta) {
      step = UpdateStep.idle;
      notifyListeners();
      return null;
    }
    step = UpdateStep.checking;
    error = null;
    notifyListeners();
    try {
      final list = Release.listFrom(releases ?? jsonDecode(await _text('https://api.github.com/repos/$repo/releases?per_page=20')));
      stableSeen = list.any((r) => r.stable);
      Release? best;
      ReleaseAsset? bestFile;
      for (final r in list) {
        if (r.stable ? !stable : !beta) continue;
        if (!(r.version > current) || (best != null && !(r.version > best.version))) continue;
        if (r.asset('SHA256SUMS.txt') == null) continue;
        final a = await assetFor(r);
        if (a == null) continue;
        best = r;
        bestFile = a;
      }
      found = best;
      file = bestFile;
      step = best == null ? UpdateStep.upToDate : UpdateStep.available;
      // What an earlier run downloaded, all of it or part; not knowing is no failure.
      if (best != null) await _findReady().catchError((_) {});
      return best;
    } catch (e) {
      step = UpdateStep.failed;
      error = e is UpdateError ? e.code : 'network';
      return null;
    } finally {
      notifyListeners();
    }
  }

  /// Once a day at most, at start-up, when the person hasn't turned both off.
  Future<Release?> autoCheck() async {
    if (!offered || (!stable && !beta)) return null;
    final p = await SharedPreferences.getInstance();
    final last = DateTime.fromMillisecondsSinceEpoch(p.getInt('updates.checked') ?? 0);
    if (DateTime.now().difference(last) < const Duration(hours: 20)) return null;
    final r = await check();
    if (step != UpdateStep.failed) await p.setInt('updates.checked', DateTime.now().millisecondsSinceEpoch);
    return r;
  }

  /// Whether to tell the person, once, that stable versions have begun and
  /// test versions can be turned off.
  Future<bool> shouldTellStable() async {
    if (!stableSeen || !beta) return false;
    final p = await SharedPreferences.getInstance();
    return !(p.getBool('updates.toldStable') ?? false);
  }

  Future<void> toldStable() async => (await SharedPreferences.getInstance()).setBool('updates.toldStable', true);

  // ---- Downloading -------------------------------------------------------------

  Future<Directory> _dir() async {
    if (_dirFor != null) return _dirFor();
    final base = !kIsWeb && Platform.isAndroid ? await getApplicationCacheDirectory() : await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}updates');
    await d.create(recursive: true);
    return d;
  }

  /// A file of this version already downloaded and checked: ready to install.
  Future<void> _findReady() async {
    final f = file;
    if (f == null) return;
    final done = File('${(await _dir()).path}${Platform.pathSeparator}${f.name}');
    final part = File('${done.path}.part');
    total = f.size;
    if (await done.exists() && await done.length() == f.size) {
      _ready = done.path;
      got = f.size;
      step = UpdateStep.ready;
    } else {
      _ready = null;
      got = await part.exists() ? await part.length() : 0;
    }
  }

  void cancel() => _cancel = true;

  /// Downloads [file], going on from what a broken download left; tries
  /// again by itself a few times when the connection drops. Then checks it
  /// against SHA256SUMS.txt.
  Future<void> download() async {
    final f = file, r = found;
    if (f == null || r == null || step == UpdateStep.downloading) return;
    step = UpdateStep.downloading;
    error = null;
    _cancel = false;
    total = f.size;
    notifyListeners();
    try {
      final want = _sumFor(await _text(r.asset('SHA256SUMS.txt')!.url), f.name);
      final dir = await _dir();
      // Older versions' files go: only this one is kept.
      await for (final e in dir.list()) {
        if (e is File && !e.path.endsWith(f.name) && !e.path.endsWith('${f.name}.part')) await e.delete().catchError((_) => e);
      }
      final done = File('${dir.path}${Platform.pathSeparator}${f.name}');
      final part = File('${done.path}.part');
      for (var attempt = 0;; attempt++) {
        try {
          await _fetch(f, part);
          break;
        } on UpdateError {
          rethrow;
        } catch (_) {
          if (_cancel || attempt >= 5) rethrow;
          // The connection dropped: wait a little, and go on from where it stopped.
          await Future<void>.delayed(Duration(seconds: 2 << attempt));
        }
      }
      if (_cancel) throw UpdateError('cancelled');
      final sha = (await sha256.bind(part.openRead()).first).toString();
      if (sha != want) {
        await part.delete();
        got = 0;
        throw UpdateError('checksum');
      }
      if (await done.exists()) await done.delete();
      await part.rename(done.path);
      _ready = done.path;
      step = UpdateStep.ready;
    } catch (e) {
      step = UpdateStep.failed;
      error = e is UpdateError ? e.code : 'network';
    } finally {
      notifyListeners();
    }
  }

  static String _sumFor(String sums, String name) {
    for (final line in const LineSplitter().convert(sums)) {
      final p = line.trim().split(RegExp(r'\s+'));
      if (p.length >= 2 && (p[1] == name || p[1] == '*$name') && RegExp(r'^[0-9a-f]{64}$').hasMatch(p[0])) return p[0];
    }
    throw UpdateError('checksum');
  }

  /// One go at the rest of the file: asks for what is missing, and adds it.
  Future<void> _fetch(ReleaseAsset f, File part) async {
    var have = await part.exists() ? await part.length() : 0;
    if (have > f.size) {
      await part.delete();
      have = 0;
    }
    got = have;
    notifyListeners();
    if (f.size > 0 && have == f.size) return;
    final res = await _get(f.url, headers: {if (have > 0) 'Range': 'bytes=$have-'});
    if (res.statusCode == 416) {
      // Nothing left to send: start again.
      await res.stream.drain<void>();
      await part.delete();
      throw const SocketException('range');
    }
    if (res.statusCode != 200 && res.statusCode != 206) {
      await res.stream.drain<void>();
      throw UpdateError('http ${res.statusCode}');
    }
    // 200: the server sends the whole file, so it is written again from the start.
    final append = res.statusCode == 206 && have > 0;
    if (!append) got = 0;
    final out = part.openWrite(mode: append ? FileMode.append : FileMode.write);
    var last = DateTime.now();
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 45))) {
        if (_cancel) break;
        out.add(chunk);
        got += chunk.length;
        if (DateTime.now().difference(last) > const Duration(milliseconds: 250)) {
          last = DateTime.now();
          notifyListeners();
        }
      }
    } finally {
      await out.flush();
      await out.close();
    }
    if (!_cancel && f.size > 0 && await part.length() < f.size) throw const SocketException('short');
  }

  // ---- Installing ---------------------------------------------------------------

  /// Puts the downloaded version in place. Returns what happened:
  /// ok (the app restarts, or Android asks the person), permission (Android
  /// wants "install unknown apps" for this app first), shown (the file's folder
  /// was opened), or an error code.
  Future<String> install() async {
    final path = _ready;
    if (path == null) return 'none';
    step = UpdateStep.installing;
    notifyListeners();
    try {
      final r = switch (kind) {
        InstallKind.apk => await _channel.invokeMethod<String>('install', {'path': path}) ?? 'failed',
        InstallKind.appImage => await _appImage(path),
        InstallKind.deb => await _deb(path),
        InstallKind.windowsSetup => await _windows(path),
        InstallKind.manual => await _show(path),
        InstallKind.none => 'none',
      };
      step = r == 'ok' || r == 'shown' ? UpdateStep.ready : (r == 'permission' ? UpdateStep.ready : UpdateStep.failed);
      if (step == UpdateStep.failed) error = r;
      return r;
    } on PlatformException catch (e) {
      step = UpdateStep.failed;
      error = e.code;
      return e.code;
    } catch (e) {
      step = UpdateStep.failed;
      error = 'install';
      return 'install';
    } finally {
      notifyListeners();
    }
  }

  Future<String> _appImage(String path) async {
    final target = Platform.environment['APPIMAGE']!;
    // The one before stays, to go back to by hand.
    await File(target).copy('${(await _dir()).parent.path}/previous.AppImage');
    final fresh = await File(path).copy('$target.new');
    await Process.run('chmod', ['755', fresh.path]);
    await fresh.rename(target);
    await File(path).delete();
    return _restart(target);
  }

  Future<String> _deb(String path) async {
    // The file goes to the shell as an argument, never inside the command text.
    // A half-finished earlier install is finished first.
    final r = await Process.run('pkexec', ['/bin/sh', '-c', 'dpkg --configure -a; DEBIAN_FRONTEND=noninteractive exec apt-get install -y "\$1"', 'sh', path]);
    if (r.exitCode == 126 || r.exitCode == 127) return 'cancelled';
    if (r.exitCode != 0) return 'install';
    await File(path).delete();
    return _restart('/usr/bin/hybridsocial');
  }

  Future<String> _windows(String path) async {
    // Quietly, for this person only; the installer closes this copy and starts the new one.
    await Process.start(path, ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS'], mode: ProcessStartMode.detached);
    Timer(const Duration(milliseconds: 500), () => exit(0));
    return 'ok';
  }

  Future<String> _show(String path) async {
    final dir = File(path).parent.path;
    if (Platform.isWindows) {
      await Process.start('explorer.exe', ['/select,', path], mode: ProcessStartMode.detached);
    } else {
      await Process.start('xdg-open', [dir], mode: ProcessStartMode.detached);
    }
    return 'shown';
  }

  /// Starts the new copy a moment after this one has gone.
  Future<String> _restart(String exe) async {
    final env = {...Platform.environment}..removeWhere((k, _) => RegExp(r'^(APPIMAGE|APPDIR|OWD|ARGV0)$').hasMatch(k));
    await Process.start('/bin/sh', ['-c', 'sleep 2; exec "\$0"', exe], mode: ProcessStartMode.detached, environment: env, includeParentEnvironment: false);
    Timer(const Duration(milliseconds: 300), () => exit(0));
    return 'ok';
  }
}

class UpdateError implements Exception {
  final String code;
  UpdateError(this.code);
  @override
  String toString() => 'UpdateError($code)';
}
