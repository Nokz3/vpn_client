// lib/screens/qr_screen.dart
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../services/wg_share.dart';

class WgQrView extends StatelessWidget {
  final String ini;         // raw INI from API
  final String? filename;   // e.g. nokz-de.conf or nokz-us.conf

  const WgQrView({super.key, required this.ini, this.filename});

  @override
  Widget build(BuildContext context) {
    final iniText = WgShare.normalizeIni(ini);

    return Scaffold(
      appBar: AppBar(title: const Text('Scan in WireGuard')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: QrImageView(
                  data: iniText,
                  version: QrVersions.auto,
                  size: 320,
                  gapless: true,
                  errorCorrectionLevel: QrErrorCorrectLevel.M,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Builder(
                    builder: (ctx) => ElevatedButton(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(ctx);
                        try {
                          final saved = await WgShare.exportIni(
                            iniText,
                            basename: filename ?? 'nokz.conf',
                          );
                          if (saved != null) {
                            messenger.showSnackBar(
                              SnackBar(content: Text('Saved to $saved')),
                            );
                          }
                        } catch (e) {
                          messenger.showSnackBar(
                            SnackBar(content: Text('Could not save the config: $e')),
                          );
                        }
                      },
                      child: Text(
                        WgShare.isDesktop
                            ? 'Save .conf (Import into WireGuard)'
                            : 'Share .conf (Import via file)',
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              WgShare.isDesktop
                  ? 'Tip: save the file, then in the WireGuard app choose Import tunnel(s) from file.'
                  : 'Tip: if camera import fails, tap Share and pick the WireGuard app.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
