import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../flavor.dart';

/// A release newer than the one running.
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.pageUrl,
    required this.notes,
    this.apkUrl,
  });

  /// Version without the leading `v`.
  final String version;

  /// The release page, always available.
  final String pageUrl;

  /// Release notes, as published.
  final String notes;

  /// Direct link to the APK for this device's architecture, when there is
  /// one. Absent on the web, and on a release that published none.
  final String? apkUrl;
}

/// Compares dotted versions numerically: 1.10.0 is newer than 1.9.0, which
/// string comparison gets backwards.
/// Plain `x.y.z` and nothing else — a trailing newline or suffix must
/// not slip past a `$` anchor.
bool _isPlainVersion(String value) {
  final match = RegExp(r'\d+\.\d+\.\d+').firstMatch(value);
  return match != null && match.group(0) == value;
}

int compareVersions(String a, String b) {
  // A pre-release suffix makes its version older than the plain
  // release of the same numbers (3.0.0-beta.1 < 3.0.0), never newer:
  // splitting on '-' and comparing the suffix numbers as extra parts
  // got that backwards, and a beta build would never be offered the
  // final release. The build number still counts, after the suffix.
  ({List<int> core, List<String>? pre, int build}) parse(String value) {
    final plus = value.indexOf('+');
    final build = plus < 0 ? 0 : int.tryParse(value.substring(plus + 1)) ?? 0;
    final rest = plus < 0 ? value : value.substring(0, plus);
    final dash = rest.indexOf('-');
    final core = (dash < 0 ? rest : rest.substring(0, dash))
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    final pre = dash < 0 ? null : rest.substring(dash + 1).split('.');
    return (core: core, pre: pre, build: build);
  }

  final left = parse(a);
  final right = parse(b);
  for (var i = 0; i < left.core.length || i < right.core.length; i++) {
    final l = i < left.core.length ? left.core[i] : 0;
    final r = i < right.core.length ? right.core[i] : 0;
    if (l != r) return l.compareTo(r);
  }
  if ((left.pre == null) != (right.pre == null)) {
    return left.pre == null ? 1 : -1;
  }
  final leftPre = left.pre;
  final rightPre = right.pre;
  if (leftPre != null && rightPre != null) {
    for (var i = 0; i < leftPre.length || i < rightPre.length; i++) {
      if (i >= leftPre.length) return -1;
      if (i >= rightPre.length) return 1;
      final l = int.tryParse(leftPre[i]);
      final r = int.tryParse(rightPre[i]);
      final order = l != null && r != null
          ? l.compareTo(r)
          : leftPre[i].compareTo(rightPre[i]);
      if (order != 0) return order;
    }
  }
  return left.build.compareTo(right.build);
}

/// Asks GitHub whether there is a newer release.
///
/// Only ever *asks*. Nothing is downloaded and nothing is installed without
/// the user choosing to, which is the only honest way for a self-installed
/// APK to handle updates: the app cannot silently replace itself, and
/// pretending otherwise would be worse than saying so.
class UpdateChecker {
  UpdateChecker({
    http.Client? client,
    this.repository = 'elias001011/sepia-reader',
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final String repository;

  static const _lastCheckKey = 'sepia.update.lastcheck.v1';
  static const _minimumInterval = Duration(hours: 6);

  /// Version of the running build.
  Future<String> currentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  }

  /// Whether enough time has passed to ask again.
  ///
  /// A launch-time check that fired on every launch would be a request per
  /// app open for an answer that changes a few times a month.
  Future<bool> isDueForCheck() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lastCheckKey);
    if (raw == null) return true;
    final last = DateTime.tryParse(raw);
    if (last == null) return true;
    return DateTime.now().difference(last) >= _minimumInterval;
  }

  Future<void> _markChecked() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastCheckKey, DateTime.now().toIso8601String());
  }

  /// Returns the newer release, or null when this build is current.
  ///
  /// Throws on a network or parsing failure so a manual check can say what
  /// went wrong; the launch-time check swallows it instead, because a
  /// missing connection is not something to interrupt someone's reading for.
  Future<AppUpdate?> check({bool force = false}) async {
    if (!force && !await isDueForCheck()) return null;
    final uri = Uri.parse(
      'https://api.github.com/repos/$repository/releases/latest',
    );
    final response = await _client
        .get(uri, headers: const {'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 10));
    if (!kIsWeb && (response.statusCode == 403 || response.statusCode == 429)) {
      return _checkReleaseRedirect();
    }
    if (response.statusCode != 200) {
      throw HttpExceptionLike('HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) throw const HttpExceptionLike('unexpected response');
    final tag = decoded['tag_name'] as String?;
    if (tag == null) throw const HttpExceptionLike('missing release tag');
    await _markChecked();
    final latest = tag.startsWith('v') ? tag.substring(1) : tag;
    if (compareVersions(latest, await currentVersion()) <= 0) return null;

    return AppUpdate(
      version: latest,
      pageUrl:
          decoded['html_url'] as String? ??
          'https://github.com/$repository/releases/latest',
      notes: (decoded['body'] as String? ?? '').trim(),
      apkUrl: await _preferredApk(decoded['assets']),
    );
  }

  /// The newest published version, regardless of what this build runs.
  ///
  /// The server updater needs this: the sync server's version has nothing
  /// to do with the app's, so [check]'s "newer than me" answer is the
  /// wrong question there.
  Future<String> latestReleaseVersion() async {
    final uri = Uri.parse(
      'https://api.github.com/repos/$repository/releases/latest',
    );
    final response = await _client
        .get(uri, headers: const {'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 10));
    if (!kIsWeb && (response.statusCode == 403 || response.statusCode == 429)) {
      return _latestVersionFromRedirect();
    }
    if (response.statusCode != 200) {
      throw HttpExceptionLike('HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final tag = decoded is Map ? decoded['tag_name'] as String? : null;
    if (tag == null) throw const HttpExceptionLike('missing release tag');
    final latest = tag.startsWith('v') ? tag.substring(1) : tag;
    if (!_isPlainVersion(latest)) {
      throw const HttpExceptionLike('unexpected release tag');
    }
    return latest;
  }

  Future<String> _latestVersionFromRedirect() async {
    final uri = Uri.https('github.com', '/$repository/releases/latest');
    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 10));
    final location = response.headers['location'];
    if (![301, 302, 303, 307, 308].contains(response.statusCode) ||
        location == null) {
      throw HttpExceptionLike('HTTP ${response.statusCode}');
    }
    final target = uri.resolve(location);
    final prefix = '/$repository/releases/tag/';
    if (target.scheme != 'https' ||
        target.host != 'github.com' ||
        !target.path.startsWith(prefix)) {
      throw const HttpExceptionLike('unexpected release redirect');
    }
    final tag = target.path.substring(prefix.length);
    if (!_isPlainVersion(tag.startsWith('v') ? tag.substring(1) : tag)) {
      throw const HttpExceptionLike('unexpected release tag');
    }
    return tag.startsWith('v') ? tag.substring(1) : tag;
  }

  /// GitHub's release page does not use the API's unauthenticated quota.
  /// It redirects to the latest tag, so it can still offer the release page
  /// when the API rate-limits a device or its shared network.
  Future<AppUpdate?> _checkReleaseRedirect() async {
    final latest = await _latestVersionFromRedirect();
    await _markChecked();
    if (compareVersions(latest, await currentVersion()) <= 0) return null;
    return AppUpdate(
      version: latest,
      pageUrl: 'https://github.com/$repository/releases/tag/v$latest',
      notes: '',
    );
  }

  /// Picks the APK this device can actually install.
  ///
  /// Releases ship one per architecture plus a universal build. Handing an
  /// arm64 phone the 134 MB universal APK when a 48 MB one exists is a poor
  /// trade — and handing a 32-bit phone the arm64 one is worse, because the
  /// installer rejects it outright with INSTALL_FAILED_NO_MATCHING_ABIS.
  /// So the device is actually asked what it supports.
  ///
  /// Anywhere that is not Android gets nothing: there is no APK to install
  /// into a browser or an iPhone.
  Future<String?> _preferredApk(Object? assets) async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        assets is! List) {
      return null;
    }
    final names = <String, String>{};
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'] as String?;
      final url = asset['browser_download_url'] as String?;
      if (name != null && url != null && name.endsWith('.apk')) {
        names[name] = url;
      }
    }
    return pickApkFor(names, await _abiPreference(), lite: appIsLite);
  }

  /// The device's own ABIs, best first, with the universal build last.
  Future<List<String>> _abiPreference() async {
    try {
      final android = await DeviceInfoPlugin().androidInfo;
      final supported = android.supportedAbis
          .where((abi) => abi.isNotEmpty)
          .toList();
      if (supported.isNotEmpty) return [...supported, 'universal'];
    } catch (error) {
      debugPrint('sepia: could not read the device ABIs: $error');
    }
    // Without an answer, take the one that installs everywhere rather than
    // guessing at an architecture.
    return const ['universal'];
  }
}

/// Chooses which published APK a device with [abis] should be offered.
///
/// Pure and top-level so it can be tested against a real asset list rather
/// than by asserting things about string literals.
///
/// The ABI is matched as the whole trailing segment, never as a substring:
/// 'x86' is contained in 'x86_64', and offering a 32-bit device a 64-bit APK
/// gets it rejected with INSTALL_FAILED_NO_MATCHING_ABIS. When nothing
/// matches, the universal build is offered — and if there is not one, nothing
/// is, because a release page link is more use than an APK that cannot
/// install.
///
/// [lite] keeps a build in its own lane: a release carries both
/// `sepia-<ver>-android-*.apk` and `sepia-lite-<ver>-android-*.apk`, and the
/// full app must never hand its user the Lite APK, nor the reverse.
String? pickApkFor(
  Map<String, String> assets,
  List<String> abis, {
  bool lite = false,
}) {
  bool matchesFlavor(String name) => name.contains('-lite-') == lite;
  final flavoured = {
    for (final entry in assets.entries)
      if (matchesFlavor(entry.key)) entry.key: entry.value,
  };
  for (final abi in abis) {
    for (final entry in flavoured.entries) {
      if (entry.key.endsWith('-$abi.apk')) return entry.value;
    }
  }
  for (final entry in flavoured.entries) {
    if (entry.key.contains('universal')) return entry.value;
  }
  return null;
}

/// Small stand-in so this file does not need `dart:io`, which the web build
/// cannot compile.
class HttpExceptionLike implements Exception {
  const HttpExceptionLike(this.message);
  final String message;
  @override
  String toString() => message;
}
