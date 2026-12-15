import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/storage/secure_storage_service.dart';
import 'auth_state_provider.dart';

enum DeviceSetting {
  theme,
  motion,
  text,
  planUpdates;

  String get key => 'otto.ui.v1.$name';
}

class DeviceDefaults {
  const DeviceDefaults(
      {this.theme = ThemeMode.dark,
      this.motion = false,
      this.text = false,
      this.planUpdates = true});
  final ThemeMode theme;
  final bool motion, text, planUpdates;

  static Future<DeviceDefaults> load(SecureStorageService store) async {
    Future<String?> read(DeviceSetting option) async {
      try {
        return await store.read(option.key);
      } catch (_) {
        return null;
      }
    }

    final mode = await read(DeviceSetting.theme);
    return DeviceDefaults(
      theme: ThemeMode.values.where((m) => m.name == mode).firstOrNull ??
          ThemeMode.dark,
      motion: await read(DeviceSetting.motion) == 'true',
      text: await read(DeviceSetting.text) == 'true',
      planUpdates: await read(DeviceSetting.planUpdates) != 'false',
    );
  }
}

final deviceDefaultsProvider = Provider((ref) => const DeviceDefaults());
final appThemeModeProvider =
    StateProvider<ThemeMode>((ref) => ref.watch(deviceDefaultsProvider).theme);
final reducedMotionProvider =
    StateProvider<bool>((ref) => ref.watch(deviceDefaultsProvider).motion);
final largeTextProvider =
    StateProvider<bool>((ref) => ref.watch(deviceDefaultsProvider).text);
final planUpdatesProvider =
    StateProvider<bool>((ref) => ref.watch(deviceDefaultsProvider).planUpdates);

StateProvider<bool> flagFor(DeviceSetting option) => switch (option) {
      DeviceSetting.motion => reducedMotionProvider,
      DeviceSetting.text => largeTextProvider,
      DeviceSetting.planUpdates => planUpdatesProvider,
      DeviceSetting.theme => throw ArgumentError('Use the theme picker'),
    };

final pendingPreferences = StateProvider<Set<DeviceSetting>>((ref) => {});

Future<void> saveFlag(WidgetRef ref, DeviceSetting option, bool value) async {
  final pending = ref.read(pendingPreferences.notifier);
  if (pending.state.contains(option)) return;
  final flag = ref.read(flagFor(option).notifier);
  pending.state = {...pending.state, option};
  try {
    await ref.read(secureStorageProvider).write(option.key, value.toString());
    if (flag.mounted) flag.state = value;
  } finally {
    if (pending.mounted) pending.state = {...pending.state}..remove(option);
  }
}
