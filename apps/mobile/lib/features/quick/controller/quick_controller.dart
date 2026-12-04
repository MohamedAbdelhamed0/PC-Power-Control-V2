import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../connection/controller/connection_controller.dart';
import '../../connection/domain/connection.dart';
import '../domain/quick.dart';

final quickFavoritesProvider = FutureProvider.autoDispose
    .family<List<FavoriteApp>, String>((ref, pcId) async {
      final available = ref.watch(
        connectionProvider.select(
          (state) =>
              state.phase == ConnectionPhase.connected && state.quickAvailable,
        ),
      );
      if (!available) throw const QuickFailure('connection_closed');
      final response = await ref
          .read(connectionProvider.notifier)
          .quickRequest(pcId, 'catalog');
      return [
        for (final app in response['favorites'] as List)
          FavoriteApp.fromJson(app as Map<String, dynamic>),
      ];
    });

final quickControllerProvider = Provider.family<QuickController, String>(
  (ref, pcId) => QuickController(ref.read(connectionProvider.notifier), pcId),
);

class QuickController {
  const QuickController(this.connection, this.pcId);
  final ConnectionController connection;
  final String pcId;

  Future<void> media(MediaAction action) async {
    await connection.quickRequest(pcId, 'media', {'key': action.key});
  }

  Future<List<LaunchResult>> launch({String? appId}) async {
    final response = appId == null
        ? await connection.quickRequest(pcId, 'routine')
        : await connection.quickRequest(pcId, 'launch', {'appId': appId});
    return [
      for (final result in response['results'] as List)
        LaunchResult.fromJson(result as Map<String, dynamic>),
    ];
  }
}
