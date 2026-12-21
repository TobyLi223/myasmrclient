import 'dart:async';

import 'package:flutter/widgets.dart';

/// Wraps app content with a black screen saver while audio is playing.
///
/// The overlay appears after [idleTimeout] without a pointer press and clears
/// on touch. Set [enabled] from the persisted burn-in preference and
/// [isPlaying] from the active playback state.
class BurnInProtectionOverlay extends StatefulWidget {
  const BurnInProtectionOverlay({
    super.key,
    required this.enabled,
    required this.isPlaying,
    required this.child,
    this.idleTimeout = const Duration(minutes: 1),
  });

  final bool enabled;
  final bool isPlaying;
  final Widget child;
  final Duration idleTimeout;

  @override
  State<BurnInProtectionOverlay> createState() =>
      _BurnInProtectionOverlayState();
}

class _BurnInProtectionOverlayState extends State<BurnInProtectionOverlay>
    with WidgetsBindingObserver {
  Timer? _idleTimer;
  bool _visible = false;
  bool _isForeground = true;

  bool get _shouldRun => widget.enabled && widget.isPlaying;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restartTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      _visible = false;
      _restartTimer();
      if (mounted) setState(() {});
      return;
    }
    _isForeground = false;
    _idleTimer?.cancel();
    if (mounted) setState(() => _visible = false);
  }

  @override
  void didUpdateWidget(covariant BurnInProtectionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.isPlaying != widget.isPlaying ||
        oldWidget.idleTimeout != widget.idleTimeout) {
      if (!_shouldRun && _visible) _visible = false;
      _restartTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idleTimer?.cancel();
    super.dispose();
  }

  void _restartTimer() {
    _idleTimer?.cancel();
    if (!_isForeground || !_shouldRun || widget.idleTimeout <= Duration.zero) {
      if (_visible && mounted) setState(() => _visible = false);
      return;
    }
    _idleTimer = Timer(widget.idleTimeout, () {
      if (mounted && _isForeground && _shouldRun) {
        setState(() => _visible = true);
      }
    });
  }

  void _handleTouch() {
    if (!_shouldRun) return;
    if (_visible) setState(() => _visible = false);
    _restartTimer();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.deferToChild,
      onPointerDown: (_) => _handleTouch(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_isForeground && _visible && _shouldRun)
            Positioned.fill(
              child: GestureDetector(
                key: const ValueKey('burn-in-protection-overlay'),
                behavior: HitTestBehavior.opaque,
                onTap: _handleTouch,
                child: const ColoredBox(color: Color(0xFF000000)),
              ),
            ),
        ],
      ),
    );
  }
}
