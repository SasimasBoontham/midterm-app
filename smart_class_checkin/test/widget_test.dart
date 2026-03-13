import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:smart_class_checkin/main.dart';

void main() {
  testWidgets('renders login screen with MFU domain notice', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const SmartClassApp(firebaseError: null));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Login with MFU Email'), findsOneWidget);
    expect(find.textContaining('@lamduan.mfu.ac.th'), findsWidgets);
    expect(find.text('เข้าสู่ระบบ'), findsOneWidget);
  });
}
