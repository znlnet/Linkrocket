import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/directories/directories_provider.dart';
import 'package:hiddify/core/model/directories.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/route_rules/notifier/rules_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TempDirectories extends AppDirectories {
  _TempDirectories(this.dir);
  final Directory dir;
  @override
  Future<Directories> build() async => (baseDir: dir, workingDir: dir, tempDir: dir);
}

void main() {
  test(
    'real core options default to CN + LAN, switching to global retains LAN and does not erase custom rules',
    () async {
      final dir = Directory.systemTemp.createTempSync('rocket_rules_');
      addTearDown(() => dir.deleteSync(recursive: true));
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(
        overrides: [appDirectoriesProvider.overrideWith(() => _TempDirectories(dir))],
      );
      addTearDown(container.dispose);
      await container.read(sharedPreferencesProvider.future);
      await container.read(appDirectoriesProvider.future);
      container.listen(ConfigOptions.singboxConfigOptions, (_, _) {});
      final options = container.read(ConfigOptions.singboxConfigOptions);
      expect(options.region, 'cn');
      expect(container.read(ConfigOptions.rocketSmart), true);
      List<String> enabled() {
        final rule = RouteRule()..mergeFromProto3Json(container.read(ConfigOptions.singboxConfigOptions).routeRule);
        return [
          for (final r in rule.rules)
            if (r.enabled) r.name,
        ];
      }

      expect(enabled(), ['builtin:bypassLan', 'builtin:bypassRegion']);
      await container
          .read(rulesNotifierProvider.notifier)
          .addRule(Rule(name: 'personal', outbound: Outbound.direct, domains: ['test.invalid']));
      await container.read(ConfigOptions.rocketSmart.notifier).update(false);
      expect(enabled(), ['builtin:bypassLan']);
      expect(container.read(sharedPreferencesProvider).requireValue.getBool('linkrocket.smart'), false);
      await container.read(ConfigOptions.rocketSmart.notifier).update(true);
      expect(enabled(), ['personal', 'builtin:bypassLan', 'builtin:bypassRegion']);
    },
  );
}
