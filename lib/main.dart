import 'dart:io';

import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/desktop_player.dart';
import 'core/desktop_sign_in.dart';
import 'core/feed_db.dart';
import 'core/image_cache.dart';
import 'core/notify.dart';
import 'core/updates.dart';
import 'l10n/strings.dart';
import 'state/app_state.dart';
import 'ui/desktop.dart';
import 'ui/guest.dart';
import 'ui/home_shell.dart';
import 'ui/rules.dart';
import 'ui/settings_screen.dart' show appVersion;
import 'ui/welcome_screen.dart';
import 'ui/widgets.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Started by the browser, with the answer for the window that is signing in.
  if (await DesktopSignIn.handOver(args)) exit(0);
  DesktopPlayer.register();
  await Notify.initLocal();
  // A UnifiedPush distributor may start us in the background just to
  // deliver a message: register the handlers, but don't draw a window.
  await Notify.initUnifiedPush(args);
  if (args.contains('--unifiedpush-bg')) return;

  await FeedDb.open();
  // Keep the image cache within 7 days / 500 MB; no need to wait for it.
  AppImageCache.trim();

  Updates.appVersion = appVersion;
  await Updates.instance.load();

  final state = AppState();
  await state.init();
  runApp(ChangeNotifierProvider.value(value: state, child: const HybridSocialApp()));
}

class HybridSocialApp extends StatelessWidget {
  const HybridSocialApp({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final brand = app.branding;
    return MaterialApp(
      title: app.server?.title ?? 'HybridSocial',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const AppScrollBehavior(),
      theme: brand.light(),
      darkTheme: brand.dark(),
      themeMode: app.themeMode,
      builder: (c, child) => SystemBars(color: Theme.of(c).colorScheme.surface, child: child!),
      locale: app.locale,
      supportedLocales: S.supported,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: app.loading
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : app.guest
              ? const GuestShell()
              : app.signedIn
                  ? app.rulesDue
                      ? const AcceptRulesScreen()
                      : const HomeShell()
                  : app.keyringLocked
                      ? const KeyringScreen()
                      : const WelcomeScreen(),
    );
  }
}
