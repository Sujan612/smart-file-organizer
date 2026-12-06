import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_file_organizer/widgets/app_logo.dart';

// Replaces the counter-app sample that `flutter create` generates.
// (The full app starts the Python engine, so it is not pumped in a unit test.)
void main() {
  testWidgets('logo renders at the requested size', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: AppLogo(size: 80))),
    );
    expect(tester.getSize(find.byType(AppLogo)), const Size(80, 80));
  });
}
