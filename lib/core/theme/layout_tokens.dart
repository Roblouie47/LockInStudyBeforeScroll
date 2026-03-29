class AppLayoutTokens {
  AppLayoutTokens._();

  static const double pageContentMaxWidth = 1120.0;
  static const double cardRadius = 22.0;
  static const double buttonHeight = 52.0;
  static const double buttonRadius = 18.0;
  static const double compactButtonHeight = 40.0;
  static const double compactIconButtonSize = 42.0;
  static const double iconTileSize = 48.0;
  static const double sectionGap = 24.0;
  static const double compactSectionGap = 16.0;
  static const double sectionTitleGap = 12.0;
  static const double pagePadding = 16.0;
  static const double pageWidePadding = 20.0;
  static const double panelPadding = 20.0;
  static const double compactPanelPadding = 16.0;
  static const double sectionRadius = 26.0;
  static const double dialogRadius = 28.0;
  static const double chipRadius = 999.0;
  static const double compactNavHeight = 86.0;
  static const double regularNavHeight = 94.0;

  static double pageHorizontalPaddingForWidth(double width) {
    if (width < 350) {
      return 14.0;
    }
    if (width < 390) {
      return 16.0;
    }
    if (width < 720) {
      return 20.0;
    }
    if (width < 1200) {
      return 24.0;
    }
    return 28.0;
  }

  static double pageVerticalPaddingForWidth(double width) {
    if (width < 720) {
      return 20.0;
    }
    if (width < 1200) {
      return 24.0;
    }
    return 28.0;
  }

  static double pageVerticalPaddingForSize({
    required double width,
    required double height,
  }) {
    if (height < 430) {
      return 10.0;
    }
    if (height < 560) {
      return 12.0;
    }
    if (height < 700) {
      return width < 720 ? 14.0 : 16.0;
    }
    return pageVerticalPaddingForWidth(width);
  }

  static double panelPaddingForWidth(double width) {
    if (width < 350) {
      return 14.0;
    }
    if (width < 390) {
      return 16.0;
    }
    if (width < 1200) {
      return panelPadding;
    }
    return 22.0;
  }
}
