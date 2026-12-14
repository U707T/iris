import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris/utils/diagnostic_log.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';
import 'package:file_picker/file_picker.dart';

class _MockFilePicker extends FilePickerPlatform {
  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    lastBytes = bytes;
    return Uri.file('C:/temp/$fileName');
  }

  Uint8List? lastBytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _MockFilePicker filePicker;

  setUp(() async {
    final previousPicker = FilePickerPlatform.instance;
    addTearDown(() {
      debugIsWindowsOverride = null;
      FilePickerPlatform.instance = previousPicker;
    });
    debugIsWindowsOverride = true;
    directory = await Directory.systemTemp.createTemp('iris-logger-test-');
    resetLoggerForTest();
    setLoggerDirectoryForTest(directory);
    filePicker = _MockFilePicker();
    FilePickerPlatform.instance = filePicker;
  });

  tearDown(() async {
    await flushDiagnosticLog();
    resetLoggerForTest();
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // A Windows file handle may briefly outlive the completed export.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });

  test(
    'writes timestamped single-line messages and redacts URL credentials',
    () async {
      logger('request https://alice:secret@example.test/video.mp4\nnext line');
      await flushDiagnosticLog();

      final file = File('${directory.path}${Platform.pathSeparator}iris.log');
      final contents = await file.readAsString();
      expect(contents, contains('credentials-redacted'));
      expect(contents, isNot(contains('alice:secret')));
      expect(contents, contains('next line'));
      expect(contents.split('\n'), hasLength(2));
      expect(contents, matches(RegExp(r'^\d{4}-\d{2}-\d{2}T')));
      expect(
        redactDiagnosticTextForTest(
          'https://media.example/v.mp4?token=secret&password=hunter2',
        ),
        'https://media.example/v.mp4?token=[redacted]&password=[redacted]',
      );
      expect(
        redactDiagnosticTextForTest(
          'https://media.example/v.mp4?client_secret=private',
        ),
        'https://media.example/v.mp4?client_secret=[redacted]',
      );
    },
  );

  test('reads rotated logs before current logs', () async {
    await File('${directory.path}${Platform.pathSeparator}iris.log.1')
        .writeAsString('old\n');
    await File('${directory.path}${Platform.pathSeparator}iris.log')
        .writeAsString('current\n');

    expect(await readDiagnosticLogContents(), 'old\ncurrent\n');
  });

  test('non-Windows export fails before opening the save dialog', () async {
    debugIsWindowsOverride = false;
    await expectLater(exportDiagnosticLog(), throwsUnsupportedError);
    expect(filePicker.lastBytes, isNull);
  });

  test('export uses save dialog and only reads the bounded log tail', () async {
    await File(
      '${directory.path}${Platform.pathSeparator}iris.log.1',
    ).writeAsString('https://alice:secret@example.test/v.mp4?token=secret\n');
    await File('${directory.path}${Platform.pathSeparator}iris.log')
        .writeAsString('current diagnostic\n');

    final saved = await exportDiagnosticLog();

    expect(saved, Uri.file('C:/temp/iris-diagnostic.log'));
    expect(
      utf8.decode(filePicker.lastBytes!),
      'https://[credentials-redacted]@example.test/v.mp4?token=[redacted]\n'
      'current diagnostic\n',
    );
  });

  test(
    'export caps aggregate bytes and keeps complete chronological records',
    () async {
      final rotated = File(
        '${directory.path}${Platform.pathSeparator}iris.log.1',
      );
      final record = '${'x' * 10000}\n';
      await rotated.writeAsString(record * 210, encoding: utf8);
      await File('${directory.path}${Platform.pathSeparator}iris.log')
          .writeAsString('CURRENT\n');

      final saved = await exportDiagnosticLog();
      final exported = utf8.decode(filePicker.lastBytes!);

      expect(saved, Uri.file('C:/temp/iris-diagnostic.log'));
      expect(filePicker.lastBytes!.length, lessThanOrEqualTo(2 * 1024 * 1024));
      expect(exported, endsWith('CURRENT\n'));
      expect(exported, startsWith('x'));
      for (final line
          in exported.split('\n').where((line) => line.isNotEmpty)) {
        expect(line, matches(RegExp(r'^x+$|^CURRENT$')));
      }
    },
  );

  test(
    'export redacts credentials including delimiter-bearing token values',
    () async {
      await File('${directory.path}${Platform.pathSeparator}iris.log')
          .writeAsString(
            'https://user:pass@example.test/v?token=a+b&client_secret=secret\n',
          );
      await exportDiagnosticLog();

      final exported = utf8.decode(filePicker.lastBytes!);
      expect(exported, contains('https://[credentials-redacted]@example.test'));
      expect(exported, contains('token=[redacted]'));
      expect(exported, contains('client_secret=[redacted]'));
      expect(exported, isNot(contains('user:pass')));
      expect(exported, isNot(contains('a+b')));
      expect(exported, isNot(contains('=secret')));
    },
  );
}
