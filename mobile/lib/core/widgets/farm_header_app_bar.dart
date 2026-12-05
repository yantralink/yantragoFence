import 'package:flutter/material.dart';

import 'package:yantrago/core/theme/profile_theme.dart';

/// Page background shared with the Machine Details and Profile screens,
/// for screens that use [FarmHeaderAppBar].
Color farmPageBackground(BuildContext context) =>
    ProfileTheme.of(context).pageBackground;

/// App bar carrying the farm-field artwork — the same right-aligned,
/// background-faded treatment as the Machine List, Machine Details and
/// Profile headers. Keeps standard AppBar behavior (back arrow, title,
/// actions) so drill-down navigation is unchanged.
class FarmHeaderAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget title;
  final List<Widget>? actions;

  const FarmHeaderAppBar({super.key, required this.title, this.actions});

  static const double _toolbarHeight = 72;

  @override
  Size get preferredSize => const Size.fromHeight(_toolbarHeight);

  @override
  Widget build(BuildContext context) {
    final background = farmPageBackground(context);
    return AppBar(
      title: title,
      actions: actions,
      toolbarHeight: _toolbarHeight,
      backgroundColor: background,
      flexibleSpace: _FarmHeaderArtwork(background: background),
    );
  }
}

/// Right-aligned farm-field illustration blended into [background] on
/// its left, top and bottom edges so the title stays legible.
class _FarmHeaderArtwork extends StatelessWidget {
  final Color background;

  const _FarmHeaderArtwork({required this.background});

  static const String _asset = 'assets/images/farm_field_header.png';
  static const double _widthFactor = 0.62;

  @override
  Widget build(BuildContext context) {
    final clear = background.withValues(alpha: 0);
    return ExcludeSemantics(
      child: Align(
        alignment: Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: _widthFactor,
          heightFactor: 1,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Image.asset(
                _asset,
                fit: BoxFit.cover,
                alignment: Alignment.centerRight,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [background, clear],
                    stops: const [0, 0.55],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [background, clear, clear, background, background],
                    stops: const [0, 0.22, 0.55, 0.86, 1],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
