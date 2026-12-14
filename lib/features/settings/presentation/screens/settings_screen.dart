import '../../../player/presentation/widgets/playback_settings_section.dart';
import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/permission_utils.dart';
import '../../../../shared/widgets/brand_artwork.dart';
import '../../domain/haptic_preferences.dart';
import '../providers/settings_provider.dart';
import '../widgets/settings_section.dart';
import '../widgets/theme_selector.dart';

/// Full settings screen allowing users to configure Appearance, Download preferences,
/// and inspect application information and licenses.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const String githubRepoUrl =
      'https://github.com/SABBIR-H0SSAIN/MediaGrab';

  void _showVideoQualityDialog(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) {
    const qualities = ['Best', '1080p', '720p', '480p', '360p', 'Audio Only'];

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Default Video Quality'),
          contentPadding: const EdgeInsets.symmetric(vertical: 16),
          content: SingleChildScrollView(
            child: RadioGroup<String>(
              groupValue: current,
              onChanged: (val) {
                if (val != null) {
                  ref
                      .read(settingsProvider.notifier)
                      .setDefaultVideoQuality(val);
                  Navigator.of(dialogContext).pop();
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children:
                    qualities.map((quality) {
                      return RadioListTile<String>(
                        title: Text(quality),
                        value: quality,
                      );
                    }).toList(),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  void _showAudioFormatDialog(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) {
    const formats = ['MP3', 'M4A', 'OPUS'];

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Default Audio Format'),
          contentPadding: const EdgeInsets.symmetric(vertical: 16),
          content: SingleChildScrollView(
            child: RadioGroup<String>(
              groupValue: current,
              onChanged: (val) {
                if (val != null) {
                  ref
                      .read(settingsProvider.notifier)
                      .setDefaultAudioFormat(val);
                  Navigator.of(dialogContext).pop();
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children:
                    formats.map((format) {
                      return RadioListTile<String>(
                        title: Text(format),
                        value: format,
                      );
                    }).toList(),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _selectDownloadFolder(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final hasPermission =
        await PermissionUtils.checkAndRequestStoragePermission(context);
    if (!hasPermission && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Storage permission is required to save to custom directories. Please grant access.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }

    if (!context.mounted) return;
    final selectedDirectory = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select Download Folder',
    );
    if (selectedDirectory != null && selectedDirectory.trim().isNotEmpty) {
      final trimmed = selectedDirectory.trim();
      if (Platform.isAndroid) {
        final isWritable = await PermissionUtils.isFolderWritable(trimmed);
        if (!isWritable) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text(
                  'Selected folder is not writable by Android. Please grant All Files access or select another folder.',
                ),
                behavior: SnackBarBehavior.floating,
                action: SnackBarAction(
                  label: 'Retry Permission',
                  onPressed: () {
                    PermissionUtils.checkAndRequestStoragePermission(context);
                  },
                ),
              ),
            );
          }
          return;
        }
      }

      await ref.read(settingsProvider.notifier).setDownloadDirectory(trimmed);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Download folder updated: $trimmed'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _openGitHub(BuildContext context) async {
    final uri = Uri.parse(githubRepoUrl);
    var opened = false;
    try {
      if (await canLaunchUrl(uri)) {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      opened = false;
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open GitHub link'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _openLicenses(BuildContext context, String appVersion) {
    showLicensePage(
      context: context,
      applicationName: AppConstants.appName,
      applicationVersion: appVersion,
      applicationIcon: const MediaGrabMark(size: 64),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final theme = Theme.of(context);
    final isLightMode = settings.themeMode == ThemeMode.light;

    final subColor = theme.colorScheme.onSurfaceVariant;
    final iconColor = theme.colorScheme.onSurfaceVariant;
    final textColor = theme.colorScheme.onSurface;
    final sliderInactive = theme.colorScheme.outlineVariant;

    final appVersion = ref
        .watch(appVersionProvider)
        .maybeWhen(
          data: (val) => val,
          orElse: () => 'v${AppConstants.appVersion}',
        );

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 80,
        title: const Text(
          'Settings',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        centerTitle: false,
        scrolledUnderElevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // Appearance Section
          SettingsSection(
            title: 'Appearance',
            children: [
              ListTile(
                leading: Icon(
                  Icons.brightness_medium_outlined,
                  color: iconColor,
                ),
                title: const Text(
                  'Theme mode',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  settings.themeModeLabel,
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                trailing: Icon(Icons.chevron_right_rounded, color: iconColor),
                onTap: () => showThemeSelectorDialog(context),
              ),
              _ColorThemePickerTile(
                selectedPalette: settings.themePalette,
                dynamicColorsEnabled: settings.dynamicColors,
                onSelect: (palette) {
                  unawaited(
                    ref.read(settingsProvider).haptics.triggerUiInteraction(),
                  );
                  ref.read(settingsProvider.notifier).setThemePalette(palette);
                },
              ),
              SwitchListTile(
                secondary: Icon(Icons.nightlight_outlined, color: iconColor),
                title: const Text(
                  'AMOLED Dark Mode',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  isLightMode
                      ? 'Only available in Dark or System theme'
                      : 'Pure black background for OLED screens',
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                value: settings.amoledDark && !isLightMode,
                onChanged:
                    isLightMode
                        ? null
                        : (val) => ref
                            .read(settingsProvider.notifier)
                            .setAmoledDark(val),
              ),
              SwitchListTile(
                secondary: Icon(Icons.palette_outlined, color: iconColor),
                title: const Text(
                  'Dynamic Colors',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  'Match with your wallpaper accent color',
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                value: settings.dynamicColors,
                onChanged:
                    (val) => ref
                        .read(settingsProvider.notifier)
                        .setDynamicColors(val),
              ),
            ],
          ),

          const PlaybackSettingsSection(),

          // Vibration Feedback Section
          SettingsSection(
            title: 'Vibration Feedback',
            children: [
              SwitchListTile(
                key: const ValueKey('haptics_master_switch'),
                secondary: Icon(Icons.vibration_rounded, color: iconColor),
                title: const Text(
                  'Vibration feedback',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  'Haptic response for gestures and controls',
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                value: settings.haptics.enabled,
                onChanged:
                    (val) => ref
                        .read(settingsProvider.notifier)
                        .setHaptics(settings.haptics.copyWith(enabled: val)),
              ),
              _HapticPlacesTile(
                haptics: settings.haptics,
                onChanged:
                    (updated) => ref
                        .read(settingsProvider.notifier)
                        .setHaptics(updated),
              ),
            ],
          ),

          // Download Section
          SettingsSection(
            title: 'Download',
            children: [
              ListTile(
                leading: Icon(Icons.videocam_outlined, color: iconColor),
                title: const Text(
                  'Default Video Quality',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  settings.defaultVideoQuality,
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                trailing: Icon(Icons.chevron_right_rounded, color: iconColor),
                onTap:
                    () => _showVideoQualityDialog(
                      context,
                      ref,
                      settings.defaultVideoQuality,
                    ),
              ),
              ListTile(
                leading: Icon(Icons.music_note_outlined, color: iconColor),
                title: const Text(
                  'Default Audio Format',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  settings.defaultAudioFormat,
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                trailing: Icon(Icons.chevron_right_rounded, color: iconColor),
                onTap:
                    () => _showAudioFormatDialog(
                      context,
                      ref,
                      settings.defaultAudioFormat,
                    ),
              ),
              ListTile(
                leading: Icon(Icons.layers_outlined, color: iconColor),
                title: const Text(
                  'Max Concurrent Downloads',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Slider(
                          value: settings.maxConcurrentDownloads.toDouble(),
                          min: 1,
                          max: 5,
                          divisions: 4,
                          activeColor: theme.colorScheme.primary,
                          inactiveColor: sliderInactive,
                          thumbColor: theme.colorScheme.primary,
                          label: '${settings.maxConcurrentDownloads}',
                          onChanged: (val) {
                            ref
                                .read(settingsProvider.notifier)
                                .setMaxConcurrentDownloads(val.round());
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${settings.maxConcurrentDownloads}',
                        style: TextStyle(
                          color: textColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SwitchListTile(
                secondary: Icon(
                  Icons.signal_cellular_alt_rounded,
                  color: iconColor,
                ),
                title: const Text(
                  'Download over cellular',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  settings.downloadOverCellular
                      ? 'Allow downloading using mobile data'
                      : 'Download over Wi-Fi only',
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                value: settings.downloadOverCellular,
                onChanged:
                    (val) => ref
                        .read(settingsProvider.notifier)
                        .setDownloadOverCellular(val),
              ),
            ],
          ),

          SettingsSection(
            title: 'Storage',
            children: [
              ListTile(
                leading: Icon(Icons.folder_open_rounded, color: iconColor),
                title: const Text(
                  'Storage Location',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  settings.downloadDirectory.isNotEmpty
                      ? settings.downloadDirectory
                      : 'Default (${AppConstants.defaultDownloadDirectory})',
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                trailing:
                    settings.downloadDirectory.isNotEmpty
                        ? IconButton(
                          icon: Icon(Icons.clear_rounded, color: iconColor),
                          tooltip: 'Reset Default',
                          onPressed: () async {
                            await ref
                                .read(settingsProvider.notifier)
                                .setDownloadDirectory('');
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Download folder reset to default',
                                  ),
                                ),
                              );
                            }
                          },
                        )
                        : Icon(Icons.chevron_right_rounded, color: iconColor),
                onTap: () => _selectDownloadFolder(context, ref),
              ),
            ],
          ),

          // About Section
          SettingsSection(
            title: 'About',
            children: [
              ListTile(
                leading: const MediaGrabMark(size: 32),
                title: const Text(
                  'App version',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  appVersion,
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
              ),
              ListTile(
                leading: Icon(Icons.code_rounded, color: iconColor),
                title: const Text(
                  'GitHub',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  'Source code & project tracker',
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                trailing: Icon(
                  Icons.open_in_new_rounded,
                  size: 20,
                  color: iconColor,
                ),
                onTap: () => _openGitHub(context),
              ),
              ListTile(
                leading: Icon(Icons.description_outlined, color: iconColor),
                title: const Text(
                  'Licenses',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
                subtitle: Text(
                  'Open source licenses & attributions',
                  style: TextStyle(color: subColor, fontSize: 12),
                ),
                trailing: Icon(Icons.chevron_right_rounded, color: iconColor),
                onTap: () => _openLicenses(context, appVersion),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ColorThemePickerTile extends StatefulWidget {
  const _ColorThemePickerTile({
    required this.selectedPalette,
    required this.dynamicColorsEnabled,
    required this.onSelect,
  });

  final AppThemePalette selectedPalette;
  final bool dynamicColorsEnabled;
  final ValueChanged<AppThemePalette> onSelect;

  @override
  State<_ColorThemePickerTile> createState() => _ColorThemePickerTileState();
}

class _ColorThemePickerTileState extends State<_ColorThemePickerTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeLabel =
        widget.dynamicColorsEnabled
            ? 'Dynamic (Wallpaper)'
            : widget.selectedPalette.label;
    final activeDotColor =
        widget.dynamicColorsEnabled
            ? scheme.primary
            : widget.selectedPalette.seedColor;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          key: const ValueKey('color_theme_toggle'),
          leading: Icon(Icons.color_lens_outlined, color: scheme.onSurfaceVariant),
          title: const Text(
            'Color Theme',
            style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
          ),
          subtitle: Text(
            activeLabel,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: activeDotColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.8),
                    width: 1,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: _expanded ? 0.5 : 0.0,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          onTap: () => setState(() => _expanded = !_expanded),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child:
              _expanded
                  ? Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children:
                          AppThemePalette.values.map((palette) {
                            final isSelected =
                                !widget.dynamicColorsEnabled &&
                                widget.selectedPalette == palette;
                            final checkColor =
                                ThemeData.estimateBrightnessForColor(
                                          palette.seedColor,
                                        ) ==
                                        Brightness.dark
                                    ? Colors.white
                                    : Colors.black;
                            return Tooltip(
                              message: palette.label,
                              child: Semantics(
                                label: palette.label,
                                selected: isSelected,
                                button: true,
                                child: InkWell(
                                  key: ValueKey('theme_palette_${palette.name}'),
                                  customBorder: const CircleBorder(),
                                  onTap: () => widget.onSelect(palette),
                                  child: SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: Center(
                                      child: AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 200,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        width: isSelected ? 40 : 34,
                                        height: isSelected ? 40 : 34,
                                        padding: EdgeInsets.all(
                                          isSelected ? 3 : 0,
                                        ),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border:
                                              isSelected
                                                  ? Border.all(
                                                    color: scheme.onSurface,
                                                    width: 2,
                                                  )
                                                  : Border.all(
                                                    color: scheme.outlineVariant
                                                        .withValues(alpha: 0.6),
                                                    width: 1,
                                                  ),
                                        ),
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 200,
                                          ),
                                          curve: Curves.easeOutCubic,
                                          decoration: BoxDecoration(
                                            color: palette.seedColor,
                                            shape: BoxShape.circle,
                                          ),
                                          child: AnimatedSwitcher(
                                            duration: const Duration(
                                              milliseconds: 180,
                                            ),
                                            child:
                                                isSelected
                                                    ? Icon(
                                                      Icons.check_rounded,
                                                      key: ValueKey(
                                                        'check_${palette.name}',
                                                      ),
                                                      size: 18,
                                                      color: checkColor,
                                                    )
                                                    : const SizedBox.shrink(),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                    ),
                  )
                  : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _HapticPlacesTile extends StatefulWidget {
  const _HapticPlacesTile({
    required this.haptics,
    required this.onChanged,
  });

  final HapticPreferences haptics;
  final ValueChanged<HapticPreferences> onChanged;

  @override
  State<_HapticPlacesTile> createState() => _HapticPlacesTileState();
}

class _HapticPlacesTileState extends State<_HapticPlacesTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final haptics = widget.haptics;
    final subColor = scheme.onSurfaceVariant;
    final subtitleText =
        haptics.enabled
            ? '${haptics.activePlaceCount} of 5 places enabled'
            : 'All disabled';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          key: const ValueKey('haptics_places_toggle'),
          leading: Icon(Icons.tune_rounded, color: subColor),
          title: const Text(
            'Per-action vibration',
            style: TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
          ),
          subtitle: Text(
            subtitleText,
            style: TextStyle(color: subColor, fontSize: 12),
          ),
          trailing: AnimatedRotation(
            turns: _expanded ? 0.5 : 0.0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: subColor,
            ),
          ),
          onTap: () => setState(() => _expanded = !_expanded),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child:
              _expanded
                  ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SwitchListTile(
                        key: const ValueKey('haptics_player_minimize'),
                        title: const Text(
                          'Player swipe-down minimize',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          'Vibrate when minimizing the video player',
                          style: TextStyle(color: subColor, fontSize: 12),
                        ),
                        value: haptics.playerMinimize,
                        onChanged:
                            haptics.enabled
                                ? (val) => widget.onChanged(
                                  haptics.copyWith(playerMinimize: val),
                                )
                                : null,
                      ),
                      SwitchListTile(
                        key: const ValueKey('haptics_player_seek'),
                        title: const Text(
                          'Player seek & scrub bar',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          'Double-tap skip and bottom scrub bar',
                          style: TextStyle(color: subColor, fontSize: 12),
                        ),
                        value: haptics.playerSeek,
                        onChanged:
                            haptics.enabled
                                ? (val) => widget.onChanged(
                                  haptics.copyWith(playerSeek: val),
                                )
                                : null,
                      ),
                      SwitchListTile(
                        key: const ValueKey('haptics_player_controls'),
                        title: const Text(
                          'Player 2× hold & screen lock',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          'Long-press 2× speed and lock controls',
                          style: TextStyle(color: subColor, fontSize: 12),
                        ),
                        value: haptics.playerControls,
                        onChanged:
                            haptics.enabled
                                ? (val) => widget.onChanged(
                                  haptics.copyWith(playerControls: val),
                                )
                                : null,
                      ),
                      SwitchListTile(
                        key: const ValueKey('haptics_download_actions'),
                        title: const Text(
                          'Download & queue actions',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          'Starting, pausing, and clearing downloads',
                          style: TextStyle(color: subColor, fontSize: 12),
                        ),
                        value: haptics.downloadActions,
                        onChanged:
                            haptics.enabled
                                ? (val) => widget.onChanged(
                                  haptics.copyWith(downloadActions: val),
                                )
                                : null,
                      ),
                      SwitchListTile(
                        key: const ValueKey('haptics_ui_interactions'),
                        title: const Text(
                          'Paste & UI interactions',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          'Clipboard paste and theme selection',
                          style: TextStyle(color: subColor, fontSize: 12),
                        ),
                        value: haptics.uiInteractions,
                        onChanged:
                            haptics.enabled
                                ? (val) => widget.onChanged(
                                  haptics.copyWith(uiInteractions: val),
                                )
                                : null,
                      ),
                    ],
                  )
                  : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
