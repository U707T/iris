import 'dart:math';

import 'package:media_kit/media_kit.dart';

/// Windows mpv may report only coded dimensions while opening paused media.
/// Use one complete pair, preferring the aspect-corrected display dimensions.
Point<int>? windowsVideoSize(VideoParams params) {
  var width = params.dw ?? 0;
  var height = params.dh ?? 0;
  if (width <= 0 || height <= 0) {
    width = params.w ?? 0;
    height = params.h ?? 0;
  }
  if (width <= 0 || height <= 0) return null;
  return (params.rotate ?? 0) % 180 == 90
      ? Point(height, width)
      : Point(width, height);
}
