import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb; // web-safe blur
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';
import '../services/wg_share.dart';            // save/share + INI normalize/validate
import 'pay_page.dart';                       // Account / Subscribe page

const accent = Color(0xFF37F689);
const bgTop = Color(0xFF0B0F0B);
const bgBottom = Color(0xFF0B130E);

// API bases (DE for provisioning, US for billing only)
const deBase = 'https://api-de.nokz.io';
const usBase = 'https://api-us.nokz.io';

class ServerItem {
  final String id;     // region/server id (e.g. "de-fra-1" or "us-nyc-1")
  final String name;   // display name
  final String pingHint;
  const ServerItem(this.id, this.name, this.pingHint);
}

// Both entries provision via DE (only the id differs)
const servers = <ServerItem>[
  ServerItem('de-fra-1', 'Germany • Frankfurt', '~35ms'),
  ServerItem('us-nyc-1', 'USA • New York',      '~95ms'),
];

class ServerListPage extends StatefulWidget {
  const ServerListPage({super.key});
  @override
  State<ServerListPage> createState() => _ServerListPageState();
}

class _ServerListPageState extends State<ServerListPage> {
  bool _busy = false;
  String? _error;
  String? _rawError; // for diagnostics copy
  String? _lastConfig;
  String? _activeServer;
  List<String> _lastWarnings = const [];

  // per-base JWT cache
  final Map<String, String> _jwtByBase = {};

  @override
  void initState() {
    super.initState();
    _loadSavedKey();
  }

  Future<void> _loadSavedKey() async {
    final sp = await SharedPreferences.getInstance();
    final jwt = sp.getString(_jwtKeyForBase(usBase)) ??
        sp.getString(_jwtKeyForBase(deBase)) ??
        sp.getString('jwt');
    if (jwt != null && jwt.isNotEmpty) {
      _jwtByBase[usBase] = jwt;
      _jwtByBase[deBase] = jwt;
    }
    if (mounted) setState(() {});
  }

  bool get _hasAccount => _jwtByBase.values.any((t) => t.isNotEmpty);

  String _jwtKeyForBase(String base) => 'jwt_${Uri.parse(base).host}';
  String _akKeyForBase(String base) => 'account_key_${Uri.parse(base).host}';

  /// Restore a website/admin-issued key. Never mint a new one in the app.
  Future<String> _jwtFromSavedKey(String base) async {
    final cached = _jwtByBase[base];
    if (cached != null && cached.isNotEmpty) return cached;
    final sp = await SharedPreferences.getInstance();
    final storedJwt = sp.getString(_jwtKeyForBase(base)) ?? sp.getString('jwt');
    if (storedJwt != null && storedJwt.isNotEmpty) {
      _jwtByBase[base] = storedJwt;
      return storedJwt;
    }
    final savedAk = (sp.getString(_akKeyForBase(base)) ?? sp.getString('account_key') ?? '').trim();
    if (savedAk.isEmpty) {
      throw ApiError('Add an account key from nokz.io before connecting.');
    }
    final api = ApiService(base);
    final resp = await api.anonRestore(savedAk);
    _jwtByBase[base] = resp.accessToken;
    await sp.setString(_jwtKeyForBase(base), resp.accessToken);
    await sp.setString(_akKeyForBase(base), savedAk);
    await sp.setString('account_key', savedAk);
    if (base == deBase) await sp.setString('jwt', resp.accessToken);
    return resp.accessToken;
  }

  Future<void> _addAccountKeyDialog() async {
    final controller = TextEditingController();
    final key = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Add account key'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: 'Paste key from nokz.io (NOKZ-…)',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (key == null || key.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = ApiService(usBase);
      final resp = await api.anonRestore(key);
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_jwtKeyForBase(usBase), resp.accessToken);
      await sp.setString(_jwtKeyForBase(deBase), resp.accessToken);
      await sp.setString(_akKeyForBase(usBase), key);
      await sp.setString(_akKeyForBase(deBase), key);
      await sp.setString('account_key', key);
      await sp.setString('jwt', resp.accessToken);
      _jwtByBase[usBase] = resp.accessToken;
      _jwtByBase[deBase] = resp.accessToken;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Account key added. It is stored on this device only.')),
      );
      setState(() {});
    } catch (e) {
      setState(() => _error = _humanizeError(e.toString()));
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _openPayPage() async {
    String jwt = '';
    try {
      jwt = await _jwtFromSavedKey(usBase);
    } catch (_) {
      jwt = '';
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PayPage(jwt: jwt, initialRegionBase: usBase),
      ),
    );
  }

  Future<void> _provision(ServerItem s) async {
    setState(() {
      _busy = true;
      _error = null;
      _rawError = null;
      _lastConfig = null;
      _lastWarnings = const [];
      _activeServer = s.name;
    });
    try {
      final sp = await SharedPreferences.getInstance();

      // Provision through US. US checks the live subscription and, for DE
      // servers, proxies to the DE node with the node token.
      const provisionBase = usBase;

      final usJwt = await _jwtFromSavedKey(usBase);
      final accountKeyUS =
          sp.getString(_akKeyForBase(usBase)) ?? sp.getString('account_key') ?? '';

      String? entitlement;
      if (accountKeyUS.isNotEmpty) {
        entitlement = await ApiService.mintEntitlement(
          usJwt: usJwt,
          accountKey: accountKeyUS,
        );
      }

      final api = ApiService(provisionBase);
      final cfgRaw = await api.userProvisionWithEntitlement(
        jwt: usJwt,
        serverId: s.id,
        entitlement: entitlement ?? '',
        label: 'nokz-${DateTime.now().millisecondsSinceEpoch}',
      );

      // Sanitize + validate
      final res = WgShare.trySanitizeAndValidate(cfgRaw);

      setState(() {
        _lastConfig = res.ini;
        _lastWarnings = res.warnings;
      });

      if (res.errors.isNotEmpty) {
        // STRICT==true would land here; give options
        final details = res.errors.join('\n');
        setState(() {
          _rawError = 'Generated config did not pass validation:\n$details\n\nRAW:\n$cfgRaw';
          _error = 'Generated config didn’t pass validation. You can copy details or force show the QR.';
        });
        if (!mounted) return;
        await _showErrorWithForceOption(context, 'Validation failed', res.ini, cfgRaw, s.id);
        return;
      }

      if (!mounted) return;
      _showQrSheet(
        context,
        'Config – ${s.name}',
        res.ini,
        filenameHint: s.id.contains('de') ? 'nokz-de.conf' : 'nokz-us.conf',
      );
    } catch (e) {
      final raw = e.toString();
      setState(() {
        _rawError = raw;              // keep full text for copy/share
        _error = _humanizeError(raw); // nicer display if it's a 402
      });
    } finally {
      setState(() => _busy = false);
    }
  }

  String _humanizeError(String r) {
    if (r.contains('HTTP 402') && r.contains('Subscription inactive or expired')) {
      return 'Subscription inactive — please subscribe on the Account page, then try again.';
    }
    return r;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [bgTop, bgBottom],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              children: [
                Align(
                  alignment: Alignment.topRight,
                  child: IconButton(
                    tooltip: 'Account / Subscribe',
                    icon: const Icon(Icons.account_circle_outlined, color: Colors.white70),
                    onPressed: _openPayPage,
                  ),
                ),
                Image.asset(
                  'assets/images/logo.png',
                  height: 64,
                  errorBuilder: (_, __, ___) => const Icon(Icons.shield, color: accent, size: 64),
                ),
                const SizedBox(height: 10),
                const Text(
                  'NOKZ VPN',
                  style: TextStyle(
                    color: accent,
                    fontSize: 36,
                    letterSpacing: 6,
                    fontWeight: FontWeight.w700,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                const Text('No logs • 100% privacy', style: TextStyle(color: Colors.white70, letterSpacing: 1.2)),
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _addAccountKeyDialog,
                  icon: const Icon(Icons.vpn_key_outlined, color: Colors.white70),
                  label: Text(_hasAccount ? 'Replace account key' : 'Add account key'),
                ),
                const SizedBox(height: 8),
                Text(
                  _hasAccount
                      ? 'Account key is stored on this device. Generate keys at nokz.io/account.'
                      : 'No key on this device. Generate one at nokz.io/account (or ask an admin), then add it here.',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                  textAlign: TextAlign.center,
                ),

                if (_error != null) ...[
                  Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.content_copy, size: 18),
                        label: const Text('Copy raw error'),
                        onPressed: () async {
                          final txt = _rawError ?? _error!;
                          await Clipboard.setData(ClipboardData(text: txt));
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Raw error copied')),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],

                if (_lastWarnings.isNotEmpty) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: _lastWarnings.map((w) =>
                      Chip(label: Text(w), backgroundColor: Colors.amber.withOpacity(0.2))
                    ).toList(),
                  ),
                  const SizedBox(height: 12),
                ],

                for (final s in servers)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Card(
                      color: const Color(0x1AFFFFFF),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        title: Text(
                          s.name,
                          style: const TextStyle(
                            color: accent,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1),
                        ),
                        subtitle: const Text(
                          'provision via api-de.nokz.io',
                          style: TextStyle(color: Colors.white70),
                        ),
                        trailing: _busy && _activeServer == s.name
                            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                            : IconButton(
                                tooltip: 'Provision & Show QR',
                                icon: const Icon(Icons.qr_code_2_rounded, color: Colors.white70),
                                onPressed: _busy ? null : () => _provision(s),
                              ),
                      ),
                    ),
                  ),

                if (_lastConfig != null) ...[
                  const SizedBox(height: 18),
                  _sectionTitle('Config preview'),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(8)),
                    child: SelectableText(
                      _lastConfig!,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
                ],

                const SizedBox(height: 20),
                const Text(
                  'Provision host: api-de.nokz.io   •   Billing host: api-us.nokz.io',
                  style: TextStyle(color: Colors.white38, fontSize: 11),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'BUILD v403-DE-FORCED',
                  style: TextStyle(color: Colors.white30, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            t.toUpperCase(),
            style: const TextStyle(
              color: accent,
              fontSize: 14,
              letterSpacing: 2,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );

  Future<void> _showErrorWithForceOption(
      BuildContext context, String title, String sanitizedIni, String raw, String serverId) async {
    await showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: SelectableText(
            'We detected issues in the generated config.\n\n'
            'You can copy diagnostics below or still attempt import.\n\n'
            '--- RAW BEGIN ---\n$raw\n--- RAW END ---',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: raw));
              Navigator.of(context).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Raw error copied')),
              );
            },
            child: const Text('Copy RAW'),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Force show QR'),
            onPressed: () {
              Navigator.of(context).pop();
              _showQrSheet(
                context,
                'Config – ${serverId.contains("de") ? "Germany • Frankfurt" : "USA • New York"}',
                sanitizedIni,
                filenameHint: serverId.contains('de') ? 'nokz-de.conf' : 'nokz-us.conf',
              );
            },
          ),
        ],
      ),
    );
  }

  // Bottom sheet that shows QR + actions; expects already-sanitized INI
  void _showQrSheet(BuildContext context, String title, String configText, {String? filenameHint}) {
    final normalized = WgShare.normalizeIni(configText);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111511),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 4,
              width: 56,
              decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(99)),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: Colors.white),
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 6,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: 340,   // bigger QR for camera reliability
                  height: 340,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: ColoredBox(
                      color: Colors.white,
                      child: Center(
                        child: QrImageView(
                          data: normalized,
                          gapless: true,
                          errorCorrectionLevel: QrErrorCorrectLevel.M,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                ElevatedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: normalized));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Config copied to clipboard')),
                    );
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy config'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('WireGuard Config'),
                      content: SingleChildScrollView(
                        child: SelectableText(normalized, style: const TextStyle(fontFamily: 'monospace')),
                      ),
                      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
                    ),
                  ),
                  icon: const Icon(Icons.description_outlined),
                  label: const Text('Preview'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // file-based import (works even if QR camera rejects)
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        final saved = await WgShare.exportIni(
                          normalized,
                          basename: filenameHint ?? 'nokz.conf',
                        );
                        if (saved != null) {
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text('Saved to $saved — import it in the WireGuard app'),
                            ),
                          );
                        }
                      } catch (e) {
                        messenger.showSnackBar(
                          SnackBar(content: Text('Could not save the config: $e')),
                        );
                      }
                    },
                    icon: Icon(WgShare.isDesktop ? Icons.download : Icons.ios_share),
                    label: Text(
                      WgShare.isDesktop
                          ? 'Save .conf (Import into WireGuard)'
                          : 'Share .conf (Import via file)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
              child: const SizedBox.shrink(),
            ),
          ],
        );

        if (kIsWeb) {
          return Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), child: content);
        } else {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: content,
              ),
            ),
          );
        }
      },
    );
  }
}
