import 'package:flutter_test/flutter_test.dart';
import 'package:dilify/main.dart';

void main() {
  testWidgets('Go-dili splash screen smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const DilifyApp());
    expect(find.text('Go-dili'), findsOneWidget);
    expect(find.text('Understand. Learn. Do.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });
}