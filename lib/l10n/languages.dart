/// A language the app offers.
class AppLanguage {
  final String code;

  /// Its name in itself, as the picker shows it.
  final String name;
  final bool rtl;
  const AppLanguage(this.code, this.name, {this.rtl = false});
}

/// The website's languages (frontend/src/locales/meta.json), Arabic and
/// English first. A text not translated into one yet shows in English: the
/// website's translations come in with tool/l10n/import_web.dart.
const appLanguages = [
  AppLanguage('ar', 'العربية', rtl: true),
  AppLanguage('en', 'English'),
  AppLanguage('he', 'עברית', rtl: true),
  AppLanguage('es', 'Español'),
  AppLanguage('fr', 'Français'),
  AppLanguage('de', 'Deutsch'),
  AppLanguage('ja', '日本語'),
  AppLanguage('zh', '中文'),
  AppLanguage('ko', '한국어'),
  AppLanguage('pt', 'Português'),
  AppLanguage('ru', 'Русский'),
  AppLanguage('fa', 'فارسی', rtl: true),
  AppLanguage('tr', 'Türkçe'),
];
