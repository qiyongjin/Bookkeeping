import 'package:material_ui/material_ui.dart';

/// 与 Figma「轻记 · Theme」中的 Brand 和 UI 同名。
abstract final class LedgerColors {
  static const blue = Color(0xFF3A86FF);
  static const lilac = Color(0xFFBDB2FF);
  static const pink = Color(0xFFFFD6E0);
  static const blush = Color(0xFFFFF4F4);

  static const balanceGradient = LinearGradient(
    begin: Alignment(-1, -0.4),
    end: Alignment(1, 0.4),
    colors: [lilac, pink],
  );

  static const ink = Color(0xFF17223E);
  static const muted = Color(0xFF5C6884);
  static const emptyText = Color(0xFF6E737D);
  static const paper = Color(0xFFFFFFFF);
  static const bg = Color(0xFFF6F7FC);
  static const line = Color(0xFFE6EAF3);
  static const action = Color(0xFF205ABE);
  static const edit = Color(0xFFFF9149);
  static const delete = Color(0xFFF22251);
  static const danger = Color(0xFFBA3150);
}

ThemeData ledgerTheme() => ThemeData(
  useMaterial3: true,
  appBarTheme: const AppBarThemeData(
    backgroundColor: LedgerColors.bg,
    surfaceTintColor: Colors.transparent,
  ),
  scaffoldBackgroundColor: LedgerColors.bg,
  dividerColor: LedgerColors.line,
  dividerTheme: const DividerThemeData(color: LedgerColors.line),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(foregroundColor: LedgerColors.action),
  ),
  colorScheme: const ColorScheme.light(
    primary: LedgerColors.blue,
    onPrimary: LedgerColors.ink,
    secondary: LedgerColors.lilac,
    onSecondary: LedgerColors.ink,
    tertiary: LedgerColors.pink,
    onTertiary: LedgerColors.ink,
    surface: LedgerColors.paper,
    surfaceContainerLow: LedgerColors.blush,
    onSurface: LedgerColors.ink,
    onSurfaceVariant: LedgerColors.muted,
    error: LedgerColors.danger,
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 54),
      backgroundColor: LedgerColors.blue,
      foregroundColor: LedgerColors.paper,
      textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
  ),
);

enum CategoryTone {
  orange(Color(0xFFC45318)),
  blue(Color(0xFF2265CE)),
  rose(Color(0xFFB73577)),
  teal(Color(0xFF087D83)),
  violet(Color(0xFF7045C3)),
  green(Color(0xFF12815A)),
  amber(Color(0xFFAC670A)),
  red(Color(0xFFCC3D4E)),
  slate(Color(0xFF556782)),
  brown(Color(0xFF925333));

  const CategoryTone(this.color);
  final Color color;
}
