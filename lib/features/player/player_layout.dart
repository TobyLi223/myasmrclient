import 'playback_controller.dart';

/// Height reserved by the global mini player when a track is available.
const double miniPlayerBottomInset = 96;

double miniPlayerInset(PlaybackController? controller) =>
    controller?.currentTrack == null ? 0 : miniPlayerBottomInset;
