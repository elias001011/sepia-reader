import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

class DocumentSearchBar extends StatelessWidget {
  const DocumentSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onUnfocus,
    required this.onNext,
    required this.onPrevious,
    required this.onClose,
    required this.current,
    required this.total,
    required this.searching,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onUnfocus;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final VoidCallback onClose;
  final int current;
  final int total;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final status = controller.text.trim().isEmpty || searching
        ? null
        : l10n.documentSearchCount(current, total);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('document-search'),
              controller: controller,
              focusNode: focusNode,
              textInputAction: TextInputAction.search,
              onChanged: onChanged,
              onTapOutside: (_) => onUnfocus(),
              onEditingComplete: onUnfocus,
              onSubmitted: (_) => onNext(),
              decoration: InputDecoration(
                isDense: true,
                hintText: l10n.documentSearch,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                filled: false,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
              ),
            ),
          ),
          if (status != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 72),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Semantics(
                  liveRegion: true,
                  label: status,
                  excludeSemantics: true,
                  child: Text(
                    '$current/$total',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: l10n.documentSearchPrevious,
            visualDensity: VisualDensity.compact,
            onPressed: total > 0 && !searching ? onPrevious : null,
            icon: const Icon(Icons.keyboard_arrow_up_rounded),
          ),
          IconButton(
            tooltip: l10n.documentSearchNext,
            visualDensity: VisualDensity.compact,
            onPressed: total > 0 && !searching ? onNext : null,
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
          ),
          IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonLabel,
            visualDensity: VisualDensity.compact,
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}
