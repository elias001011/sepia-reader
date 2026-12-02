import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

bool get _usesCommand =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

SingleActivator primaryShortcut(LogicalKeyboardKey key, {bool shift = false}) =>
    SingleActivator(
      key,
      control: !_usesCommand,
      meta: _usesCommand,
      shift: shift,
      includeRepeats: false,
    );

String get findShortcutLabel => _usesCommand ? '⌘F' : 'Ctrl+F';
