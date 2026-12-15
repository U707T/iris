import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_zustand/flutter_zustand.dart';
import 'package:iris/l10n/app_localizations.dart';
import 'package:iris/models/store/app_state.dart';
import 'package:iris/store/use_app_store.dart';
import 'package:iris/utils/platform.dart';
import 'package:iris/widgets/popups/settings/play.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child) => StoreScope(
  child: MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  ),
);

void main() {
  late Directory supportDir;

  setUpAll(() async {
    supportDir = await Directory.systemTemp.createTemp('iris_focus_pause');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => supportDir.path,
        );
    await useAppStore().ready;
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  setUp(() {
    useAppStore().set(const AppState(pauseOnFocusLoss: false));
  });

  tearDown(() => debugIsDesktopOverride = null);

  testWidgets('PC 设置项默认关闭，点一下打开并写进 AppState', (tester) async {
    await tester.pumpWidget(_app(const Play()));
    await tester.pump();

    expect(find.text('窗口失去焦点时暂停'), findsOneWidget);

    final toggle = find.descendant(
      of: find.widgetWithText(ListTile, '窗口失去焦点时暂停'),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(toggle).value, isFalse);

    await tester.tap(find.widgetWithText(ListTile, '窗口失去焦点时暂停'));
    await tester.pump();

    expect(useAppStore().state.pauseOnFocusLoss, isTrue);
  });

  testWidgets('移动端不显示失焦暂停设置', (tester) async {
    debugIsDesktopOverride = false;

    await tester.pumpWidget(_app(const Play()));
    await tester.pump();

    expect(find.text('窗口失去焦点时暂停'), findsNothing);
  });
}
