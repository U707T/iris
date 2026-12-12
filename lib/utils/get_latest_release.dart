import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:iris/utils/logger.dart';
import 'package:package_info_plus/package_info_plus.dart';

class Release {
  final String version;
  final String url;
  final String downloadUrl;
  final int size;
  final String changeLog;
  final String? sha256;

  Release({
    required this.version,
    required this.url,
    required this.downloadUrl,
    required this.size,
    required this.changeLog,
    this.sha256,
  });
}

Map? selectReleaseAsset(List<dynamic> assets, String platform) {
  final name = switch (platform) {
    'windows' => 'IRIS-windows.zip',
    'android' => 'IRIS-android-arm64-v8a.apk',
    _ => null,
  };
  if (name == null) return null;
  final matches = assets.whereType<Map>().where(
    (asset) => asset['name'] == name,
  );
  return matches.length == 1 ? matches.single : null;
}

bool isTrustedPortableUpdate(Release release) {
  final uri = Uri.tryParse(release.downloadUrl);
  return RegExp(r'^v\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?$')
          .hasMatch(release.version) &&
      uri != null &&
      uri.scheme == 'https' &&
      uri.host == 'github.com' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.path ==
          '/U707T/iris/releases/download/${release.version}/IRIS-windows.zip' &&
      RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(release.sha256 ?? '');
}

/// 检查更新的结果状态。
///
/// 旧实现只有 `Release?`：超时 / 非 200 / 资产缺失全都返回 null，界面于是把
/// 「查不到」显示成「已是最新」—— 一个肯定性的错误结论。
enum UpdateCheckStatus {
  /// 有可用新版本，[UpdateCheckResult.release] 非空。
  updated,

  /// 已经是最新版本。
  upToDate,

  /// 这一轮查不到（超时 / 非 200 / 结构异常 / 资产缺失），可重试。
  failed,

  /// 当前平台没有内置更新入口（Linux / macOS），保持原有语义。
  unsupported,
}

/// 检查更新失败的短原因，只用于给用户看的一行文案，不参与判定。
enum UpdateCheckError { network, server, metadata }

class UpdateCheckResult {
  const UpdateCheckResult({required this.status, this.release, this.error});

  final UpdateCheckStatus status;

  /// 仅 [UpdateCheckStatus.updated] 时非空。
  final Release? release;

  /// 仅 [UpdateCheckStatus.failed] 时非空。
  final UpdateCheckError? error;
}

/// 检查 GitHub 上的最新版本。
///
/// 网络不可用 / 超时 / 返回结构异常都只返回 [UpdateCheckStatus.failed]，
/// 不向界面抛异常: 检查更新不应拖慢或打断播放。
Future<UpdateCheckResult> checkLatestRelease() async {
  String platform = '';

  if (Platform.isWindows) {
    platform = 'windows';
  } else if (Platform.isAndroid) {
    platform = 'android';
  } else {
    logger('Unsupported platform');
    return const UpdateCheckResult(status: UpdateCheckStatus.unsupported);
  }

  try {
    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    if (packageInfo.version.isEmpty) {
      logger('Unknown app version');
      return const UpdateCheckResult(
        status: UpdateCheckStatus.failed,
        error: UpdateCheckError.metadata,
      );
    }

    const api = 'https://api.github.com/repos/U707T/iris/releases/latest';

    // 没有超时的请求在网络异常时会一直挂着 (界面永远停在"检查更新")
    final response = await http
        .get(Uri.parse(api))
        .timeout(const Duration(seconds: 10));

    if (response.statusCode != 200) {
      logger('Failed to load latest release: ${response.statusCode}');
      return const UpdateCheckResult(
        status: UpdateCheckStatus.failed,
        error: UpdateCheckError.server,
      );
    }

    final data = json.decode(response.body);
    if (data is! Map) {
      logger('Unexpected release payload');
      return const UpdateCheckResult(
        status: UpdateCheckStatus.failed,
        error: UpdateCheckError.metadata,
      );
    }

    final assets = data['assets'];
    if (assets is! List) {
      logger('No assets in latest release');
      return const UpdateCheckResult(
        status: UpdateCheckStatus.failed,
        error: UpdateCheckError.metadata,
      );
    }

    final asset = selectReleaseAsset(assets, platform);
    if (asset == null) {
      logger('No unambiguous $platform asset in latest release');
      return const UpdateCheckResult(
        status: UpdateCheckStatus.failed,
        error: UpdateCheckError.metadata,
      );
    }
    final String version = data['tag_name']?.toString() ?? 'Unknown version';
    final String url =
        data['html_url']?.toString() ??
        'https://github.com/U707T/iris/releases/';
    final String? downloadUrl = asset['browser_download_url']?.toString();
    final int size = int.tryParse('${asset['size']}') ?? 0;
    final String changeLog = data['body']?.toString() ?? '';

    if (downloadUrl == null || downloadUrl.isEmpty) {
      logger('Release asset has no download url');
      return const UpdateCheckResult(
        status: UpdateCheckStatus.failed,
        error: UpdateCheckError.metadata,
      );
    }

    if (!isVersionUpdated(packageInfo.version, version)) {
      return const UpdateCheckResult(status: UpdateCheckStatus.upToDate);
    }

    return UpdateCheckResult(
      status: UpdateCheckStatus.updated,
      release: Release(
        version: version,
        url: url,
        downloadUrl: downloadUrl,
        size: size,
        changeLog: changeLog,
        sha256:
            (asset['digest'] is String &&
                RegExp(r'^sha256:[a-fA-F0-9]{64}$')
                    .hasMatch(asset['digest'] as String))
            ? (asset['digest'] as String).substring(7)
            : null,
      ),
    );
  } on TimeoutException {
    logger('Timeout fetching latest release');
    return const UpdateCheckResult(
      status: UpdateCheckStatus.failed,
      error: UpdateCheckError.network,
    );
  } on SocketException {
    logger('Cannot reach GitHub for the latest release');
    return const UpdateCheckResult(
      status: UpdateCheckStatus.failed,
      error: UpdateCheckError.network,
    );
  } on http.ClientException {
    logger('HTTP client error fetching latest release');
    return const UpdateCheckResult(
      status: UpdateCheckStatus.failed,
      error: UpdateCheckError.network,
    );
  } on FormatException {
    logger('Malformed latest release payload');
    return const UpdateCheckResult(
      status: UpdateCheckStatus.failed,
      error: UpdateCheckError.metadata,
    );
  } catch (e) {
    logger('Error fetching latest release: $e');
    return const UpdateCheckResult(
      status: UpdateCheckStatus.failed,
      error: UpdateCheckError.network,
    );
  }
}

/// 解析后的版本号: 数字段 + 是否为预发布 (`-rc.1` 这类后缀)。
class _ParsedVersion {
  const _ParsedVersion(this.parts, {required this.isPrerelease});

  final List<int> parts;
  final bool isPrerelease;

  int partAt(int index) => index < parts.length ? parts[index] : 0;
}

/// 解析版本号: 允许 `v` 前缀、`-rc.1` 这类预发布后缀与 `+25` 构建号,
/// 无法解析的部分按 0 处理。
/// (旧实现直接 int.parse, 遇到 `v2.3.0-rc.1` 会抛 FormatException)
_ParsedVersion _parseVersion(String version) {
  var rest = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
  final int suffixIndex = rest.indexOf(RegExp(r'[-+]'));
  final bool isPrerelease = suffixIndex >= 0 && rest[suffixIndex] == '-';
  if (suffixIndex >= 0) rest = rest.substring(0, suffixIndex);

  return _ParsedVersion(
    rest
        .split('.')
        .map(
          (part) => int.tryParse(RegExp(r'^\d+').stringMatch(part) ?? '') ?? 0,
        )
        .toList(),
    isPrerelease: isPrerelease,
  );
}

/// [latestVersion] 是否比 [currentVersion] 新。
///
/// 按数字段逐段比较 (缺失的段按 0 处理, 因此 `2.3` 与 `2.3.0` 相同);
/// 数字段完全相同时 `2.3.0-rc.1` 比 `2.3.0` 旧 (预发布不算正式版)。
/// 任一侧无法解析都不抛异常。
bool isVersionUpdated(String currentVersion, String latestVersion) {
  final current = _parseVersion(currentVersion);
  final latest = _parseVersion(latestVersion);

  final int length = current.parts.length > latest.parts.length
      ? current.parts.length
      : latest.parts.length;

  for (int i = 0; i < length; i++) {
    final int currentPart = current.partAt(i);
    final int latestPart = latest.partAt(i);
    if (currentPart < latestPart) return true;
    if (currentPart > latestPart) return false;
  }

  // 数字段一致: 只有「自己是预发布、对方是正式版」才算有新版
  return current.isPrerelease && !latest.isPrerelease;
}
