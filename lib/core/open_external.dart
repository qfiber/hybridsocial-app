import 'package:url_launcher/url_launcher.dart';

/// Web and mail addresses only. Links come from other people's posts, and
/// `file:`, `intent:` or another app's scheme would act on this device.
bool canOpenExternal(Uri u) =>
    (u.isScheme('https') || u.isScheme('http')) && u.host.isNotEmpty || u.isScheme('mailto');

/// Opens [u] in the browser or mail app; false when refused or nothing took it.
Future<bool> openExternal(Uri? u) async =>
    u != null && canOpenExternal(u) && await launchUrl(u, mode: LaunchMode.externalApplication);
