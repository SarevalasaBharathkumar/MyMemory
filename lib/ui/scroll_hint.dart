import 'package:flutter/material.dart';

/// Wraps any horizontally scrolling widget and shows a dark-violet arrow on the
/// left and/or right edge whenever there is more content in that direction.
///
/// Nothing is hardcoded: it reads the real scroll position and content size, so
/// the arrows appear only when the row actually overflows, update as the user
/// scrolls, and disappear when everything fits. Tapping an arrow scrolls that
/// way. Use it for toolbars, chip rows, tab strips, etc.:
///
/// ```dart
/// ScrollHint(
///   fadeColor: backgroundBehindTheRow,
///   builder: (context, controller) => ListView(
///     controller: controller,
///     scrollDirection: Axis.horizontal,
///     children: [...],
///   ),
/// )
/// ```
class ScrollHint extends StatefulWidget {
  const ScrollHint({
    super.key,
    required this.builder,
    required this.fadeColor,
    this.edgeWidth = 40,
  });

  /// Build the scrollable and attach the given controller to it.
  final Widget Function(BuildContext context, ScrollController controller) builder;

  /// The colour behind the row, so the arrows fade in over the content cleanly.
  final Color fadeColor;

  final double edgeWidth;

  @override
  State<ScrollHint> createState() => _ScrollHintState();
}

class _ScrollHintState extends State<ScrollHint> {
  final _controller = ScrollController();
  bool _moreLeft = false;
  bool _moreRight = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _update(ScrollMetrics m) {
    // Ignore tiny remainders so the arrow doesn't flicker at the very ends.
    final left = m.pixels > 4;
    final right = m.maxScrollExtent - m.pixels > 4;
    if (left == _moreLeft && right == _moreRight) return;
    // Notifications can arrive during layout; apply the change after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _moreLeft = left;
        _moreRight = right;
      });
    });
  }

  void _scrollBy(double factor) {
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    final target = (pos.pixels + pos.viewportDimension * factor)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent);
    _controller.animateTo(target,
        duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      // Fires when the content size changes (and on first layout).
      onNotification: (n) {
        _update(n.metrics);
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          _update(n.metrics);
          return false;
        },
        child: Stack(
          children: [
            widget.builder(context, _controller),
            _edge(left: true, visible: _moreLeft),
            _edge(left: false, visible: _moreRight),
          ],
        ),
      ),
    );
  }

  Widget _edge({required bool left, required bool visible}) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // A light badge with a dark-violet arrow reads clearly on both themes.
    final badge = dark ? cs.primary : cs.primaryContainer;
    const violet = Color(0xFF2E1A7A);
    return Positioned(
      left: left ? 0 : null,
      right: left ? null : 0,
      top: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: Container(
            width: widget.edgeWidth,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: left ? Alignment.centerLeft : Alignment.centerRight,
                end: left ? Alignment.centerRight : Alignment.centerLeft,
                colors: [widget.fadeColor, widget.fadeColor.withValues(alpha: 0)],
              ),
            ),
            child: Material(
              color: badge,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _scrollBy(left ? -0.6 : 0.6),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    left ? Icons.chevron_left : Icons.chevron_right,
                    size: 22,
                    color: violet,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
