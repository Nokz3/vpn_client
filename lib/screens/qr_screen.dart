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
                  child: ElevatedButton(
                    onPressed: () async {
                      await WgShare.shareIniFile(
                        iniText,
                        basename: filename ?? 'nokz.conf',
                      );
                    },
                    child: const Text('Share .conf (Import via file)'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Tip: if camera import fails, tap Share and pick the WireGuard app.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
