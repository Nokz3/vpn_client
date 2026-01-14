import 'package:flutter/material.dart';
import 'pages/server_list_page.dart';
import 'pages/pay_page.dart'; // <-- add this import

void main() {
  runApp(const VPNApp());
}

class VPNApp extends StatelessWidget {
  const VPNApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nokz – Provisioner',
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: const ColorScheme.dark(),
        useMaterial3: true,
        fontFamily: 'ShareTechMono',
        textTheme: const TextTheme().apply(fontFamily: 'ShareTechMono'),
        primaryTextTheme: const TextTheme().apply(fontFamily: 'ShareTechMono'),
      ),

      // Home stays your server list
      home: const Scaffold(body: ServerListPage()),

      // Add the /pay named route
      onGenerateRoute: (settings) {
        if (settings.name == '/pay') {
          final args = (settings.arguments as Map<String, String>?) ?? const {};
          return MaterialPageRoute(
            builder: (_) => PayPage(
              jwt: args['jwt'] ?? '',
              initialRegionBase: args['base'] ?? 'https://api-de.nokz.io',
            ),
          );
        }
        return null; // default handling
      },

      debugShowCheckedModeBanner: false,
    );
  }
}
