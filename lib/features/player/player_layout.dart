import 'playback_controller.dart';

/// Height reserved by the global mini player when a track is available.
const double miniPlayerBottomInset = 96;
const double mainShellNavigationBarHeight = 72;

double miniPlayerInset(PlaybackController? controller) =>
    controller?.currentTrack == null ? 0 : miniPlayerBottomInset;

double mainShellBottomInset(
  PlaybackController? controller, {
  required double safeAreaBottom,
  bool includeNavigationBar = true,
}) =>
    miniPlayerInset(controller) +
    (includeNavigationBar ? mainShellNavigationBarHeight : 0) +
    safeAreaBottom;
