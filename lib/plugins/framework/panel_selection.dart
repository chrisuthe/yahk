import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Keeps the sidebar selection across PageView index shifts.
final selectedSettingsPluginProvider = StateProvider<String?>((ref) => null);
