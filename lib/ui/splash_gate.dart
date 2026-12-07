import 'package:flutter/material.dart';

/// Shows the branded full-screen splash artwork (light or dark, following the
/// phone's theme) on launch, then fades into the app. The app is built
/// underneath the whole time, so it is ready the moment the splash fades.
class SplashGate extends StatefulWidget {
  const SplashGate({
    super.key,
    required this.child,
    this.minDuration = const Duration(milliseconds: 1600),
  });

  final Widget child;
  final Duration minDuration;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  static const _light = 'assets/splash/splash_light.webp';
  static const _dark = 'assets/splash/splash_dark.webp';

  bool _fading = false;
  bool _gone = false;
  bool _precached = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(widget.minDuration, () {
      if (mounted) setState(() => _fading = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_precached) {
      _precached = true;
      precacheImage(const AssetImage(_light), context);
      precacheImage(const AssetImage(_dark), context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!_gone)
          IgnorePointer(
            ignoring: _fading,
            child: AnimatedOpacity(
              opacity: _fading ? 0 : 1,
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeOut,
              onEnd: () {
                if (_fading && mounted) setState(() => _gone = true);
              },
              child: ColoredBox(
                color: dark ? const Color(0xFF0E0714) : const Color(0xFFF2EAFD),
                child: Image.asset(
                  dark ? _dark : _light,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
