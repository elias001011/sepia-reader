import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart' show ScaledTextScaler;
import '../l10n/l10n.dart';

/// Keep visited blocks alive during a drag selection. Recycling a selected
/// render paragraph invalidates the native selection handles and copy menu.
/// Release them as soon as the selection is cleared, preserving normal culling.
class ReaderSelection extends StatefulWidget {
  const ReaderSelection({
    super.key,
    required this.source,
    required this.builder,
    this.onAskAi,
    this.selectionColor,
    this.uiScale = 1,
  });
  final String source;
  final Widget Function(ValueListenable<bool> selecting) builder;

  /// Highlight for the selected passage, chosen against the paper it sits
  /// on. The theme default, picked against the theme rather than the
  /// paper, washed the reader's cream-on-brown paper out.
  final Color? selectionColor;

  /// The app's own interface scale, so the menu can drop exactly that
  /// factor and keep the platform's accessibility scale untouched.
  final double uiScale;

  /// Ask the AI about the selected passage. Null hides the menu item
  /// (editor preview, for example, is not reading mode).
  final void Function(String excerpt)? onAskAi;

  @override
  State<ReaderSelection> createState() => _ReaderSelectionState();
}

class _ReaderSelectionState extends State<ReaderSelection> {
  final _selecting = ValueNotifier(false);
  String _selectedText = '';

  @override
  void dispose() {
    _selecting.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selection = SelectionArea(
      onSelectionChanged: (selection) {
        _selectedText = selection?.plainText ?? '';
        final active = selection != null && selection.plainText.isNotEmpty;
        if (_selecting.value != active) _selecting.value = active;
      },
      contextMenuBuilder: (menuContext, state) => _normalSizedMenu(
        menuContext,
        AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: [
            // Select all on a lazy list only selects realized blocks, and can
            // invalidate the menu while off-screen blocks register/dispose.
            // Copy the full source directly instead, without expanding the list.
            for (final item in state.contextMenuButtonItems)
              if (item.type != ContextMenuButtonType.selectAll)
                item.type == ContextMenuButtonType.copy
                    ? ContextMenuButtonItem(
                        type: item.type,
                        label: item.label,
                        onPressed: () {
                          item.onPressed?.call();
                          state.clearSelection();
                        },
                      )
                    : item,
            if (widget.onAskAi != null)
              ContextMenuButtonItem(
                label: menuContext.l10n.aiChatAskAboutSelection,
                onPressed: () {
                  final excerpt = _selectedText.trim();
                  state.hideToolbar();
                  state.clearSelection();
                  if (excerpt.isNotEmpty) widget.onAskAi!(excerpt);
                },
              ),
            ContextMenuButtonItem(
              label: menuContext.l10n.copyDocument,
              onPressed: () async {
                final copiedLabel = menuContext.l10n.copiedDocument;
                final failedLabel = menuContext.l10n.copyFailed;
                state.hideToolbar();
                try {
                  await Clipboard.setData(ClipboardData(text: widget.source));
                  if (mounted && state.mounted) state.clearSelection();
                  if (mounted) {
                    ScaffoldMessenger.maybeOf(this.context)
                        ?.showSnackBar(SnackBar(content: Text(copiedLabel)));
                  }
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.maybeOf(this.context)
                        ?.showSnackBar(SnackBar(content: Text(failedLabel)));
                  }
                }
              },
            ),
          ],
        ),
      ),
      child: widget.builder(_selecting),
    );
    final color = widget.selectionColor;
    if (color == null) return selection;
    return TextSelectionTheme(
      data: TextSelectionThemeData(
        selectionColor: color,
        selectionHandleColor: color.withValues(alpha: 1),
      ),
      child: selection,
    );
  }

  /// The selection menu is a system-like surface: it must not inherit the
  /// app's interface scale twice over (text scaler plus visual density),
  /// which inflated its buttons far past the platform size. Drop exactly
  /// the app factor — the platform's accessibility scale stays — and use
  /// the platform density, so the menu is the size the system shows.
  Widget _normalSizedMenu(BuildContext context, Widget menu) {
    final media = MediaQuery.of(context);
    final currentScaler = media.textScaler;
    // Unwrap ScaledTextScaler directly so non-linear platform curves (Android
    // 14+) stay intact instead of being flattened to a linear slope.
    final TextScaler platformScaler;
    if (currentScaler is ScaledTextScaler) {
      platformScaler = currentScaler.platform;
    } else {
      final scale = currentScaler.scale(1);
      final platformScale = widget.uiScale > 0 ? scale / widget.uiScale : scale;
      platformScaler = TextScaler.linear(platformScale);
    }
    return MediaQuery(
      data: media.copyWith(textScaler: platformScaler),
      child: Theme(
        data: Theme.of(context)
            .copyWith(visualDensity: VisualDensity.adaptivePlatformDensity),
        child: menu,
      ),
    );
  }
}

class SelectionBlock extends StatefulWidget {
  const SelectionBlock({
    super.key,
    required this.selecting,
    required this.child,
  });
  final ValueListenable<bool> selecting;
  final Widget child;

  @override
  State<SelectionBlock> createState() => _SelectionBlockState();
}

class _SelectionBlockState extends State<SelectionBlock>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.selecting.value;

  @override
  void initState() {
    super.initState();
    widget.selecting.addListener(_changed);
  }

  void _changed() {
    // Selection notifications may arrive during layout. KeepAlive mutates
    // the sliver's parent data, so schedule it after that frame completes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) updateKeepAlive();
    });
  }

  @override
  void didUpdateWidget(covariant SelectionBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selecting != widget.selecting) {
      oldWidget.selecting.removeListener(_changed);
      widget.selecting.addListener(_changed);
      _changed();
    }
  }

  @override
  void dispose() {
    widget.selecting.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
