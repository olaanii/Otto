import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Device-level visual preferences used by the redesigned Settings workspace.
final appThemeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.dark);

final reducedMotionProvider = StateProvider<bool>((ref) => false);
final largeTextProvider = StateProvider<bool>((ref) => false);
