import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../panel_selection.dart';

mixin DebouncedEdit<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  Timer? _timer;
  VoidCallback? _pending;
  bool edited = false;

  @override
  void initState() {
    super.initState();
    // Selection changes before Flutter removes the old panel, so even a
    // custom writer can still read its original WidgetRef.
    ref.listenManual(selectedSettingsPluginProvider, (_, _) => _flush());
  }

  void scheduleEdit(VoidCallback? write) {
    edited = true;
    _timer?.cancel();
    _pending = write;
    if (write != null) {
      _timer = Timer(const Duration(milliseconds: 300), _flush);
    }
  }

  void _flush() {
    _timer?.cancel();
    final write = _pending;
    _pending = null;
    write?.call();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
