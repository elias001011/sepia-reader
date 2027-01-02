import 'package:flutter/material.dart';

import '../theme/sepia_motion.dart';
import '../theme/sepia_theme.dart';

/// The shared top bar (3.0): the library's floating card, now also the
/// editor's. 56 px tall, radius [SepiaRadii.large], `surfaceContainerLow`
/// with an outline-variant border, floating over the content with the same
/// margins everywhere. [highlighted] is the selection state: a step up in
/// surface and a primary border, animated instead of swapped dry.
class SepiaTopBar extends StatelessWidget {
  const SepiaTopBar({
    super.key,
    required this.child,
    this.maxWidth = 1180,
    this.highlighted = false,
    this.cardKey,
  });

  static const height = 56.0;
  static const buttonSize = 40.0;
  static const iconSize = 22.0;

  final Widget child;
  final double maxWidth;
  final bool highlighted;

  /// Key for the card itself, so tests can measure the bar, not its margins.
  final Key? cardKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          // Tween the highlight instead of an AnimatedContainer: a
          // container adds its border width around the child and the
          // card would grow past 56 px.
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: highlighted ? 1 : 0),
            duration: context.motionDuration(SepiaMotion.standard),
            curve: SepiaMotion.curve,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: height),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: child,
              ),
            ),
            builder: (context, value, child) => Material(
              key: cardKey,
              color: Color.lerp(
                scheme.surfaceContainerLow,
                scheme.surfaceContainerHigh,
                value,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(SepiaRadii.large),
                side: BorderSide(
                  color: Color.lerp(
                    scheme.outlineVariant,
                    scheme.primary,
                    value,
                  )!,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// A 40 px / 22 px-icon button for [SepiaTopBar], in the library and the
/// editor alike. (Reading mode keeps its own 48 px circular buttons.)
class SepiaTopBarButton extends StatelessWidget {
  const SepiaTopBarButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: SepiaTopBar.buttonSize,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: SepiaTopBar.iconSize),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.standard,
      alignment: Alignment.center,
      constraints: const BoxConstraints.tightFor(
        width: SepiaTopBar.buttonSize,
        height: SepiaTopBar.buttonSize,
      ),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(SepiaTopBar.buttonSize),
        minimumSize: const Size.square(SepiaTopBar.buttonSize),
        maximumSize: const Size.square(SepiaTopBar.buttonSize),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.standard,
        alignment: Alignment.center,
      ),
    ),
  );
}
