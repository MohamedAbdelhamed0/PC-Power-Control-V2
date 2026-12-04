import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../connection/controller/connection_controller.dart';
import '../../connection/domain/connection.dart';

enum PresentationAction {
  previous('previous'),
  next('next'),
  toggleBlank('toggle_blank');

  const PresentationAction(this.key);
  final String key;
}

final presentationControllerProvider =
    Provider.family<PresentationController, String>(
      (ref, pcId) =>
          PresentationController(ref.read(connectionProvider.notifier), pcId),
    );

class PresentationController {
  const PresentationController(this.connection, this.pcId);
  final ConnectionController connection;
  final String pcId;

  Future<void> send(PresentationAction action) async {
    await connection.quickRequest(pcId, 'presentation', {'key': action.key});
  }

  bool available(ConnectionUpdate update) =>
      connection.activePc?.id == pcId &&
      update.phase == ConnectionPhase.connected &&
      update.presentationAvailable &&
      update.quickAvailable;
}

String formatElapsedTime(Duration elapsed) {
  final hours = elapsed.inHours;
  final minutes = (elapsed.inMinutes % 60).toString().padLeft(2, '0');
  final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
  return hours == 0 ? '$minutes:$seconds' : '$hours:$minutes:$seconds';
}
