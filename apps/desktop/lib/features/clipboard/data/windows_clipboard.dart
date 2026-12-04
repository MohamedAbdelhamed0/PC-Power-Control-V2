import 'dart:convert';

import 'package:flutter/services.dart';

Future<String?> readClipboardText() async =>
    (await Clipboard.getData(Clipboard.kTextPlain))?.text;

bool validClipboardText(String text) =>
    utf8.encode(text).length <= 32 * 1024 &&
    !RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]').hasMatch(text);
