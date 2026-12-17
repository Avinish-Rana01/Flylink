import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flylink/main.dart';
import 'package:flylink/hub.dart';

class TestHub extends Hub {
  TestHub(this.computer) {
    loading = false;
    name = computer ? 'Studio PC' : 'Android phone';
  }
  @override
  final bool computer;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('packages/lucide_icons_flutter/Lucide')
      ..addFont(
        rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
      );
    await loader.load();
    final base = Platform.isWindows
        ? 'C:/Windows/Fonts/segoeui'
        : '/usr/share/fonts/truetype/dejavu/DejaVuSans';
    final font = FontLoader(Platform.isWindows ? 'Segoe UI' : 'Roboto');
    for (final file in [File('$base.ttf'), File('${base}b.ttf')]) {
      if (file.existsSync()) {
        font.addFont(file.readAsBytes().then(ByteData.sublistView));
      }
    }
    await font.load();
  });
  for (final width in [360, 1200]) {
    testWidgets('layout and navigation at $width', (tester) async {
      tester.view.physicalSize = Size(width.toDouble(), 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final hub = TestHub(width > 600);
      final key = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [hubProvider.overrideWith((_) => hub)],
          child: RepaintBoundary(key: key, child: const Flylink()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Flylink'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('PREVIEWS')) {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('build/previews/home-$width.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }
      for (int i = 1; i < 5; i++) {
        hub.go(i);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      hub.toggle(true);
      hub.pair();
      await tester.pumpAndSettle();
      expect(find.text('Nearby'), findsOneWidget);
      await tester.tap(find.text('Internet'));
      await tester.pumpAndSettle();
      expect(find.text('Configure pairing service'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
