import 'package:flutter/material.dart';

/// Поле вибору з компактним випадним меню (як «Відкласти»), а не з великим списком.
class MenuSelectField<T> extends StatelessWidget {
  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final IconData? icon;
  const MenuSelectField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      menuChildren: [
        for (final e in options.entries)
          MenuItemButton(
            leadingIcon: Icon(e.key == value ? Icons.check : null, size: 18),
            onPressed: () => onChanged(e.key),
            child: Text(e.value),
          ),
      ],
      builder: (context, controller, _) => InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            prefixIcon: icon == null ? null : Icon(icon),
            suffixIcon: const Icon(Icons.arrow_drop_down),
          ),
          child: Text(options[value] ?? ''),
        ),
      ),
    );
  }
}
