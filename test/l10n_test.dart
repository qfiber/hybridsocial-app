import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/languages.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/ui/save_media.dart';
import 'package:material_ui/material_ui.dart';

import '../tool/l10n/import_web.dart';

void main() {
  test('the app offers the website\'s thirteen languages, English first', () {
    expect(appLanguages.map((l) => l.code).toSet(), S.supported.map((l) => l.languageCode).toSet());
    expect(appLanguages, hasLength(13));
    expect(S.supported.first, const Locale('en'));
    expect(appLanguages.where((l) => l.rtl).map((l) => l.code), unorderedEquals(['ar', 'he', 'fa']));
  });

  test('a language with no texts yet shows English, one the app lacks opens in English', () {
    expect(S('de')('language'), S('en')('language'));
    expect(S('ja').f('morePosts', {'n': 3, 'name': 'x'}), S('en').f('morePosts', {'n': 3, 'name': 'x'}));
    expect(S.pick('fa'), 'fa');
    expect(S.pick('it'), 'en');
    expect(S('ar')('language'), isNot(S('en')('language')));
  });

  testWidgets('Hebrew and Persian run right to left, Japanese left to right', (t) async {
    for (final (code, dir) in [('he', TextDirection.rtl), ('fa', TextDirection.rtl), ('ja', TextDirection.ltr), ('ar', TextDirection.rtl)]) {
      late TextDirection seen;
      late String lang;
      await t.pumpWidget(MaterialApp(
        key: UniqueKey(),
        locale: Locale(code),
        supportedLocales: S.supported,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(builder: (c) {
          seen = Directionality.of(c);
          lang = S.of(c).lang;
          return Text(S.of(c)('language'));
        }),
      ));
      expect(seen, dir, reason: code);
      expect(lang, code);
    }
  });

  test("the website's translations come in for the shared keys only, safely quoted", () {
    final out = moreStringsSource({
      'de': {'dm.title': "Nachricht's \$x\\y", 'not.shared': 'x'},
      'fr': {'not.shared': 'y'},
    }, {'dm.title'});
    expect(out, contains("  'de': {"));
    expect(out, contains(r"    'dm.title': 'Nachricht\'s \$x\\y',"));
    expect(out, isNot(contains('not.shared')));
    expect(out, isNot(contains("'fr'")));
  });

  test('a saved file is named after its kind and keeps its extension', () {
    Media m(String type, String url, [String id = 'abc']) => Media(id: id, type: type, url: url);
    expect(savedName(m('image', 'https://s.example/media/x/photo.PNG')), (name: 'image-abc.png', mime: 'image/png'));
    expect(savedName(m('image', 'https://s.example/proxy/media/aHR0cHM6')), (name: 'image-abc.jpg', mime: 'image/jpeg'));
    expect(savedName(m('video', 'https://s.example/v.webm'), id: 'post-1').name, 'video-post-1.webm');
    expect(savedName(m('audio', 'https://s.example/a.ogg')).mime, 'audio/ogg');
    expect(savedName(m('image', 'https://s.example/a.jpg', 'https://s.example/a.jpg')).name, startsWith('image-'));
  });
}
