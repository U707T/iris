import 'package:flutter_test/flutter_test.dart';
import 'package:iris/models/file.dart';
import 'package:iris/utils/check_content_type.dart';

/// 外部来源（系统选择器 / Intent / 命令行）的类型推断。
///
/// 回归：`FileItem.type` 曾经默认 `video`，于是"系统选择器打开的 mp3"被当成
/// 视频 —— 黑屏、没有封面，还会被算进短视频模式与画中画。
void main() {
  test('音频按名字推断成 audio（不再默认视频）', () {
    expect(
      fileItemFromUri('content://doc/a.mp3', name: 'a.mp3').type,
      ContentType.audio,
    );
    expect(
      fileItemFromUri('content://doc/b.flac', name: 'b.flac').type,
      ContentType.audio,
    );
  });

  test('视频仍然是 video', () {
    expect(
      fileItemFromUri('content://doc/a.mp4', name: 'a.mp4').type,
      ContentType.video,
    );
  });

  test('.mp2 是音频（MPEG 音频层 II），不是视频', () {
    expect(mediaTypeOf('/radio/show.mp2'), ContentType.audio);
    expect(fileItemFromUri('/radio/show.mp2').type, ContentType.audio);
  });

  test('.raw 沿用既有归类：先命中音频表，按音频处理', () {
    expect(mediaTypeOf('/music/take.raw'), ContentType.audio);
  });

  test('未知扩展名是 other，不是 video', () {
    expect(
      fileItemFromUri('/tmp/notes.txt', name: 'notes.txt').type,
      ContentType.other,
    );
    expect(
      fileItemFromUri('content://doc/README', name: 'README').type,
      ContentType.other,
    );
  });

  test('URL 先去掉 query / fragment 再判类型', () {
    expect(mediaTypeOf('https://host/a.m4a?token=1'), ContentType.audio);
    expect(mediaTypeOf('https://host/a.mp4#t=10'), ContentType.video);
  });

  test('没给名字时用 uri 推断', () {
    expect(fileItemFromUri('/movies/a.mkv').type, ContentType.video);
    expect(fileItemFromUri('/music/a.aac').type, ContentType.audio);
  });

  test('老队列 JSON 没有 type 字段时仍按视频（保持历史显示行为）', () {
    final legacy = FileItem.fromJson({'name': 'a', 'uri': '/a.mp4'});
    expect(legacy.type, ContentType.video);
  });

  test('链接流：看得见扩展名就按扩展名，看不见才用 fallback', () {
    expect(
      fileItemFromUri('https://h/radio.mp3', fallback: ContentType.video).type,
      ContentType.audio,
    );
    expect(
      fileItemFromUri('https://h/live', fallback: ContentType.video).type,
      ContentType.video,
    );
    // 本地文件不猜：看不出来就是 other（没有画面也没有封面）
    expect(fileItemFromUri('/tmp/a.txt').type, ContentType.other);
  });
}
