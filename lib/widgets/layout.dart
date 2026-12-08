// ---------------------------------------------------------------------------
// layout.dart
//
// Screen-size helpers so the app looks right on phones AND tablets, plus the
// topographic background pattern.
//
//   isTablet(context)        shortest side >= 600 dp
//   pagePadding(context)     side padding that keeps content ~900 dp wide
//                            and centred on big screens
//   CenteredScroll(...)      fills the full height, centres content
//                            vertically, scrolls when it doesn't fit
//   TopoBackground(...)      soft, blurred grey contour lines behind a page
// ---------------------------------------------------------------------------
import 'dart:ui' show ImageFilter;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// Tablets (and phones in landscape on large devices).
bool isTablet(BuildContext context) =>
    MediaQuery.sizeOf(context).shortestSide >= 600;

/// Widest a page's content should get before it looks stretched.
const double kMaxContentWidth = 900;

/// Padding for list pages: 18 dp on phones; on wide screens the extra width
/// becomes equal side margins so content stays centred at kMaxContentWidth.
EdgeInsets pagePadding(BuildContext context,
    {double top = 0, double bottom = 110}) {
  final width = MediaQuery.sizeOf(context).width;
  final base = isTablet(context) ? 28.0 : 18.0;
  final side = width > kMaxContentWidth + base * 2
      ? (width - kMaxContentWidth) / 2
      : base;
  return EdgeInsets.fromLTRB(side, top, side, bottom);
}

/// Takes the full available height, centres [child] vertically and
/// horizontally (limited to [maxWidth]), and scrolls if the child is taller
/// than the screen (e.g. when the keyboard is open).
class CenteredScroll extends StatelessWidget {
  const CenteredScroll({
    super.key,
    required this.child,
    this.maxWidth = 560,
    this.padding = const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
  });

  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: ConstrainedBox(
          // At least as tall as the viewport -> vertical centring works.
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the topographic line pattern (assets/bg/topo.svg) behind [child]:
/// grey, low opacity and slightly blurred so it never competes with content.
class TopoBackground extends StatelessWidget {
  const TopoBackground({super.key, required this.child, this.opacity = .35});

  final Widget child;

  /// 0–1. Lower = fainter pattern.
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(children: [
      Positioned.fill(
        child: IgnorePointer(
          // RepaintBoundary: the pattern is drawn once, not on every scroll.
          child: RepaintBoundary(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 1.2, sigmaY: 1.2),
              child: Opacity(
                opacity: dark ? opacity * .6 : opacity,
                child: SvgPicture.asset(
                  'assets/bg/topo.svg',
                  fit: BoxFit.cover,
                  // Light grey lines on white; slightly lighter lines in dark mode.
                  colorFilter: ColorFilter.mode(
                    dark ? const Color(0xFF5A6068) : const Color(0xFF9AA0A8),
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      Positioned.fill(child: child),
    ]);
  }
}
