import 'package:app/config/app_distribution.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only the macos define selects the macOS distribution', () {
    expect(
      AppBuild.distribution == AppDistribution.macos,
      AppBuild.distributionName == 'macos',
    );
  });

  test('APK installs are available on Android distributions', () {
    expect(
      AppBuild.supportsApkInstalls,
      AppBuild.distribution == AppDistribution.direct ||
          AppBuild.distribution == AppDistribution.play,
    );
  });

  test('Play Billing is available only in the Play distribution', () {
    expect(
      AppBuild.supportsPlayBilling,
      AppBuild.distribution == AppDistribution.play,
    );
  });
}
