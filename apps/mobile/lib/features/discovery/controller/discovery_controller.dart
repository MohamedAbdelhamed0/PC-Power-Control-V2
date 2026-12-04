import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/android_discovery.dart';
import '../domain/discovery.dart';

final discoveryRepositoryProvider = Provider<DiscoveryRepository>((ref) {
  return AndroidDiscovery();
});

final discoveryProvider =
    NotifierProvider.autoDispose<DiscoveryController, DiscoveryState>(
      DiscoveryController.new,
    );

class DiscoveryState {
  const DiscoveryState({this.pcs = const [], this.error});
  final List<NearbyPc> pcs;
  final String? error;
}

class DiscoveryController extends Notifier<DiscoveryState> {
  final _services = <String, NearbyPc>{};

  @override
  DiscoveryState build() {
    _services.clear();
    final subscription = ref
        .watch(discoveryRepositoryProvider)
        .events
        .listen(
          _receive,
          onError: (Object error) {
            state = DiscoveryState(
              pcs: state.pcs,
              error: 'Could not search the local network. Try refreshing.',
            );
          },
        );
    ref.onDispose(() => unawaited(subscription.cancel()));
    return const DiscoveryState();
  }

  Future<void> refresh() async {
    try {
      await ref.read(discoveryRepositoryProvider).refresh();
    } catch (_) {
      if (ref.mounted) {
        state = DiscoveryState(
          pcs: state.pcs,
          error: 'Could not refresh nearby PCs.',
        );
      }
    }
  }

  void _receive(DiscoveryEvent event) {
    if (!ref.mounted) return;
    switch (event) {
      case PcFound(:final serviceKey, :final pc):
        _services[serviceKey] = pc;
      case PcLost(:final serviceKey):
        _services.remove(serviceKey);
      case DiscoveryReset():
        _services.clear();
      case DiscoveryFailed(:final message):
        state = DiscoveryState(pcs: state.pcs, error: message);
        return;
    }
    final unique = <String, NearbyPc>{};
    for (final pc in _services.values) {
      final previous = unique[pc.id];
      unique[pc.id] = NearbyPc(
        id: pc.id,
        name: pc.name,
        version: pc.version,
        port: pc.port,
        addresses: {
          ...pc.addresses,
          if (previous != null && previous.port == pc.port)
            ...previous.addresses,
        }.toList(growable: false),
      );
    }
    final pcs = unique.values.toList()
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName == 0 ? a.id.compareTo(b.id) : byName;
      });
    state = DiscoveryState(pcs: pcs);
  }
}
