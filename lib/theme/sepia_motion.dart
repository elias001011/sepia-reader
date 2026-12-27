import 'package:flutter/material.dart';

/// Motion tokens for the few internal animations left (play/pause, save
/// state, selection colour, reader controls hiding). Screens, sheets,
/// menus and layout swaps use the platform's own transitions — the
/// custom 3.0 fades were removed at Elias's request.
abstract final class SepiaMotion {
  static const fast = Duration(milliseconds: 160);
  static const standard = Duration(milliseconds: 180);
  static const slow = Duration(milliseconds: 220);
  static const curve = Curves.easeOut;
  static const emphasizedCurve = Curves.easeOutCubic;
}

/// [duration], or zero when the system asks for reduced motion.
Duration sepiaMotionDuration(BuildContext context, Duration duration) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;

extension SepiaMotionContext on BuildContext {
  Duration motionDuration(Duration duration) =>
      sepiaMotionDuration(this, duration);

  bool get reducedMotion => MediaQuery.disableAnimationsOf(this);
}
