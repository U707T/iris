import 'package:iris/models/file.dart';

class Formats {
  static const List<String> audio = [
    'aac',
    'aiff',
    'alac',
    'amr',
    'ape',
    'caf',
    'cda',
    'dsd',
    'dts',
    'flac',
    'm4a',
    'midi',
    // MP2 是 MPEG-1/2 音频层 II（广播与老素材常见）。它以前在视频表里，
    // 于是 .mp2 音频会走视频分支（黑屏 + 没有封面，还会进短视频模式）。
    'mp2',
    'mp3',
    'mpc',
    'oga',
    'ogg',
    'opus',
    // `.raw` 既可能是 RAW 音频也可能是相机 RAW 照片。两条表里都出现过，
    // 而 audio 先查，所以实际一直按音频处理 —— 保留这个既有行为，
    // 图片表里不再重复声明（重复声明只会让人误以为它会按图片处理）。
    'raw',
    'spx',
    'tak',
    'tta',
    'wav',
    'wma',
    'wv',
  ];

  static const List<String> video = [
    '3gp',
    'amv',
    'asf',
    'avi',
    'divx',
    'dpx',
    'drc',
    'dv',
    'f4v',
    'flv',
    'h264',
    'h265',
    'hevc',
    'm2ts',
    'm4p',
    'm4v',
    'mkv',
    'mng',
    'mov',
    'mp4',
    'mpe',
    'mpeg',
    'mpg',
    'mpv',
    'mts',
    'mxf',
    'nsv',
    'ogv',
    'qt',
    'rm',
    'rmvb',
    'ts',
    'vob',
    'webm',
    'wmv',
    'yuv',
  ];

  static const List<String> image = [
    'avif',
    'bmp',
    'exif',
    'gif',
    'heif',
    'ico',
    'jpeg',
    'jpg',
    'pbm',
    'pgm',
    'png',
    'ppm',
    'svg',
    'tiff',
    'webp',
  ];
}

ContentType checkContentType(String name) {
  final fileTypeMap = {
    ContentType.audio: Formats.audio,
    ContentType.video: Formats.video,
    ContentType.image: Formats.image,
  };

  for (var entry in fileTypeMap.entries) {
    if (entry.value.any((format) => name.toLowerCase().endsWith('.$format'))) {
      return entry.key;
    }
  }

  return ContentType.other;
}

bool isMediaFile(String name) =>
    checkContentType(name) == ContentType.video ||
    checkContentType(name) == ContentType.audio;

/// 名字 / URL 的媒体类型。
///
/// URL 先去掉 query 与 fragment：`.../a.mp3?token=1` 的扩展名是 mp3，
/// 而不是 `mp3?token=1`。
ContentType mediaTypeOf(String nameOrUri) {
  final uri = Uri.tryParse(nameOrUri);
  final path = uri != null && uri.hasScheme ? uri.path : nameOrUri;
  return checkContentType(path);
}

/// 给"来路不明"的条目（系统选择器 / 外部 Intent / 命令行）构造 [FileItem]。
///
/// 类型必须从名字推出来，**不能落到构造函数的默认值上**：以前默认 `video`，
/// 于是用系统选择器打开的 mp3 会走视频分支 —— 黑屏、没有封面，还会被算进
/// 短视频模式与画中画。
/// [fallback] 用于名字里看不出类型的情况：本地文件保持 `other`（当作没有画面
/// 也没有封面），URL 流则按视频处理 —— 拿不到扩展名时那是唯一的乐观选择。
FileItem fileItemFromUri(
  String uri, {
  String? name,
  int size = 0,
  ContentType fallback = ContentType.other,
}) {
  final label = (name == null || name.isEmpty) ? uri : name;
  final type = mediaTypeOf(label);
  return FileItem(
    name: label,
    uri: uri,
    size: size,
    type: type == ContentType.other ? fallback : type,
  );
}
