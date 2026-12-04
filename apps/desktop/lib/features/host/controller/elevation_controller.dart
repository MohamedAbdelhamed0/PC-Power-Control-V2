import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/windows_elevation.dart';

enum ElevationStatus { standard, administrator, cancelled, restartFailed }

final elevationProvider =
    AsyncNotifierProvider<ElevationController, ElevationStatus>(
      ElevationController.new,
    );

class ElevationController extends AsyncNotifier<ElevationStatus> {
  final _windows = WindowsElevation();

  @override
  Future<ElevationStatus> build() async => await _windows.isElevated()
      ? ElevationStatus.administrator
      : ElevationStatus.standard;

  Future<void> restartElevated() async {
    if (state.isLoading ||
        !state.hasValue ||
        state.value == ElevationStatus.administrator) {
      return;
    }
    state = const AsyncLoading();
    try {
      final launched = await _windows.restartElevated();
      if (!launched && ref.mounted) {
        state = const AsyncData(ElevationStatus.cancelled);
      }
    } catch (_) {
      if (ref.mounted) state = const AsyncData(ElevationStatus.restartFailed);
    }
  }
}
