import 'package:material_ui/material_ui.dart';

const ColorFilter _darkMapFilter = ColorFilter.matrix(<double>[
  -0.1, -0.5, -0.05, 0, 190, // Red
  -0.1, -0.5, -0.05, 0, 190, // Green
  -0.1, -0.5, -0.05, 0, 190, // Blue
  0, 0, 0, 1, 0, //alpha
]);

class MapTileFilter extends StatelessWidget {
  const MapTileFilter({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ColorFilter filter = theme.brightness == Brightness.light
        ? ColorFilter.mode(
            theme.colorScheme.surface.withValues(alpha: 0.5),
            BlendMode.srcATop,
          )
        : _darkMapFilter;

    return ColorFiltered(colorFilter: filter, child: child);
  }
}
