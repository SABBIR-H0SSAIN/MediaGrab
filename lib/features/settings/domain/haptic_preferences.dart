import 'package:equatable/equatable.dart';
import 'package:flutter/services.dart';

/// User-configurable vibration / haptic feedback preferences.
class HapticPreferences extends Equatable {
  const HapticPreferences({
    this.enabled = true,
    this.playerMinimize = true,
    this.playerSeek = true,
    this.playerControls = true,
    this.downloadActions = true,
    this.uiInteractions = true,
  });

  /// Master vibration toggle. When false, no app haptics fire.
  final bool enabled;

  /// Swipe down to minimize video player.
  final bool playerMinimize;

  /// Double-tap skip & timeline scrub bar.
  final bool playerSeek;

  /// 2x speed hold & screen lock/unlock.
  final bool playerControls;

  /// Start, pause/resume & clear download actions.
  final bool downloadActions;

  /// Paste link, theme swatch & quick UI taps.
  final bool uiInteractions;

  int get activePlaceCount =>
      enabled
          ? [
            playerMinimize,
            playerSeek,
            playerControls,
            downloadActions,
            uiInteractions,
          ].where((v) => v).length
          : 0;

  HapticPreferences copyWith({
    bool? enabled,
    bool? playerMinimize,
    bool? playerSeek,
    bool? playerControls,
    bool? downloadActions,
    bool? uiInteractions,
  }) {
    return HapticPreferences(
      enabled: enabled ?? this.enabled,
      playerMinimize: playerMinimize ?? this.playerMinimize,
      playerSeek: playerSeek ?? this.playerSeek,
      playerControls: playerControls ?? this.playerControls,
      downloadActions: downloadActions ?? this.downloadActions,
      uiInteractions: uiInteractions ?? this.uiInteractions,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'playerMinimize': playerMinimize,
    'playerSeek': playerSeek,
    'playerControls': playerControls,
    'downloadActions': downloadActions,
    'uiInteractions': uiInteractions,
  };

  factory HapticPreferences.fromJson(Map<String, dynamic> json) {
    bool readBool(String key) {
      final value = json[key];
      return value is bool ? value : true;
    }

    return HapticPreferences(
      enabled: readBool('enabled'),
      playerMinimize: readBool('playerMinimize'),
      playerSeek: readBool('playerSeek'),
      playerControls: readBool('playerControls'),
      downloadActions: readBool('downloadActions'),
      uiInteractions: readBool('uiInteractions'),
    );
  }

  Future<void> triggerPlayerMinimize() =>
      (enabled && playerMinimize)
          ? HapticFeedback.mediumImpact()
          : Future<void>.value();

  Future<void> triggerPlayerSeek() =>
      (enabled && playerSeek)
          ? HapticFeedback.selectionClick()
          : Future<void>.value();

  Future<void> triggerPlayerControls() =>
      (enabled && playerControls)
          ? HapticFeedback.selectionClick()
          : Future<void>.value();

  Future<void> triggerDownloadAction() =>
      (enabled && downloadActions)
          ? HapticFeedback.lightImpact()
          : Future<void>.value();

  Future<void> triggerUiInteraction() =>
      (enabled && uiInteractions)
          ? HapticFeedback.lightImpact()
          : Future<void>.value();

  @override
  List<Object?> get props => [
    enabled,
    playerMinimize,
    playerSeek,
    playerControls,
    downloadActions,
    uiInteractions,
  ];
}
