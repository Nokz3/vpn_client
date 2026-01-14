import 'dart:convert';
import 'dart:math' show min; // for logging snip
import 'package:http/http.dart' as http;

class AnonOut {
  final String accessToken;
  final String accountKey;
  AnonOut({required this.accessToken, required this.accountKey});

  factory AnonOut.fromJson(Map<String, dynamic> j) => AnonOut(
        accessToken: (j['access_token'] ?? j['token'] ?? '').toString(),
        accountKey: (j['account_key'] ?? j['accountKey'] ?? '').toString(),
      );
}

class ApiError implements Exception {
  final String message;
  ApiError(this.message);
  @override
  String toString() => message;
}

class ApiService {
  final String base;
  final http.Client _client = http.Client();
  ApiService(this.base);
  Uri _u(String p) => Uri.parse('$base$p');

  Future<Map<String, dynamic>> _json(http.Response r) async {
    if (r.statusCode >= 200 && r.statusCode < 300) {
      if (r.body.isEmpty) return <String, dynamic>{};
      final body = json.decode(r.body);
      if (body is Map<String, dynamic>) return body;
      return <String, dynamic>{'data': body};
    }
    throw ApiError('HTTP ${r.statusCode}: ${r.body}');
  }

  bool _is404(http.Response r) => r.statusCode == 404;

  // -------- anon + me ----------
  Future<AnonOut> anonCreate() async {
    // US canonical first
    final rUS = await _client.post(_u('/auth/anon/create'));
    if (!_is404(rUS)) return AnonOut.fromJson(await _json(rUS));
    // DE legacy fallback
    final rDE = await _client.post(_u('/anon'));
    return AnonOut.fromJson(await _json(rDE));
  }

  Future<Map<String, dynamic>> me(String jwt) async {
    final h = {'Authorization': 'Bearer $jwt'};
    final rUS = await _client.get(_u('/auth/me'), headers: h);
    if (!_is404(rUS)) return _json(rUS);
    final rDE = await _client.get(_u('/me'), headers: h);
    return _json(rDE);
  }

  Future<AnonOut> anonRestore(String accountKey) async {
    final body = json.encode({'account_key': accountKey});
    final hdr = {'Content-Type': 'application/json'};
    final rUS = await _client.post(_u('/auth/anon/restore'), headers: hdr, body: body);
    if (!_is404(rUS)) return AnonOut.fromJson(await _json(rUS));
    final rDE = await _client.post(_u('/anon/restore'), headers: hdr, body: body);
    return AnonOut.fromJson(await _json(rDE));
  }

  // -------- billing ----------
  Future<Map<String, dynamic>> pay({required String jwt, required String plan}) async {
    final hdr = {'Authorization': 'Bearer $jwt', 'Content-Type': 'application/json'};
    final body = json.encode({'plan': plan});
    final rUS = await _client.post(_u('/billing/pay'), headers: hdr, body: body);
    if (!_is404(rUS)) return _json(rUS);
    throw ApiError('Billing endpoint not available on $base');
  }

  // -------- entitlement (US shape today) ----------
  /// Returns an ENT (entitlement JWT) from US. usJwt is optional for your current router.
  static Future<String?> mintEntitlement({
    String? usJwt,                // optional
    required String accountKey,
  }) async {
    final c = http.Client();
    try {
      final uri = Uri.parse('https://api-us.nokz.io/auth/anon/entitlement');

      final headers = <String, String>{'Content-Type': 'application/json'};
      if ((usJwt ?? '').trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer $usJwt';
      }

      final r = await c.post(
        uri,
        headers: headers,
        body: json.encode({'account_key': accountKey}),
      );

      if (r.statusCode >= 200 && r.statusCode < 300) {
        if (r.body.isEmpty) return null;
        final j = json.decode(r.body);
        // ENT is a token, not a config; prefer common token keys
        final s = (j['entitlement'] ?? j['token'] ?? j['jwt'] ?? j['access_token'] ?? '').toString();
        return s.isEmpty ? null : s;
      }
      // If US declines or different shape, treat as "no entitlement"
      return null;
    } finally {
      c.close();
    }
  }

  // -------- provision (robust + region-aware) ----------
  /// Returns a WireGuard config *string*. Tries multiple bodies and endpoints:
  /// 1) POST /v1/user/provision with {entitlement?, server_id, label?}
  /// 2) POST /v1/user/provision with {entitlement?, region,    label?}
  /// 3) POST /v1/wg/provision   with the same bodies
  ///
  /// IMPORTANT: Routes to the correct API host based on `serverId` prefix.
  Future<String> userProvisionWithEntitlement({
    required String jwt,
    required String serverId,     // e.g., "de-fra-1" or "us-nyc-1"
    String? entitlement,          // may be null/empty
    String? label,                // optional
  }) async {
    // Decide the correct base by serverId prefix
    final String effectiveBase =
        serverId.startsWith('us-') ? 'https://api-us.nokz.io'
      : serverId.startsWith('de-') ? 'https://api-de.nokz.io'
      : base; // fallback to whatever was provided

    Uri _uEff(String p) => Uri.parse('$effectiveBase$p');

    // headers with optional X-Entitlement
    Map<String, String> _headers(String? ent) => {
          'Authorization': 'Bearer $jwt',
          'Content-Type': 'application/json',
          if (ent != null && ent.trim().isNotEmpty) 'X-Entitlement': ent.trim(),
        };

    List<Map<String, dynamic>> bodies(String sid, String? ent, String? lab) {
      final nonEmptyEnt = (ent ?? '').trim().isNotEmpty ? ent!.trim() : null;
      final b = <Map<String, dynamic>>[];

      // prefer server_id (DE currently requires this)
      b.add({
        if (nonEmptyEnt != null) 'entitlement': nonEmptyEnt,
        'server_id': sid,
        if (lab != null && lab.isNotEmpty) 'label': lab,
      });

      // fallback: some older stacks used "region"
      b.add({
        if (nonEmptyEnt != null) 'entitlement': nonEmptyEnt,
        'region': sid,
        if (lab != null && lab.isNotEmpty) 'label': lab,
      });

      // last ditch: omit entitlement entirely (header still sent)
      b.add({'server_id': sid, if (lab != null && lab.isNotEmpty) 'label': lab});
      b.add({'region': sid, if (lab != null && lab.isNotEmpty) 'label': lab});

      return b;
    }

    Future<String?> _try(String path, Map<String, dynamic> body, String? ent) async {
      final bodyStr = json.encode(body);
      print('PROVISION_TRY base=$effectiveBase path=$path body=$bodyStr');

      final r = await _client.post(_uEff(path), headers: _headers(ent), body: bodyStr);

      final ct = r.headers['content-type'] ?? '';
      final snip = r.body.isEmpty ? '' : r.body.substring(0, min(300, r.body.length));
      print('PROVISION_RESP status=${r.statusCode} ct="$ct" len=${r.body.length} snip="$snip"');

      if (r.statusCode == 404) return null; // try next shape/path

      // hard 4xx (except 422 which means "wrong shape")
      if (r.statusCode >= 400 && r.statusCode < 500 && r.statusCode != 422) {
        throw ApiError('HTTP ${r.statusCode}: ${r.body.isEmpty ? "(empty body)" : r.body}');
      }

      if (r.statusCode >= 200 && r.statusCode < 300) {
        // If plain text WireGuard config
        if (ct.startsWith('text/') || r.body.contains('[Interface]')) {
          return r.body;
        }
        // JSON wrapper (prefer INI first)
        final j = r.body.isEmpty ? null : json.decode(r.body);
        if (j is Map) {
          final s = (j['config_ini'] ?? j['config'] ?? j['wg_config'] ?? j['data'] ?? j['conf'] ?? j['wg'] ?? '').toString();
          if (s.isNotEmpty) return s;
        } else if (j is String && j.contains('[Interface]')) {
          return j;
        }
        throw ApiError('Provision ok but response had no config field.');
      }

      // 5xx or 422 etc — bubble up
      throw ApiError('HTTP ${r.statusCode}: ${r.body.isEmpty ? "(empty body)" : r.body}');
    }

    final candidates = bodies(serverId, entitlement, label);

    // Try user route(s) then wg route(s)
    for (final b in candidates) {
      final out1 = await _try('/v1/user/provision', b, entitlement);
      if (out1 != null) return out1;
    }
    for (final b in candidates) {
      final out2 = await _try('/v1/wg/provision', b, entitlement);
      if (out2 != null) return out2;
    }
    throw ApiError('Provision endpoint not available or no compatible body worked on $effectiveBase');
  }

  // -------- optional helper (returns List consistently) ----------
  Future<List<dynamic>> servers() async {
    final r = await _client.get(_u('/v1/servers'));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw ApiError('HTTP ${r.statusCode}: ${r.body}');
    }
    if (r.body.isEmpty) return const [];

    final body = json.decode(r.body);
    if (body is Map) {
      if (body['servers'] is List) return List<dynamic>.from(body['servers'] as List);
      if (body['data'] is List) return List<dynamic>.from(body['data'] as List);
      return const [];
    }
    if (body is List) return List<dynamic>.from(body);
    return const [];
  }
}
