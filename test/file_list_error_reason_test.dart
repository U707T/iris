import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/file_list_error_reason.dart';

/// 目录读取失败原因分类（B1）：
/// 以前所有失败都显示同一句「无法获取文件」，重试入口也没有。
void main() {
  test('超时 / 网络 / 无权限 / 连接变更分别归类', () {
    expect(
      classifyFileListError(TimeoutException('slow')),
      FileListErrorReason.timeout,
    );
    expect(
      classifyFileListError(const SocketException('refused')),
      FileListErrorReason.network,
    );
    expect(
      classifyFileListError(const FileSystemException('denied')),
      FileListErrorReason.unreadable,
    );
    expect(
      classifyFileListError(StateError('connection changed')),
      FileListErrorReason.connectionChanged,
    );
  });

  test('未知错误退回通用文案', () {
    expect(classifyFileListError('boom'), FileListErrorReason.unknown);
    expect(classifyFileListError(const FormatException('bad')), FileListErrorReason.unknown);
  });
}
