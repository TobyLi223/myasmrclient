import 'playback_controller.dart';

/// Height reserved by the global mini player when a track is available.
const double miniPlayerBottomInset = 96;

/// Vertical space reserved for the navigation dock, including its visual
/// margins. The glass surface itself is 45 dp high; the extra space keeps each
/// destination's touch target at the platform's 48 dp minimum.
const double mainShellNavigationBarHeight = 64;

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
