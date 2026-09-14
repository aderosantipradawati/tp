// Basic smoke test: confirms the app builds and the initial "pick a photo"
// prompt is visible before any photo has been picked.

import 'package:flutter_test/flutter_test.dart';

import 'package:tp/main.dart';

void main() {
  testWidgets('Shows initial prompt before a photo is picked', (WidgetTester tester) async {
    await tester.pumpWidget(const ThermalCameraApp());

    expect(find.text('Pick a photo to preview thermal filters'), findsOneWidget);
    expect(find.text('Pick a photo'), findsOneWidget);
  });
}
