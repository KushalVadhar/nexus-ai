import 'dart:math' as math;
import 'package:flutter/widgets.dart';

/// Read above Scaffold, before it consumes the keyboard and safe-area insets.
class WorkspaceLayout {
  const WorkspaceLayout._(
    this.width,
    this.availableHeight,
    this.bodyTextSize,
    this.keyboardOpen,
  );
  factory WorkspaceLayout.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final insets = MediaQuery.viewInsetsOf(context);
    final padding = MediaQuery.paddingOf(context);
    return WorkspaceLayout._(
      size.width - padding.horizontal,
      size.height - insets.vertical - padding.vertical,
      MediaQuery.textScalerOf(context).scale(16),
      insets.bottom > 0,
    );
  }
  final double width, availableHeight, bodyTextSize;
  final bool keyboardOpen;
  static const readingWidth = 820.0;
  bool get hasSidebar => width >= 760 + math.max(0, bodyTextSize - 16) * 16;
  double get sidebarWidth => (width * .28).clamp(212, 272).toDouble();
  double get drawerWidth => math.min(360, width * .88);
  double get gutter => width < 360
      ? 12
      : width < 600
      ? 16
      : width < 1024
      ? 24
      : 32;
  double get messageWidth {
    final pane = width - (hasSidebar ? sidebarWidth + 1 : 0);
    return math.max(
      1,
      math.min(600, (math.min(readingWidth, pane) - 2 * gutter) * .94),
    );
  }

  double get verticalGap => availableHeight < 460 ? 8 : 20;
  double get bottomGap => keyboardOpen || availableHeight < 460
      ? 6
      : hasSidebar
      ? 24
      : 10;
  int get composerLines => availableHeight < 300
      ? 1
      : availableHeight < 480
      ? 2
      : 4;
  double get headingSize => width < 360
      ? 24
      : hasSidebar
      ? 36
      : 28;
}
