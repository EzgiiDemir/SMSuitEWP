// SMSuit EWP — temel smoke test: uygulama çökmeden login ekranına açılıyor mu?

import 'package:flutter_test/flutter_test.dart';

import 'package:smsuit_ewp/main.dart';

void main() {
  testWidgets('App boots to login screen when logged out', (tester) async {
    await tester.pumpWidget(const SMSuitEWPApp(startLoggedIn: false));

    expect(find.text('SMSuit EWP'), findsOneWidget);
    expect(find.text('Giriş Yap'), findsOneWidget);
  });
}
