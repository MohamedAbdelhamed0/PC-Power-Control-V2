import 'package:characters/characters.dart';
import 'package:flutter/services.dart';

import '../domain/desktop.dart';

class KeyboardRelay with TextInputClient, DeltaTextInputClient {
  KeyboardRelay({
    required this.write,
    required this.key,
    required this.dismissed,
  });

  final void Function(String) write;
  final void Function(RemoteKey) key;
  final void Function() dismissed;

  static const _marker = '\u2060';
  static const _initial = TextEditingValue(
    text: _marker,
    selection: TextSelection.collapsed(offset: 1),
  );
  TextInputConnection? _connection;
  TextEditingValue _value = _initial;
  String _committed = '';

  bool get open => _connection?.attached ?? false;
  @override
  TextEditingValue get currentTextEditingValue => _value;
  @override
  AutofillScope? get currentAutofillScope => null;

  void show() {
    if (!open) {
      _value = _initial;
      _committed = '';
      _connection = TextInput.attach(
        this,
        const TextInputConfiguration(
          inputAction: TextInputAction.newline,
          inputType: TextInputType.multiline,
          enableDeltaModel: true,
          enableSuggestions: false,
          autocorrect: false,
          enableIMEPersonalizedLearning: false,
        ),
      );
      _connection!.setEditingState(_value);
    }
    _connection!.show();
  }

  void hide() {
    final connection = _connection;
    _connection = null;
    connection?.close();
    _value = _initial;
    _committed = '';
    dismissed();
  }

  @override
  void connectionClosed() => hide();

  @override
  void updateEditingValueWithDeltas(List<TextEditingDelta> textEditingDeltas) {
    var next = _value;
    for (final delta in textEditingDeltas) {
      next = delta.apply(next);
    }
    updateEditingValue(next);
  }

  @override
  void updateEditingValue(TextEditingValue value) {
    if (!open) return;
    _value = value;
    if (value.isComposingRangeValid && !value.composing.isCollapsed) return;

    final marked = value.text.startsWith(_marker);
    final next =
        (marked ? value.text.substring(_marker.length) : value.text).characters;
    final edit = committedEdit(_committed, next.string);
    if (!marked && _committed.isEmpty && next.isEmpty) {
      key(RemoteKey.backspace);
    } else {
      for (var index = 0; index < edit.backspaces; index++) {
        key(RemoteKey.backspace);
      }
      if (edit.insert.isNotEmpty) write(edit.insert);
    }

    final retained = next.length <= 48
        ? next.string
        : next.skip(next.length - 48).string;
    _committed = retained;
    final text = '$_marker$retained';
    final corrected = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    if (value != corrected) {
      _value = corrected;
      _connection?.setEditingState(corrected);
    }
  }

  @override
  void performAction(TextInputAction action) {
    switch (action) {
      case TextInputAction.newline ||
          TextInputAction.done ||
          TextInputAction.send:
        key(RemoteKey.enter);
      case TextInputAction.next:
        key(RemoteKey.tab);
      default:
        break;
    }
  }

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}
  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}
  @override
  void showAutocorrectionPromptRect(int start, int end) {}
}

({int backspaces, String insert}) committedEdit(String before, String after) {
  final old = before.characters.toList();
  final next = after.characters.toList();
  var common = 0;
  while (common < old.length &&
      common < next.length &&
      old[common] == next[common]) {
    common++;
  }
  return (backspaces: old.length - common, insert: next.skip(common).join());
}
