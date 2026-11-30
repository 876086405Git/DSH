import 'package:flutter/foundation.dart';

/// A clip playing on a texture (wallpaper_video.dart), as the backdrop shows it
/// (lib/ui/theme/backdrop.dart): its texture once a frame is on it (null before), and the quarter
/// turns that set it upright. Notifies when either changes.
abstract interface class ClipTexture implements Listenable {
  int? get texture;
  int get quarterTurns;
}
