import 'package:flutter/material.dart';

import '../theme/sepia_theme.dart';
import 'sheet_scaffold.dart';

/// One row of a choice sheet.
///
/// [icon] and [color] add a leading visual. [swatchTextColor] adds example
/// text to a colour swatch. [textStyle] styles the option label.
class SheetChoice<T> {
  const SheetChoice({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.color,
    this.swatchTextColor,
    this.textStyle,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final Color? color;
  final Color? swatchTextColor;
  final TextStyle? textStyle;
}

/// The app panel, listing choices. Resolves to the picked value, or null if
/// the sheet was closed without one.
///
/// Set [deferTextStyle] for specimen lists (such as the font picker) so
/// custom font faces are decoded only after the opening animation finishes.
Future<T?> showSheetChoices<T>({
  required BuildContext context,
  required String title,
  required List<SheetChoice<T>> choices,
  T? value,
  String? description,
  bool deferTextStyle = false,
  double? cacheExtent,
}) {
  if (choices.isEmpty) return Future<T?>.value();
  return showAppSheet<T>(
    context: context,
    builder: (sheetContext) => _SheetChoicesPanel<T>(
      title: title,
      description: description,
      choices: choices,
      value: value,
      deferTextStyle: deferTextStyle,
      cacheExtent: cacheExtent,
    ),
  );
}

class _SheetChoicesPanel<T> extends StatefulWidget {
  const _SheetChoicesPanel({
    required this.title,
    required this.choices,
    required this.value,
    this.description,
    this.deferTextStyle = false,
    this.cacheExtent,
  });

  final String title;
  final String? description;
  final List<SheetChoice<T>> choices;
  final T? value;
  final bool deferTextStyle;
  final double? cacheExtent;

  @override
  State<_SheetChoicesPanel<T>> createState() => _SheetChoicesPanelState<T>();
}

class _SheetChoicesPanelState<T> extends State<_SheetChoicesPanel<T>> {
  late bool _stylesReady = !widget.deferTextStyle;
  Animation<double>? _routeAnimation;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stylesReady) return;
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_stylesReady) setState(() => _stylesReady = true);
      });
      return;
    }
    if (!identical(_routeAnimation, animation)) {
      _routeAnimation?.removeStatusListener(_onRouteStatus);
      _routeAnimation = animation..addStatusListener(_onRouteStatus);
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && !_stylesReady) {
      setState(() => _stylesReady = true);
    }
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SheetScaffold.list(
    title: widget.title,
    description: widget.description,
    cacheExtent: widget.cacheExtent,
    itemCount: widget.choices.length,
    itemBuilder: (context, index) {
      final choice = widget.choices[index];
      final selected = choice.value == widget.value;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: _choiceLeading(context, choice, selected: selected),
        title: Text(
          choice.label,
          style: _stylesReady ? choice.textStyle : null,
        ),
        subtitle: choice.subtitle == null ? null : Text(choice.subtitle!),
        trailing: selected ? const Icon(Icons.check_rounded) : null,
        selected: selected,
        onTap: () => Navigator.pop(context, choice.value),
      );
    },
  );
}

Widget? _choiceLeading<T>(
  BuildContext context,
  SheetChoice<T> choice, {
  bool selected = false,
}) {
  final color = choice.color;
  if (color != null) {
    final scheme = Theme.of(context).colorScheme;
    final swatchTextColor = choice.swatchTextColor;
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: swatchTextColor == null
          ? null
          : ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'Aa',
                  style: TextStyle(color: swatchTextColor, fontSize: 12),
                ),
              ),
            ),
    );
  }
  final icon = choice.icon;
  return icon == null ? null : Icon(icon);
}

/// A form field that shows the current choice and opens the same panel as
/// everything else when tapped, instead of a dropdown menu.
class SheetChoiceField<T> extends StatelessWidget {
  const SheetChoiceField({
    super.key,
    required this.label,
    required this.value,
    required this.choices,
    required this.onChanged,
    this.description,
    this.enabled = true,
    this.deferTextStyle = false,
    this.cacheExtent,
  });

  final String label;
  final T? value;
  final List<SheetChoice<T>> choices;
  final ValueChanged<T> onChanged;
  final String? description;
  final bool enabled;
  final bool deferTextStyle;
  final double? cacheExtent;

  @override
  Widget build(BuildContext context) {
    SheetChoice<T>? selected;
    for (final choice in choices) {
      if (choice.value == value) {
        selected = choice;
        break;
      }
    }
    final leading = selected == null ? null : _choiceLeading(context, selected);
    return Semantics(
      button: enabled,
      child: InkWell(
        borderRadius: BorderRadius.circular(SepiaRadii.medium),
        onTap: enabled
            ? () async {
                final picked = await showSheetChoices<T>(
                  context: context,
                  title: label,
                  choices: choices,
                  value: value,
                  description: description,
                  deferTextStyle: deferTextStyle,
                  cacheExtent: cacheExtent,
                );
                if (picked != null && context.mounted) onChanged(picked);
              }
            : null,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            enabled: enabled,
            suffixIcon: const Icon(Icons.expand_more_rounded),
          ),
          isEmpty: selected == null,
          child: Row(
            children: [
              if (leading != null) ...[leading, const SizedBox(width: 10)],
              Expanded(
                child: Text(
                  selected?.label ?? '',
                  style: selected?.textStyle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
