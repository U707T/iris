import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

const int _maxLogLineLength = 4000;
const int _maxLogBytes = 2 * 1024 * 1024;

class _LoggerContext {
  Directory? directory;
  Future<void> queue = Future<void>.value();
  bool enabledOnAnyPlatform = false;
}

final Expando<_LoggerContext> _contexts = Expando<_LoggerContext>(
  'IRIS diagnostic logger contexts',
);
final _LoggerContext _productionContext = _LoggerContext();

/// Keep a small production diagnostic log under the app support directory.
/// The active file and its single rotated backup stay at or below [_maxLogBytes].
void logger(String message) {
  if (kDebugMode) log(message);
  final context = _contexts[Zone.current] ?? _productionContext;
  if (!(Platform.isWindows || context.enabledOnAnyPlatform)) return;
  final normalized = _redactSensitiveUrlParts(
    message.replaceAll(RegExp(r'[\r\n]+'), ' '),
  );
  final line = '${DateTime.now().toIso8601String()} $normalized';
  context.queue = context.queue
      .catchError((Object _) {})
      .then((_) => _appendLogLine(line, context))
      .catchError((Object error) {
        if (kDebugMode) log('Queueing diagnostic log failed: $error');
      });
}

Future<void> _appendLogLine(String line, _LoggerContext context) async {
  try {
    final directory = context.directory ??=
        await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final file = File('${directory.path}${Platform.pathSeparator}iris.log');
    final lineToWrite =
        '${line.substring(0, line.length.clamp(0, _maxLogLineLength))}\n';
    final lineBytes = Uint8List.fromList(utf8.encode(lineToWrite));
    final existingLength = await file.exists() ? await file.length() : 0;
    if (existingLength + lineBytes.length > _maxLogBytes) {
      final previous = File('${file.path}.1');
      if (existingLength == 0) {
        await file.writeAsString('', flush: true);
      } else if (lineBytes.length <= _maxLogBytes) {
        final previousBytes = await file.exists()
            ? await file.readAsBytes()
            : const <int>[];
        if (await previous.exists()) await previous.delete();
        if (previousBytes.isNotEmpty) {
          await previous.writeAsBytes(previousBytes, flush: true);
        }
        await file.writeAsString('', flush: true);
      }
    }
    await file.writeAsBytes(lineBytes, mode: FileMode.append, flush: true);
  } catch (error) {
    if (kDebugMode) log('Writing diagnostic log failed: $error');
  }
}

/// Writes an explicit startup marker even if no application logger call occurs.
Future<void> flushDiagnosticLog() =>
    (_contexts[Zone.current] ?? _productionContext).queue;

String _redactSensitiveUrlParts(String value) => value
    .replaceAllMapped(
      RegExp(r'(https?://)[^/@\s?#]+:[^/@\s?#]+@', caseSensitive: false),
      (match) => '${match[1]}[credentials-redacted]@',
    )
    .replaceAllMapped(
      RegExp(
        r'([?&](?:access[_-]?token|token|password|passwd|secret|credential|signature|sig|auth(?:orization)?|api[_-]?key|client[_-]?secret|x-amz-(?:signature|credential|security-token)|awsaccesskeyid|ossaccesskeyid)=)[^&#\s]*',
        caseSensitive: false,
      ),
      (match) => '${match[1]}[redacted]',
    );

@visibleForTesting
String redactDiagnosticTextForTest(String value) =>
    _redactSensitiveUrlParts(value);

Future<List<File>> diagnosticLogFiles() async {
  final context = _contexts[Zone.current] ?? _productionContext;
  final directory = context.directory ??=
      await getApplicationSupportDirectory();
  return [
    File('${directory.path}${Platform.pathSeparator}iris.log.1'),
    File('${directory.path}${Platform.pathSeparator}iris.log'),
  ];
}

Future<String> readDiagnosticLogContents() async {
  final bytes = await readDiagnosticLogBytes(maxBytes: 2 * 1024 * 1024);
  return _redactSensitiveUrlParts(utf8.decode(bytes, allowMalformed: true));
}

/// Read and redact the newest complete records without loading the entire log
/// into memory. The two source files are each bounded by [_maxLogBytes].
Future<Uint8List> readDiagnosticLogBytes({required int maxBytes}) async {
  await flushDiagnosticLog();
  if (maxBytes <= 0) return Uint8List(0);
  final files = await diagnosticLogFiles();
  final current = files.last;
  final rotated = files.first;
  // Files are individually capped at _maxLogBytes. Read their complete
  // records before redaction so a tail offset cannot cut off a credential key
  // and expose the remaining secret value in the exported fragment.
  final rotatedText = await _readFileTail(rotated, _maxLogBytes);
  final currentText = await _readFileTail(current, _maxLogBytes);
  final redacted = _redactSensitiveUrlParts('$rotatedText$currentText');
  return _tailCompleteRecords(
    Uint8List.fromList(utf8.encode(redacted)),
    maxBytes,
  );
}

Future<String> _readFileTail(File file, int maxBytes) async {
  if (maxBytes <= 0 || !await file.exists()) return '';
  final length = await file.length();
  final handle = await file.open();
  try {
    final offset = math.max(0, length - maxBytes);
    await handle.setPosition(offset);
    final bytes = await handle.read(math.min(maxBytes, length));
    var text = utf8.decode(bytes, allowMalformed: true);
    if (offset > 0) text = _removePartialFirstLine(text);
    return text;
  } finally {
    await handle.close();
  }
}

Uint8List _tailCompleteRecords(Uint8List bytes, int maxBytes) {
  if (bytes.length <= maxBytes) return bytes;
  final firstPossibleStart = bytes.length - maxBytes;
  final newline = bytes.indexOf(0x0A, firstPossibleStart);
  if (newline < 0) return Uint8List(0);
  return Uint8List.fromList(bytes.sublist(newline + 1));
}

String _removePartialFirstLine(String text) {
  final newline = text.indexOf('\n');
  return newline < 0 ? text : text.substring(newline + 1);
}

/// Test hook for isolated logger tests.
@visibleForTesting
void resetLoggerForTest() {
  _contexts[Zone.current] = null;
}

@visibleForTesting
void setLoggerDirectoryForTest(
  Directory directory, {
  bool enableOnAnyPlatform = true,
}) {
  final context = _contexts[Zone.current] ??= _LoggerContext();
  context
    ..directory = directory
    ..enabledOnAnyPlatform = enableOnAnyPlatform;
}
