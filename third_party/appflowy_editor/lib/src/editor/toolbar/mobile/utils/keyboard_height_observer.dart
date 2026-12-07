import 'package:flutter/widgets.dart';

typedef KeyboardHeightCallback = void Function(double height);

/// Reports the on-screen keyboard height to multiple listeners.
///
/// Uses Flutter's own view insets instead of the `keyboard_height_plugin`
/// plugin (which does not build against current Android SDKs).
class KeyboardHeightObserver with WidgetsBindingObserver {
  KeyboardHeightObserver._() {
    WidgetsBinding.instance.addObserver(this);
  }

  static final KeyboardHeightObserver instance = KeyboardHeightObserver._();
  static double currentKeyboardHeight = 0;

  final List<KeyboardHeightCallback> _listeners = [];

  void addListener(KeyboardHeightCallback listener) {
    _listeners.add(listener);
  }

  void removeListener(KeyboardHeightCallback listener) {
    _listeners.remove(listener);
  }

  void dispose() {
    _listeners.clear();
  }

  @override
  void didChangeMetrics() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final view = views.first;
    final height = view.viewInsets.bottom / view.devicePixelRatio;
    notify(height);
  }

  void notify(double height) {
    if (height == currentKeyboardHeight) return;
    currentKeyboardHeight = height;
    for (final listener in List.of(_listeners)) {
      listener(height);
    }
  }
}
