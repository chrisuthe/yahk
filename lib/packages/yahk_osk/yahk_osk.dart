/// A self-contained on-screen keyboard for Flutter apps on platforms that
/// lack a system IME (e.g. flutter-pi on Raspberry Pi).
///
/// This package is designed to be extracted to a standalone Dart package.
/// It does not depend on any host-app code; host apps inject their own
/// theme and configuration via [YahkOskTheme] and [YahkOskControl].
///
/// Usage:
/// ```dart
/// void main() {
///   runApp(
///     MaterialApp(
///       builder: (context, child) => YahkOskScope(
///         control: YahkOskControl.install(),
///         theme: const YahkOskTheme(),
///         child: child!,
///       ),
///       home: ...,
///     ),
///   );
/// }
/// ```
library yahk_osk;

export 'src/layouts/builtin_layouts.dart';
export 'src/layouts/keyboard_layout.dart';
export 'src/osk_control.dart';
export 'src/osk_scope.dart';
export 'src/osk_theme.dart';
