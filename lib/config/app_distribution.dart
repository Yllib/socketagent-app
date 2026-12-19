enum AppDistribution { direct, play, windows, macos, ios, web }

abstract final class AppBuild {
  static const distributionName = String.fromEnvironment(
    'SOCKETAGENT_DISTRIBUTION',
    defaultValue: 'direct',
  );

  static const distribution = distributionName == 'web'
      ? AppDistribution.web
      : distributionName == 'windows'
      ? AppDistribution.windows
      : distributionName == 'macos'
      ? AppDistribution.macos
      : distributionName == 'ios'
      ? AppDistribution.ios
      : distributionName == 'play'
      ? AppDistribution.play
      : AppDistribution.direct;

  static const supportsApkInstalls =
      distribution == AppDistribution.direct ||
      distribution == AppDistribution.play;
  static const supportsPlayBilling = distribution == AppDistribution.play;
  static const supportsExactAlarms = distribution == AppDistribution.direct;
  static const supportsSystemOverlays = distribution == AppDistribution.direct;
}
