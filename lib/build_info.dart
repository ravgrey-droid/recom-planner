/// Версія та номер збірки підставляються в CI через --dart-define.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');
const appBuild = int.fromEnvironment('APP_BUILD', defaultValue: 0);
