class NearbyPc {
  const NearbyPc({
    required this.id,
    required this.name,
    required this.version,
    required this.addresses,
    required this.port,
  });

  final String id;
  final String name;
  final int version;
  final List<String> addresses;
  final int port;

  String get shortId => id.split('-').first;
}

sealed class DiscoveryEvent {
  const DiscoveryEvent();
}

class PcFound extends DiscoveryEvent {
  const PcFound(this.serviceKey, this.pc);
  final String serviceKey;
  final NearbyPc pc;
}

class PcLost extends DiscoveryEvent {
  const PcLost(this.serviceKey);
  final String serviceKey;
}

class DiscoveryReset extends DiscoveryEvent {
  const DiscoveryReset();
}

class DiscoveryFailed extends DiscoveryEvent {
  const DiscoveryFailed(this.message);
  final String message;
}

abstract interface class DiscoveryRepository {
  Stream<DiscoveryEvent> get events;
  Future<void> refresh();
}
