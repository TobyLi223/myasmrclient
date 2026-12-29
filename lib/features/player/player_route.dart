import 'dart:async';

import 'package:material_ui/material_ui.dart';

PageRoute<void> buildFullPlayerRoute(WidgetBuilder builder) =>
    PageRouteBuilder<void>(
      pageBuilder: (context, animation, secondaryAnimation) =>
          _PlayerDragDismissSurface(child: builder(context)),
      fullscreenDialog: true,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final position =
            Tween<Offset>(
              begin: const Offset(0, 0.055),
              end: Offset.zero,
            ).animate(
              CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
                reverseCurve: Curves.easeInCubic,
              ),
            );
        final opacity = Tween<double>(begin: 0, end: 1).animate(
          CurvedAnimation(
            parent: animation,
            curve: const Interval(0, 0.78, curve: Curves.easeOut),
            reverseCurve: Curves.easeIn,
          ),
        );
        return SlideTransition(
          position: position,
          child: FadeTransition(opacity: opacity, child: child),
        );
      },
    );

class _PlayerDragDismissSurface extends StatefulWidget {
  const _PlayerDragDismissSurface({required this.child});

  final Widget child;

  @override
  State<_PlayerDragDismissSurface> createState() =>
      _PlayerDragDismissSurfaceState();
}

class _PlayerDragDismissSurfaceState extends State<_PlayerDragDismissSurface>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drag;
  int? _pointer;
  Offset? _pointerStart;
  Offset? _lastPosition;
  Duration _lastTimestamp = Duration.zero;
  double _velocityY = 0;

  @override
  void initState() {
    super.initState();
    _drag = AnimationController(vsync: this);
  }

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true ||
        route?.animation?.status != AnimationStatus.completed ||
        event.position.dy > MediaQuery.paddingOf(context).top + 72) {
      return;
    }
    _pointer = event.pointer;
    _pointerStart = event.position;
    _lastPosition = event.position;
    _lastTimestamp = event.timeStamp;
    _velocityY = 0;
    _drag
      ..stop()
      ..value = 0;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final start = _pointerStart;
    if (start == null) return;
    final delta = event.position - start;
    if (delta.dx.abs() > 20 && delta.dx.abs() > delta.dy.abs()) {
      _cancelDrag();
      return;
    }
    if (delta.dy < -8) {
      _cancelDrag();
      return;
    }
    final last = _lastPosition;
    if (last != null) {
      final elapsedMs =
          (event.timeStamp - _lastTimestamp).inMicroseconds / 1000;
      if (elapsedMs > 0) {
        _velocityY = (event.position.dy - last.dy) * 1000 / elapsedMs;
      }
    }
    _lastPosition = event.position;
    _lastTimestamp = event.timeStamp;
    _drag.value = (delta.dy / MediaQuery.sizeOf(context).height).clamp(
      0.0,
      0.48,
    );
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    final dismiss =
        _drag.value >= 0.16 || _velocityY > 760 && _drag.value > 0.045;
    _pointer = null;
    _pointerStart = null;
    if (dismiss) {
      unawaited(_dismiss());
    } else {
      unawaited(
        _drag.animateBack(
          0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _cancelDrag() {
    _pointer = null;
    _pointerStart = null;
    unawaited(
      _drag.animateBack(
        0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  Future<void> _dismiss() async {
    await _drag.animateTo(
      0.34,
      duration: const Duration(milliseconds: 90),
      curve: Curves.easeInCubic,
    );
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final popped = await Navigator.of(context, rootNavigator: true).maybePop();
    if (mounted && !popped) {
      await _drag.animateBack(
        0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: _onPointerUp,
    onPointerCancel: (event) {
      if (event.pointer == _pointer) _cancelDrag();
    },
    child: AnimatedBuilder(
      animation: _drag,
      child: widget.child,
      builder: (context, child) {
        final offset = _drag.value * MediaQuery.sizeOf(context).height;
        return Transform.translate(offset: Offset(0, offset), child: child);
      },
    ),
  );
}
