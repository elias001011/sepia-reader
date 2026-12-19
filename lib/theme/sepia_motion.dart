import 'package:flutter/material.dart';

/// The app's only motion tokens (3.0): short, functional, never decorative.
/// Content itself does not animate; only the chrome around it does.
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

/// Fade + short slide between two states of the same chrome (top bar
/// normal/selection/search, player in/out, play/pause, FAB).
///
/// The outgoing child is inert: it must not take taps, focus or semantics
/// while it fades, or a fast toggle would act on a ghost.
class SepiaSwitcher extends StatelessWidget {
  const SepiaSwitcher({
    super.key,
    required this.child,
    this.duration = SepiaMotion.standard,
    this.slideOffset = const Offset(0, .04),
    this.scaleBegin = 1,
  });

  final Widget child;
  final Duration duration;
  final Offset slideOffset;
  final double scaleBegin;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: context.motionDuration(duration),
      switchInCurve: SepiaMotion.emphasizedCurve,
      switchOutCurve: SepiaMotion.curve,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.center,
        fit: StackFit.passthrough,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) {
        final outgoing = animation.status == AnimationStatus.reverse;
        return IgnorePointer(
          ignoring: outgoing,
          child: ExcludeFocus(
            excluding: outgoing,
            child: ExcludeSemantics(
              excluding: outgoing,
              child: FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: slideOffset,
                    end: Offset.zero,
                  ).animate(animation),
                  child: scaleBegin == 1
                      ? child
                      : ScaleTransition(
                          scale: Tween<double>(
                            begin: scaleBegin,
                            end: 1,
                          ).animate(animation),
                          child: child,
                        ),
                ),
              ),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// Fades the incoming content in when [changeKey] changes, without ever
/// keeping two copies of it in the tree.
///
/// For surfaces where duplicating the child would duplicate a scroll
/// controller, a focus node or the document itself (library folder/layout,
/// a sheet going from loading to ready): the child updates in place, only
/// its wrapper's opacity/offset animates, so position and focus survive.
class SepiaContentFade extends StatefulWidget {
  const SepiaContentFade({
    super.key,
    required this.changeKey,
    required this.child,
    this.duration = SepiaMotion.standard,
  });

  final Object? changeKey;
  final Widget child;
  final Duration duration;

  @override
  State<SepiaContentFade> createState() => _SepiaContentFadeState();
}

class _SepiaContentFadeState extends State<SepiaContentFade>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  );
  late final _animation = CurvedAnimation(
    parent: _controller,
    curve: SepiaMotion.emphasizedCurve,
  );

  @override
  void didUpdateWidget(SepiaContentFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.changeKey == oldWidget.changeKey) return;
    if (context.reducedMotion) {
      _controller.value = 1;
    } else {
      _controller.duration = widget.duration;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      child: widget.child,
      builder: (context, child) {
        final value = _animation.value;
        // Always the same wrapper shape, even settled: dropping the
        // Opacity/Transform at value 1 would reparent the child and
        // destroy its scroll/focus state mid-animation.
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, 6 * (1 - value)),
            child: child,
          ),
        );
      },
    );
  }
}
