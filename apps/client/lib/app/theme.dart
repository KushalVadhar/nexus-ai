import 'package:flutter/material.dart';

final nexusTheme = ThemeData(
  scaffoldBackgroundColor: const Color(0xfffaf9f5),
  colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff22685c))
      .copyWith(
        primary: const Color(0xff216457),
        surface: const Color(0xfffaf9f5),
        onSurface: const Color(0xff202e2a),
        secondaryContainer: const Color(0xffdceee6),
        outlineVariant: const Color(0xffd8dfd8),
      ),
  drawerTheme: const DrawerThemeData(backgroundColor: Color(0xffeef2eb)),
  listTileTheme: ListTileThemeData(
    selectedTileColor: const Color(0xffd4e7dc),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  ),
  chipTheme: const ChipThemeData(backgroundColor: Colors.white),
  useMaterial3: true,
);
