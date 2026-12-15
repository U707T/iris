import 'package:iris/models/file.dart';
import 'package:iris/models/storages/directory_scan.dart';
import 'package:iris/models/storages/storage.dart';

/// Recursively searches video and audio files whose name contains [query]
/// (case-insensitive) under [basePath].
///
/// The search is breadth-first and limited by [maxDepth] and [maxResults]
/// to keep it responsive on large folder trees and slow network storages.
///
/// [scan] cancels both the active listing and the remaining traversal.
Future<SearchResult> searchFiles({
  required Storage storage,
  required List<String> basePath,
  required String query,
  int maxDepth = 5,
  int maxResults = 200,
  DirectoryScan? scan,
}) async {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty) return const SearchResult(files: []);

  final results = <FileItem>[];
  final queue = <(List<String>, int)>[(basePath, 0)];
  var failedDirectories = 0;
  Object? firstError;

  while (queue.isNotEmpty && results.length < maxResults) {
    if (scan?.isCancelled == true) {
      return const SearchResult(files: [], cancelled: true);
    }
    final (path, depth) = queue.removeAt(0);

    List<FileItem> files;
    try {
      files = await storage.getFiles(path, mediaOnly: true, scan: scan);
    } catch (e) {
      failedDirectories++;
      firstError ??= e;
      if (depth == 0) {
        // 根目录读不到时没有「无匹配」可言，交给对话框显示失败原因。
        return SearchResult(
          files: const [],
          failedDirectories: failedDirectories,
          error: firstError,
        );
      }
      continue;
    }
    if (scan?.isCancelled == true) {
      return const SearchResult(files: [], cancelled: true);
    }

    for (final file in files) {
      if (file.isDir == true && file.name.isNotEmpty) {
        if (depth < maxDepth) {
          queue.add(([...path, file.name], depth + 1));
        }
        continue;
      }

      if ([ContentType.video, ContentType.audio].contains(file.type) &&
          file.name.toLowerCase().contains(trimmed)) {
        results.add(file);
        if (results.length >= maxResults) break;
      }
    }
  }

  return SearchResult(
    files: results,
    failedDirectories: failedDirectories,
    error: failedDirectories > 0 ? firstError : null,
  );
}

class SearchResult {
  const SearchResult({
    required this.files,
    this.failedDirectories = 0,
    this.error,
    this.cancelled = false,
  });

  final List<FileItem> files;

  /// 有目录读不到（例如 WebDAV 离线、Android SAF 授权失效）时大于 0。
  /// 根目录失败还会带上 [error]，让搜索对话框显示具体原因而不是「无结果」。
  final int failedDirectories;
  final Object? error;
  final bool cancelled;
}
