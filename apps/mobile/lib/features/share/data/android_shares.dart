import 'package:flutter/services.dart';

import '../domain/shared_items.dart';

class AndroidShares {
  static const _channel = EventChannel('pc_power/shares');

  Stream<SharedItems> get items => _channel.receiveBroadcastStream().map(
    (event) => SharedItems.fromMessage((event as Map).cast<Object?, Object?>()),
  );
}
