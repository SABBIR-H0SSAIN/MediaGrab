import 'package:flutter/material.dart';

/// Curated accent palettes selectable in Appearance settings.
enum AppThemePalette {
  blue('Ocean Blue', Color(0xFF2563EB)),
  indigo('Royal Indigo', Color(0xFF4F46E5)),
  purple('Electric Violet', Color(0xFF7C3AED)),
  teal('Emerald Teal', Color(0xFF0D9488)),
  green('Forest Green', Color(0xFF16A34A)),
  rose('Crimson Rose', Color(0xFFE11D48)),
  orange('Sunset Orange', Color(0xFFEA580C)),
  slate('Mono Slate', Color(0xFF475569));

  const AppThemePalette(this.label, this.seedColor);

  final String label;
  final Color seedColor;
}

class AppColors {
  AppColors._();

  static const seedColor = Color(0xFF2563EB);

  // Modern Blue & Brand Palette
  static const primaryBlue = Color(0xFF2563EB);
  static const primaryBlueLight = Color(0xFF60A5FA);
  static const primaryBlueDark = Color(0xFF1D4ED8);

  // Legacy Purple Palette (retained for compatibility)
  static const primaryPurple = Color(0xFF7C3AED);
  static const primaryPurpleLight = Color(0xFF8B5CF6);
  static const primaryPurpleDark = Color(0xFF6D28D9);
  static const accentLavender = Color(0xFFA78BFA);

  // Dark & AMOLED Tokens (neutral slate-dark)
  static const darkBackground = Color(0xFF0B101B);
  static const darkSurface = Color(0xFF131A29);
  static const darkSurfaceBorder = Color(0xFF263147);
  static const darkSurfaceElevated = Color(0xFF1C2538);

  // Light Tokens
  static const lightBackground = Color(0xFFF8F9FD);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightSurfaceBorder = Color(0xFFE5E7EB);
  static const lightSurfaceElevated = Color(0xFFF1F3F9);

  // Text Tokens
  static const textPrimary = Color(0xFFFFFFFF);
  static const textMuted = Color(0xFF8E8EA8);
  static const textSubtle = Color(0xFF5A5A72);

  static const textLightPrimary = Color(0xFF111827);
  static const textLightMuted = Color(0xFF6B7280);
  static const textLightSubtle = Color(0xFF9CA3AF);

  static const primaryGradient = LinearGradient(
    colors: [primaryBlueLight, primaryBlueDark],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  // Platform brand colors
  static const youtubeRed = Color(0xFFFF0000);
  static const facebookBlue = Color(0xFF1877F2);
  static const instagramPink = Color(0xFFE1306C);
  static const instagramPurple = Color(0xFF833AB4);
  static const instagramOrange = Color(0xFFF77737);
}
