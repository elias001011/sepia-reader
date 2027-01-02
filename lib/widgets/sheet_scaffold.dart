import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../theme/sepia_theme.dart';

/// The widest the content of a panel gets, however wide the window is.
const double kSheetContentMaxWidth = 880;

/// Opens a bottom sheet that stops short of the top of the screen.
///
/// A scroll-controlled sheet will otherwise grow until it covers everything,
/// including the notch and the front camera, which on a phone reads as the
/// app having swallowed the screen rather than as a panel over it. Leaving
/// the status bar and a finger's width above it visible keeps it a panel.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool enableDrag = true,
}) {
  final media = MediaQuery.of(context);
  final breathingRoom = media.padding.top + 28;
  // On desktop/web, cap at 80 % of the viewport so sheets feel like a panel,
  // not a full-screen takeover.
  final upperBound = media.size.height * 0.8;
  // The floor has to bend with the ceiling too: `clamp` throws outright when
  // its lower limit exceeds its upper one, so a viewport shorter than 220
  // logical pixels (a keyboard-squeezed phone, a tiny desktop window) would
  // otherwise crash every sheet on open — 220 stopped being a safe floor the
  // moment the ceiling could itself fall under 220.
  final lowerBound = math.min(220.0, upperBound);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    // Dragging a sheet down calls Navigator.pop directly, which does not
    // consult PopScope — so a sheet holding unsaved changes must not be
    // draggable, or they vanish without the question being asked. The
    // handle goes with it, since it is what promises the gesture.
    enableDrag: enableDrag,
    showDragHandle: enableDrag,
    // The panel spans the whole window, as a bottom sheet does on a phone;
    // Material 3 would otherwise cap it at 640 px and float a narrow card
    // in the middle of a wide screen. What is capped is the content inside
    // (see SheetScaffold), so it never stretches across an enormous window.
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(SepiaRadii.sheet),
      ),
    ),
    constraints: BoxConstraints(
      maxWidth: double.infinity,
      maxHeight: (media.size.height - breathingRoom).clamp(
        lowerBound,
        upperBound,
      ),
    ),
    // The keyboard inset is applied once, here: the sheet itself grows above
    // the keyboard instead of the fields scooting up inside a sheet that is
    // still sitting behind it. Isolating viewInsetsOf in its own widget stops
    // keyboard animation frames from rebuilding the entire sheet body.
    builder: (sheetContext) =>
        _KeyboardInsetPadding(child: Builder(builder: builder)),
  );
}

class _KeyboardInsetPadding extends StatelessWidget {
  const _KeyboardInsetPadding({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: child,
  );
}

/// Asks a yes/no question in the shared panel. Resolves to false when the
/// sheet is closed without answering.
Future<bool> showSheetConfirm({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  String? cancelLabel,
  bool destructive = false,
}) async {
  final confirmed = await showAppSheet<bool>(
    context: context,
    builder: (sheetContext) => SheetPrompt(
      title: title,
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(sheetContext, false),
          child: Text(cancelLabel ?? sheetContext.l10n.cancel),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(sheetContext).colorScheme.error,
                  foregroundColor: Theme.of(sheetContext).colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.pop(sheetContext, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// A short confirmation or a small form in the same panel as the rest of the
/// app: the bookmarks list, the settings, a rename, a delete.
///
/// [actions] go in the footer, where they stay reachable however long the body
/// is; leave it empty for a sheet that only shows something.
class SheetPrompt extends StatelessWidget {
  const SheetPrompt({
    super.key,
    required this.title,
    required this.content,
    this.description,
    this.actions = const [],
  });

  final String title;
  final String? description;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SheetScaffold(
    title: title,
    description: description,
    footer: actions.isEmpty ? null : _SheetActionsFooter(actions: actions),
    children: [content],
  );
}

/// The one primary-action footer for sheets (3.0): full width, same
/// height and shape everywhere, instead of each sheet sizing its own
/// button. Sheets with a cancel/confirm pair use [SheetPrompt]'s actions;
/// the chat composer is the only footer that is not an action.
class SheetPrimaryFooter extends StatelessWidget {
  const SheetPrimaryFooter({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final label = Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(this.label),
    );
    return SizedBox(
      width: double.infinity,
      child: icon == null
          ? FilledButton(onPressed: onPressed, child: label)
          : FilledButton.icon(
              onPressed: onPressed,
              icon: Icon(icon),
              label: label,
            ),
    );
  }
}

class _SheetActionsFooter extends StatelessWidget {
  const _SheetActionsFooter({required this.actions});

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => OverflowBar(
    alignment: MainAxisAlignment.end,
    spacing: 8,
    overflowSpacing: 8,
    children: actions,
  );
}

/// The one section title for sheets (3.0): a heading only where it groups
/// the controls below it, always in this style. Row labels keep their own.
class SheetSectionTitle extends StatelessWidget {
  const SheetSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.titleMedium
        ?.copyWith(fontWeight: FontWeight.w700),
  );
}

/// Shared frame for the app's bottom sheets: a title, an optional line of
/// explanation, a close button, and a scrolling body that never grows wider
/// than a comfortable measure.
class SheetScaffold extends StatelessWidget {
  const SheetScaffold({
    super.key,
    required this.title,
    required this.children,
    this.description,
    this.footer,
    this.onClose,
    this.maxWidth = kSheetContentMaxWidth,
    this.scrollController,
  }) : itemCount = null,
       itemBuilder = null,
       itemExtent = null,
       prototypeItem = null,
       cacheExtent = null;

  /// A sheet whose body is a long list, built lazily.
  ///
  /// A chapter picker for a book-length document has hundreds of entries,
  /// and a Column inside a scroll view builds every one of them in the frame
  /// the sheet opens.
  const SheetScaffold.list({
    super.key,
    required this.title,
    required int this.itemCount,
    required Widget? Function(BuildContext, int) this.itemBuilder,
    this.description,
    this.footer,
    this.onClose,
    this.maxWidth = kSheetContentMaxWidth,
    this.scrollController,
    this.itemExtent,
    this.prototypeItem,
    this.cacheExtent,
  }) : children = const [];

  final String title;
  final String? description;
  final List<Widget> children;
  final int? itemCount;
  final Widget? Function(BuildContext, int)? itemBuilder;
  final double? itemExtent;
  final Widget? prototypeItem;
  final double? cacheExtent;

  /// Pinned below the scrolling body — a save button stays reachable however
  /// long the content is.
  final Widget? footer;

  /// Runs instead of popping, for a sheet that needs to ask something first
  /// (unsaved changes, most obviously).
  final Future<void> Function()? onClose;
  final double maxWidth;

  /// Lets a sheet drive its own body scroll (the chat opens at the
  /// newest message and follows sends).
  final ScrollController? scrollController;

  static const _bodyPadding = EdgeInsets.fromLTRB(18, 4, 18, 14);

  @override
  Widget build(BuildContext context) {
    final description = this.description;
    final intro = description == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              description,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          );
    // Escape closes on a desktop keyboard. The modal barrier is the pointer
    // equivalent; both end up in the same place, including the unsaved-changes
    // question when there is one.
    void close() {
      final askFirst = onClose;
      if (askFirst != null) {
        askFirst();
      } else {
        Navigator.pop(context);
      }
    }

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: SafeArea(
        top: false,
        // Center the capped content while letting short panels hug their body.
        child: Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(18, 0, 4, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: MaterialLocalizations.of(context)
                            .closeButtonLabel,
                        onPressed: close,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: itemBuilder == null
                      ? SingleChildScrollView(
                          controller: scrollController,
                          padding: _bodyPadding,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [?intro, ...children],
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final totalCount =
                                itemCount! + (intro == null ? 0 : 1);
                            // Shrink-wrapping builds and measures every child
                            // synchronously on frame 1, which freezes sheets
                            // with dozens or hundreds of choices. Keep it only
                            // for genuinely short lists (or unbounded tests);
                            // long lists use a real lazy RenderViewport.
                            final shrinkWrap =
                                !constraints.hasBoundedHeight ||
                                totalCount <= 8;
                            return ListView.builder(
                              controller: scrollController,
                              padding: _bodyPadding,
                              shrinkWrap: shrinkWrap,
                              itemExtent: intro == null ? itemExtent : null,
                              prototypeItem: intro == null
                                  ? prototypeItem
                                  : null,
                              scrollCacheExtent: cacheExtent == null
                                  ? null
                                  : ScrollCacheExtent.pixels(cacheExtent!),
                              itemCount: totalCount,
                              itemBuilder: intro == null
                                  ? itemBuilder!
                                  : (context, index) => index == 0
                                        ? intro
                                        : itemBuilder!(context, index - 1),
                            );
                          },
                        ),
                ),
                if (footer != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
                    child: footer,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
