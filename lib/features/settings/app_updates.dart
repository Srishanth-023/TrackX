import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _repository = 'Srishanth-023/TrackX';
const _package = 'com.srishanth.trackx';
const _manifest = 'trackx-update.json';
const _channel = MethodChannel('trackx/package');

typedef StableVersion = ({int major, int minor, int patch});

StableVersion? stableVersion(Object? value) {
  if (value is! String) return null;
  final match = RegExp(
    r'^[vV]?(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
  ).firstMatch(value);
  if (match == null) return null;
  return (
    major: int.parse(match[1]!),
    minor: int.parse(match[2]!),
    patch: int.parse(match[3]!),
  );
}

int _compare(StableVersion a, StableVersion b) {
  final major = a.major.compareTo(b.major);
  if (major != 0) return major;
  final minor = a.minor.compareTo(b.minor);
  return minor == 0 ? a.patch.compareTo(b.patch) : minor;
}

Map<String, Object?> _object(Object? value) =>
    value is Map<String, Object?> ? value : throw const FormatException();

String _versionName(StableVersion v) => '${v.major}.${v.minor}.${v.patch}';

class InstalledUpdateInfo {
  const InstalledUpdateInfo({
    required this.version,
    required this.build,
    required this.sdk,
    required this.abis,
    required this.certificate,
  });

  final String version;
  final int build;
  final int sdk;
  final Set<String> abis;
  final String certificate;

  static Future<InstalledUpdateInfo> read() async {
    final data = await _channel.invokeMethod<Object?>('installedUpdateInfo');
    final info = _object(data is Map ? Map<String, Object?>.from(data) : data);
    if (info['applicationId'] != _package) throw const FormatException();
    final version = info['version'];
    final build = info['build'];
    final sdk = info['sdk'];
    final abis = info['abis'];
    final certificate = info['certificate'];
    if (version is! String ||
        stableVersion(version) == null ||
        build is! int ||
        build < 1 ||
        sdk is! int ||
        abis is! List ||
        !abis.every((abi) => abi is String) ||
        certificate is! String ||
        !_sha256.hasMatch(certificate)) {
      throw const FormatException();
    }
    return InstalledUpdateInfo(
      version: version,
      build: build,
      sdk: sdk,
      abis: abis.cast<String>().toSet(),
      certificate: certificate,
    );
  }
}

final _sha256 = RegExp(r'^[a-f0-9]{64}$');

class UpdateRelease {
  const UpdateRelease({
    required this.version,
    this.build,
    required this.name,
    required this.notes,
    required this.published,
    required this.bytes,
    required this.download,
    required this.sha256,
  });

  final String version;
  final int? build;
  final String name;
  final String notes;
  final DateTime published;
  final int bytes;
  final Uri download;
  final String sha256;

  Future<void> openDownload() =>
      _channel.invokeMethod<void>('openReleaseDownload', download.toString());
}

typedef DownloadJson = Future<Object?> Function(Uri uri);

/// A null result means a verified stable release has no applicable update.
Future<UpdateRelease?> selectProductionUpdate(
  Object? response,
  InstalledUpdateInfo installed,
  DownloadJson readManifest,
) async {
  if (response is! List) throw const FormatException();
  Map<String, Object?>? latest;
  StableVersion? latestVersion;
  for (final entry in response) {
    final release = _object(entry);
    final name = release['name'];
    final tag = release['tag_name'];
    final version = stableVersion(tag);
    if (release['draft'] != false ||
        release['prerelease'] != false ||
        (name is String && name.toLowerCase().contains('testing')) ||
        version == null) {
      continue;
    }
    if (latestVersion == null || _compare(version, latestVersion) > 0) {
      latest = release;
      latestVersion = version;
    }
  }
  if (latest == null || latestVersion == null) {
    throw const UpdateCheckFailure(
      'No stable production release is available.',
    );
  }
  final tag = latest['tag_name']! as String;
  final version = _versionName(latestVersion);
  final installedVersion = stableVersion(installed.version);
  if (installedVersion == null) throw const FormatException();
  final comparison = _compare(latestVersion, installedVersion);
  if (comparison < 0) {
    throw const UpdateCheckFailure(
      'GitHub has no release as recent as this installation.',
    );
  }
  final assets = latest['assets'];
  if (assets is! List) throw const FormatException();
  Map<String, Object?>? findAsset(String filename) {
    final matches = assets.map(_object).where((a) => a['name'] == filename);
    if (matches.isEmpty) return null;
    if (matches.length != 1) {
      throw const UpdateCheckFailure(
        'The latest release is missing verified update files.',
      );
    }
    final match = matches.single;
    if (match['state'] != 'uploaded' ||
        match['browser_download_url'] != _assetUrl(tag, filename).toString()) {
      throw const FormatException();
    }
    return match;
  }

  Map<String, Object?> requireAsset(String filename) =>
      findAsset(filename) ??
      (throw const UpdateCheckFailure(
        'The latest release is missing verified update files.',
      ));

  final apk = 'TrackX-v$version.apk';
  final binary = requireAsset(apk);
  final manifestAsset = findAsset(_manifest);
  final int? build;
  final int bytes;
  final String digest;
  if (manifestAsset != null) {
    final manifestBytes = manifestAsset['size'];
    if (manifestBytes is! int || manifestBytes < 1 || manifestBytes > 16384) {
      throw const FormatException();
    }
    final spec = _object(await readManifest(_assetUrl(tag, _manifest)));
    final manifestBuild = spec['buildNumber'];
    final minSdk = spec['minimumSdk'];
    final abis = spec['architectures'];
    final manifestDigest = spec['sha256'];
    final certificate = spec['certificateSha256'];
    final manifestSize = spec['sizeBytes'];
    final commit = spec['gitCommit'];
    if (spec['schemaVersion'] != 1 ||
        spec['workingTreeClean'] != true ||
        spec['releaseStream'] != 'production' ||
        spec['applicationId'] != _package ||
        spec['version'] != version ||
        spec['artifactFile'] != apk ||
        manifestBuild is! int ||
        manifestBuild < 1 ||
        manifestBuild > 2100000000 ||
        minSdk is! int ||
        minSdk < 1 ||
        abis is! List ||
        abis.isEmpty ||
        !abis.every(
          (abi) => const {'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains(abi),
        ) ||
        manifestDigest is! String ||
        !_sha256.hasMatch(manifestDigest) ||
        certificate is! String ||
        !_sha256.hasMatch(certificate) ||
        manifestSize is! int ||
        manifestSize < 1 ||
        commit is! String ||
        !RegExp(r'^[a-f0-9]{40}$').hasMatch(commit)) {
      throw const FormatException();
    }
    if (binary['size'] != manifestSize ||
        binary['digest'] != 'sha256:$manifestDigest') {
      throw const UpdateCheckFailure(
        'GitHub could not confirm the APK checksum.',
      );
    }
    if (certificate != installed.certificate ||
        minSdk > installed.sdk ||
        !abis.any(installed.abis.contains)) {
      throw const UpdateCheckFailure(
        'This release is incompatible with this installation.',
      );
    }
    if (comparison == 0 && manifestBuild == installed.build) return null;
    if (manifestBuild <= installed.build) {
      throw const UpdateCheckFailure(
        'The release build number cannot update this installation.',
      );
    }
    build = manifestBuild;
    bytes = manifestSize;
    digest = manifestDigest;
  } else {
    if (comparison == 0) return null;
    final assetSize = binary['size'];
    final rawDigest = binary['digest'];
    if (assetSize is! int || assetSize < 1) throw const FormatException();
    if (rawDigest is! String || !rawDigest.startsWith('sha256:')) {
      throw const UpdateCheckFailure(
        'GitHub could not confirm the APK checksum.',
      );
    }
    final parsedDigest = rawDigest.substring('sha256:'.length);
    if (!_sha256.hasMatch(parsedDigest)) {
      throw const UpdateCheckFailure(
        'GitHub could not confirm the APK checksum.',
      );
    }
    build = null;
    bytes = assetSize;
    digest = parsedDigest;
  }
  final name = latest['name'];
  final notes = latest['body'];
  final date = latest['published_at'];
  final published = date is String ? DateTime.tryParse(date) : null;
  if (published == null) throw const FormatException();
  return UpdateRelease(
    name: name is String && name.trim().isNotEmpty ? name : tag,
    version: version,
    build: build,
    notes: notes is String ? notes.trim() : '',
    published: published,
    bytes: bytes,
    download: _assetUrl(tag, apk),
    sha256: digest,
  );
}

Uri _assetUrl(String tag, String filename) =>
    Uri.https('github.com', '/$_repository/releases/download/$tag/$filename');

class UpdateCheckFailure implements Exception {
  const UpdateCheckFailure(this.message, {this.retryAt});
  final String message;
  final DateTime? retryAt;
}

enum UpdateCheckOutcome { completed, inProgress, cached, rateLimited, disposed }

class AppUpdates extends ChangeNotifier {
  AppUpdates({
    Future<InstalledUpdateInfo> Function()? readInstalled,
    this.fetch,
    DateTime Function()? now,
  }) : _readInstalled = readInstalled ?? InstalledUpdateInfo.read,
       _now = now ?? DateTime.now;

  final Future<InstalledUpdateInfo> Function() _readInstalled;
  final Future<UpdateRelease?> Function(InstalledUpdateInfo)? fetch;
  final DateTime Function() _now;
  _GitHubReleases? _github;
  bool _disposed = false;
  bool checking = false;
  bool checked = false;
  String? failure;
  InstalledUpdateInfo? installed;
  UpdateRelease? release;
  DateTime? _lastAttempt;
  DateTime? _lastSuccess;
  DateTime? _retryAt;
  DateTime? get lastSuccessfulCheck => _lastSuccess;
  DateTime? get retryAt => _retryAt;

  Future<UpdateCheckOutcome> check({bool manual = false}) async {
    if (_disposed) return UpdateCheckOutcome.disposed;
    if (checking) return UpdateCheckOutcome.inProgress;
    final now = _now();
    if (_retryAt?.isAfter(now) ?? false) {
      return UpdateCheckOutcome.rateLimited;
    }
    final previous = manual ? _lastSuccess : _lastAttempt;
    final cooldown = manual
        ? const Duration(minutes: 1)
        : (failure != null
              ? const Duration(minutes: 1)
              : const Duration(hours: 4));
    if (previous != null) {
      final elapsed = now.difference(previous);
      if (!elapsed.isNegative && elapsed < cooldown) {
        return UpdateCheckOutcome.cached;
      }
    }
    _retryAt = null;
    _lastAttempt = now;
    checking = true;
    notifyListeners();
    try {
      final info = installed ??= await _readInstalled();
      if (_disposed) return UpdateCheckOutcome.disposed;
      release = await (fetch ?? (_github ??= _GitHubReleases(_now)).fetch)(
        info,
      );
      checked = true;
      failure = null;
      _lastSuccess = _now();
    } on UpdateCheckFailure catch (error) {
      _retryAt = error.retryAt;
      _lastSuccess = null;
      failure = error.message;
    } on FormatException {
      _lastSuccess = null;
      failure =
          'The installed version or GitHub release could not be verified.';
    } on Exception {
      _lastSuccess = null;
      failure =
          'Couldn’t check for updates. Check your connection and try again.';
    } finally {
      checking = false;
      if (!_disposed) notifyListeners();
    }
    return _disposed
        ? UpdateCheckOutcome.disposed
        : UpdateCheckOutcome.completed;
  }

  @override
  void dispose() {
    _disposed = true;
    _github?.close();
    super.dispose();
  }
}

class _GitHubReleases {
  _GitHubReleases(this._now);
  final DateTime Function() _now;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  static const _timeout = Duration(seconds: 12);
  String? _etag;
  UpdateRelease? _cached;
  bool _hasCache = false;

  Future<UpdateRelease?> fetch(InstalledUpdateInfo installed) async {
    final uri = Uri.https('api.github.com', '/repos/$_repository/releases', {
      'per_page': '20',
    });
    final response = await _open(uri, api: true, etag: _etag);
    if (response.statusCode == 304 && _hasCache) {
      await response.drain<void>().timeout(_timeout);
      return _cached;
    }
    final data = await _json(response, 512 * 1024);
    final result = await selectProductionUpdate(data, installed, _readManifest);
    _etag = response.headers.value(HttpHeaders.etagHeader);
    _cached = result;
    _hasCache = true;
    return result;
  }

  Future<HttpClientResponse> _open(
    Uri uri, {
    bool api = false,
    String? etag,
  }) async {
    final request = await _http.getUrl(uri).timeout(_timeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'TrackX-Android');
    if (api) {
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set('X-GitHub-Api-Version', '2022-11-28');
    }
    if (etag != null) request.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    return request.close().timeout(
      _timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('Update request timed out.');
      },
    );
  }

  Future<Object?> _readManifest(Uri uri) async {
    var current = uri;
    var response = await _open(current);
    for (var hop = 0; hop < 3 && response.isRedirect; hop++) {
      final target = current.resolve(
        response.headers.value(HttpHeaders.locationHeader) ?? '',
      );
      await response.drain<void>().timeout(_timeout);
      if (target.scheme != 'https' ||
          target.port != 443 ||
          target.userInfo.isNotEmpty ||
          !const {
            'github.com',
            'release-assets.githubusercontent.com',
            'objects.githubusercontent.com',
          }.contains(target.host)) {
        throw const FormatException();
      }
      current = target;
      response = await _open(current);
    }
    return _json(response, 16384);
  }

  Future<Object?> _json(HttpClientResponse response, int limit) async {
    if (response.statusCode != 200) {
      final headers = response.headers;
      await response.drain<void>().timeout(_timeout);
      if (response.statusCode == 429 || response.statusCode == 403) {
        final seconds = int.tryParse(
          headers.value(HttpHeaders.retryAfterHeader) ?? '',
        );
        final reset = int.tryParse(headers.value('x-ratelimit-reset') ?? '');
        final now = _now();
        var retry = now.add(Duration(seconds: seconds ?? 900));
        if (headers.value('x-ratelimit-remaining') == '0' && reset != null) {
          final primaryReset = DateTime.fromMillisecondsSinceEpoch(
            reset * 1000,
          );
          if (primaryReset.isAfter(retry)) retry = primaryReset;
        }
        throw UpdateCheckFailure(
          'GitHub limited update requests. Try again later.',
          retryAt: retry,
        );
      }
      if (response.statusCode == 404) {
        throw const UpdateCheckFailure(
          'No public update is available from GitHub.',
        );
      }
      throw const UpdateCheckFailure(
        'GitHub couldn’t complete the update check.',
      );
    }
    final bytes = <int>[];
    final chunks = StreamIterator(response);
    try {
      final deadline = _now().add(_timeout);
      while (await chunks.moveNext().timeout(deadline.difference(_now()))) {
        final chunk = chunks.current;
        if (bytes.length + chunk.length > limit) throw const FormatException();
        bytes.addAll(chunk);
      }
    } finally {
      await chunks.cancel();
    }
    return jsonDecode(utf8.decode(bytes));
  }

  void close() => _http.close(force: true);
}
