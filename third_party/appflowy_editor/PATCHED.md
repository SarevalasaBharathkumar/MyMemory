# Local copy of appflowy_editor 6.2.0

Vendored because 6.2.0 does not compile with Flutter 3.47:
`DeltaTextInputService` was missing `TextInputClient.onFocusReceived()`.
The only change is that one method in
`lib/src/editor/editor_component/service/ime/delta_input_service.dart`.
Delete this folder and switch back to the pub.dev package once upstream fixes it.

Second change: the `file_picker` plugin was removed (it does not build against
Android SDK 36 and the app never uses the editor's own upload UI). Its types are
replaced by small local stand-ins in `lib/src/editor/util/file_picker/`.

Third change: removed the `keyboard_height_plugin` and `device_info_plus`
plugins. `KeyboardHeightObserver` now reads Flutter's own view insets.

Fourth change: `image_block_component.dart` shows the image menu (used for our
"remove image" button) immediately on Android/iOS, because touch screens never
trigger the mouse-hover that normally reveals it.

Fifth change: `lib/src/extensions/url_launcher_extension.dart` — `safeLaunchUrl`
no longer asks `canLaunchUrl` (always false for web links on Android 11+) and
opens links with `LaunchMode.externalApplication`, defaulting to `https://`.
