import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vpn_client/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('home asks for a website-issued key and does not show one', (tester) async {
    await tester.pumpWidget(const VPNApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('NOKZ VPN'), findsOneWidget);
    expect(find.text('Add account key'), findsOneWidget);
    expect(find.textContaining('NOKZ-'), findsNothing);
    expect(find.textContaining('Account key:'), findsNothing);
  });
}
