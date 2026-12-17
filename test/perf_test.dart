import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/filters.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/state/app_state.dart';

ServerInfo _info(String title, String color) => ServerInfo.fromJson('example.social', {
      'title': title,
      'theme': {'color_primary': color},
    });

void main() {
  test('the theme is built again only when the look changes', () {
    final app = AppState()..server = _info('One', '#112233');
    final first = app.branding.light();
    app.server = _info('Two', '#112233');
    expect(app.branding.light(), same(first));
    app.server = _info('Two', '#445566');
    expect(app.branding.light(), isNot(same(first)));
  });

  test('a filter that was changed is told from one that was not', () {
    ContentFilter f(String action) => ContentFilter.fromJson({'id': 1, 'phrase': 'x', 'action': action, 'context': ['home']});
    expect(f('hide').all, f('hide').all);
    expect(f('hide').all, isNot(f('warn').all));
  });
}
