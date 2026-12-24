import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/updates.dart';
import '../l10n/strings.dart';
import 'forms.dart';
import 'widgets.dart';

/// The About page's updates: stable and test versions, each switchable,
/// looking now, downloading with its progress, and installing.
class UpdatesSection extends StatelessWidget {
  final Updates updates;
  const UpdatesSection({super.key, required this.updates});

  static String mb(int bytes) => (bytes / (1 << 20)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    if (!updates.offered) return const SizedBox.shrink();
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final u = updates;
        final r = u.found;
        final busy = u.step == UpdateStep.checking || u.step == UpdateStep.downloading || u.step == UpdateStep.installing;
        return FormSection(title: s('updates.title'), hint: s('updates.hint'), children: [
          SwitchListTile(
            secondary: const Icon(Symbols.verified),
            title: Text(s('updates.stable')),
            subtitle: Text(s('updates.stable_desc')),
            value: u.stable,
            onChanged: busy ? null : u.setStable,
          ),
          SwitchListTile(
            secondary: const Icon(Symbols.science),
            title: Text(s('updates.beta')),
            subtitle: Text(s('updates.beta_desc')),
            value: u.beta,
            onChanged: busy ? null : u.setBeta,
          ),
          if (!u.stable && !u.beta)
            ListTile(leading: const Icon(Symbols.notifications_off), title: Text(s('updates.off')))
          else ...[
            ListTile(
              leading: switch (u.step) {
                UpdateStep.checking => const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
                UpdateStep.upToDate => Icon(Symbols.check_circle, color: cs.primary),
                UpdateStep.failed => Icon(Symbols.error, color: cs.error),
                UpdateStep.idle => const Icon(Symbols.update),
                _ => Icon(Symbols.new_releases, color: cs.primary),
              },
              title: Text(switch (u.step) {
                UpdateStep.idle => s('updates.check'),
                UpdateStep.checking => s('updates.checking'),
                UpdateStep.upToDate => s('updates.latest'),
                UpdateStep.failed => s('updates.failed_${_known(u.error)}'),
                _ => s.f(r?.stable ?? true ? 'updates.available_stable' : 'updates.available_beta', {'version': '${r?.version}'}),
              }),
              subtitle: r != null && u.file != null && u.step != UpdateStep.upToDate ? Text(s.f('updates.size', {'mb': mb(u.file!.size)})) : null,
              trailing: switch (u.step) {
                UpdateStep.idle || UpdateStep.upToDate => TextButton(onPressed: u.check, child: Text(s('updates.check_now'))),
                UpdateStep.failed when r == null => TextButton(onPressed: u.check, child: Text(s('retry'))),
                _ => null,
              },
            ),
            if (u.step == UpdateStep.downloading)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(spacing: 12, children: [
                  Expanded(child: LinearProgressIndicator(value: u.progress, borderRadius: BorderRadius.circular(4))),
                  Text(s.f('updates.progress', {'got': mb(u.got), 'total': mb(u.total)}), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                  IconButton(tooltip: s('cancel'), icon: const Icon(Symbols.close), onPressed: u.cancel),
                ]),
              ),
            if (r != null && u.file != null && u.step != UpdateStep.upToDate && u.step != UpdateStep.checking)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  if (u.step == UpdateStep.available || (u.step == UpdateStep.failed && u.readyPath == null))
                    FilledButton.icon(
                      icon: const Icon(Symbols.download),
                      // A download that broke off goes on from where it stopped.
                      label: Text(u.got > 0 && u.got < u.total ? s.f('updates.resume', {'mb': mb(u.got)}) : s('updates.download')),
                      onPressed: u.download,
                    ),
                  if (u.readyPath != null && u.step != UpdateStep.downloading)
                    FilledButton.icon(
                      icon: Icon(u.kind == InstallKind.manual ? Symbols.folder_open : Symbols.install_mobile),
                      label: Text(s(u.kind == InstallKind.manual ? 'updates.show_file' : 'updates.install')),
                      onPressed: u.step == UpdateStep.installing ? null : () => _install(context),
                    ),
                  if (r.page.isNotEmpty)
                    OutlinedButton.icon(
                      icon: const Icon(Symbols.description),
                      label: Text(s('updates.whats_new')),
                      onPressed: () => launchUrl(Uri.parse(r.page), mode: LaunchMode.externalApplication),
                    ),
                ]),
              ),
          ],
        ]);
      },
    );
  }

  static const _errors = {'network', 'checksum', 'cancelled', 'signature', 'not-newer', 'other-app', 'cancelled', 'install', 'permission'};
  static String _known(String? e) => _errors.contains(e) ? e! : 'network';

  Future<void> _install(BuildContext context) async {
    final s = S.of(context);
    final r = await updates.install();
    if (!context.mounted) return;
    if (r == 'permission') toast(context, s('updates.permission'));
  }

  /// At start-up, once a day: tells of a new version, and once that stable
  /// versions have begun and test ones can be turned off.
  static Future<void> atStart(BuildContext context, VoidCallback openAbout) async {
    final u = Updates.instance;
    if (!u.offered) return;
    final r = await u.autoCheck();
    if (!context.mounted) return;
    final s = S.of(context);
    if (await u.shouldTellStable() && context.mounted) {
      await u.toldStable();
      if (!context.mounted) return;
      final stop = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Symbols.verified),
          title: Text(s('updates.stable_out_title')),
          content: Text(s('updates.stable_out')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(s('updates.keep_beta'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(s('updates.stop_beta'))),
          ],
        ),
      );
      if (stop == true) {
        await u.setBeta(false);
        await u.check();
      }
      if (!context.mounted) return;
    }
    if (r != null && u.found != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(s.f(u.found!.stable ? 'updates.available_stable' : 'updates.available_beta', {'version': '${u.found!.version}'})),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(label: s('updates.see'), onPressed: openAbout),
      ));
    }
  }
}
