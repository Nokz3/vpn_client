// lib/services/wg_share.dart
import 'dart:convert';
import 'dart:io';
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class WgShare {
  /// If true, errors block QR entirely. We'll set this to false to allow QR with warnings.
  static const bool STRICT = false;

  /// Remove BOM, zero-width chars, code fences, fix CRLF -> LF, trim.
  static String _basicClean(String s) {
    var t = s;
    // Strip UTF-8 BOM if present
    if (t.isNotEmpty && t.codeUnitAt(0) == 0xFEFF) {
      t = t.substring(1);
    }
    // Normalize line endings
    t = t.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    // Remove code fences/backticks accidentally included
    t = t.replaceAll(RegExp(r'^```[a-zA-Z0-9_-]*\s*'), '');
    t = t.replaceAll(RegExp(r'\s*```$'), '');
    // Remove zero-width and strange whitespace
    t = t.replaceAll(RegExp(r'[\u200B-\u200D\uFEFF\u00A0]'), ' ');
    // Collapse multiple blank lines
    t = t.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return t.trim();
  }

  /// Try to extract INI string from JSON-like responses
  static String _maybeExtractFromJson(String s) {
    final t = s.trim();
    if (!(t.startsWith('{') && t.endsWith('}'))) return s;
    try {
      final j = json.decode(t);
      if (j is Map) {
        final candidates = [
          'config_ini',
          'wg_config',
          'config',
          'conf',
          'data',
          'wg',
        ];
        for (final k in candidates) {
          if (j[k] is String && (j[k] as String).contains('[Interface]')) {
            return (j[k] as String);
          }
        }
        // Some backends may nest under 'result' or 'payload'
        for (final nest in ['result', 'payload']) {
          if (j[nest] is Map) {
            final m = j[nest] as Map;
            for (final k in candidates) {
              if (m[k] is String && (m[k] as String).contains('[Interface]')) {
                return (m[k] as String);
              }
            }
          }
        }
      }
    } catch (_) {
      // not JSON; ignore
    }
    return s;
  }

  /// Ensure the text starts at [Interface] block.
  static String normalizeIni(String s) {
    String t = _basicClean(s);
    t = _maybeExtractFromJson(t);
    t = _basicClean(t); // clean again after extraction

    if (t.startsWith('[Interface]')) return t;

    final i = t.indexOf('[Interface]');
    if (i >= 0) {
      return _basicClean(t.substring(i));
    }
    return t; // last resort (validator will catch issues)
  }

  /// Validate *essential* keys are present. Returns list of errors (empty = OK).
  static List<String> validateIni(String ini) {
    final errs = <String>[];
    final t = _basicClean(ini);
    if (!t.contains('[Interface]')) {
      errs.add('Missing [Interface] section.');
    }
    if (!t.contains('[Peer]')) {
      errs.add('Missing [Peer] section.');
    }

    // naive key presence checks
    bool _hasKey(String section, String key) {
      final secIdx = t.indexOf('[$section]');
      if (secIdx < 0) return false;
      final end = t.indexOf('[', secIdx + 1);
      final chunk = end >= 0 ? t.substring(secIdx, end) : t.substring(secIdx);
      final r = RegExp('^\\s*${RegExp.escape(key)}\\s*=\\s*.+\$', multiLine: true);
      return r.hasMatch(chunk);
    }

    if (!_hasKey('Interface', 'PrivateKey')) {
      errs.add('Interface.PrivateKey is missing.');
    }
    if (!_hasKey('Interface', 'Address')) {
      errs.add('Interface.Address is missing.');
    }
    if (!_hasKey('Peer', 'PublicKey')) {
      errs.add('Peer.PublicKey is missing.');
    }
    if (!_hasKey('Peer', 'Endpoint')) {
      errs.add('Peer.Endpoint is missing.');
    }
    if (!_hasKey('Peer', 'AllowedIPs')) {
      errs.add('Peer.AllowedIPs is missing.');
    }

    // sanity: line endings and forbidden characters
    if (t.contains('\r')) {
      errs.add('Config contains CR line endings. (We will normalize to LF)');
    }

    return errs;
  }

  /// Full pass: clean -> normalize -> validate. Never throws. Returns a result object.
  static SanitizeResult trySanitizeAndValidate(String raw) {
    final normalized = normalizeIni(raw);
    final errors = validateIni(normalized);

    // downgrade some error cases to warnings (we already normalize LF and remove junk)
    final warnings = <String>[];
    final downgraded = <String>[];
    for (final e in errors) {
      if (e.contains('CR line endings')) {
        warnings.add('Line endings normalized to LF.');
        continue;
      }
      downgraded.add(e);
    }

    // If STRICT=false, we’ll allow QR even with errors, but we’ll surface them as warnings
    if (!STRICT && downgraded.isNotEmpty) {
      warnings.addAll(downgraded.map((e) => 'Soft error: $e'));
      return SanitizeResult(ini: normalized, warnings: warnings, errors: const []);
    }

    return SanitizeResult(ini: normalized, warnings: warnings, errors: downgraded);
  }

  /// Write INI to a temp file (so WireGuard app can import via file/share).
  static Future<String> saveIniToTemp(String ini, {String basename = 'nokz.conf'}) async {
    final text = normalizeIni(ini);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/$basename');
    await f.writeAsString(text);
    return f.path;
  }

  /// Android/iOS share sheet. Choose WireGuard to import.
  static Future<void> shareIniFile(String ini, {String basename = 'nokz.conf'}) async {
    final p = await saveIniToTemp(ini, basename: basename);
    await Share.shareXFiles([XFile(p)], text: 'WireGuard config');
  }

  /// True where the OS share sheet cannot write a file to disk. macOS, Windows
  /// and Linux only offer send targets (AirDrop, Messages, ...), so the config
  /// has to go through a save dialog instead.
  static bool get isDesktop =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

  /// Desktop save dialog. Returns the written path, or null if cancelled.
  static Future<String?> saveIniWithDialog(
    String ini, {
    String basename = 'nokz.conf',
  }) async {
    final text = normalizeIni(ini);
    final location = await fs.getSaveLocation(
      suggestedName: basename,
      acceptedTypeGroups: const [
        fs.XTypeGroup(label: 'WireGuard config', extensions: ['conf']),
      ],
    );
    if (location == null) return null;

    var path = location.path;
    if (!path.toLowerCase().endsWith('.conf')) path = '$path.conf';
    await File(path).writeAsString(text);
    return path;
  }

  /// Save on desktop, share sheet on mobile. Returns the saved path when the
  /// config was written to disk, otherwise null.
  static Future<String?> exportIni(
    String ini, {
    String basename = 'nokz.conf',
  }) async {
    if (isDesktop) return saveIniWithDialog(ini, basename: basename);
    await shareIniFile(ini, basename: basename);
    return null;
  }
}

class SanitizeResult {
  final String ini;
  final List<String> warnings;
  final List<String> errors;
  SanitizeResult({required this.ini, required this.warnings, required this.errors});
}
