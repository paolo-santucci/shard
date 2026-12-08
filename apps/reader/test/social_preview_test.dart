import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shard_reader/social_preview.dart';
import 'package:shard_reader/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('fixture preview is manual and video never auto plays',(tester) async {
    tester.view.physicalSize=const Size(1000,1000);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
      localizationsDelegates:AppLocalizations.localizationsDelegates,
      supportedLocales:AppLocalizations.supportedLocales,
      locale:Locale('en'),home:SocialPreview()));
    await tester.pumpAndSettle();
    expect(find.text('Simulate play'),findsNothing);
    await tester.tap(find.text('Next fixture'));
    await tester.pumpAndSettle();
    expect(find.text('1/3'),findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('Simulate play'),findsOneWidget);
    await tester.tap(find.text('Simulate play'));
    await tester.pumpAndSettle();
    expect(find.text('Simulate pause'),findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('Simulate pause'),findsNothing);
  });
}
