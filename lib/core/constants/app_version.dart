/// Automatically kept in sync with pubspec.yaml during CI release builds.
class AppVersion {
  AppVersion._();

  static const String versionName = '2.7.0';
  static const int buildNumber = 17;
  static const String githubOwner = 'samirhaysam700-ai';
  static const String githubRepo = 'pixora';

  static String get displayLabel => 'v$versionName';
  static String get latestReleaseApi =>
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
  static String get releasesPageUrl =>
      'https://github.com/$githubOwner/$githubRepo/releases/latest';
}
