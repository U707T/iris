import 'package:file_picker/file_picker.dart';
import 'package:iris/utils/logger.dart';
import 'package:iris/utils/platform.dart';

/// Exports the newest bounded and redacted diagnostic records on Windows.
/// Returns null when the user cancels the save dialog.
Future<Uri?> exportDiagnosticLog() async {
  if (!isWindows) {
    throw UnsupportedError('Diagnostic log export is Windows-only.');
  }
  final outputBytes = await readDiagnosticLogBytes(maxBytes: 2 * 1024 * 1024);
  return FilePicker.saveFile(
    fileName: 'iris-diagnostic.log',
    bytes: outputBytes,
    mimeType: 'text/plain',
    dialogTitle: 'Export IRIS diagnostic log',
    type: FileType.custom,
    allowedExtensions: ['log', 'txt'],
  );
}
