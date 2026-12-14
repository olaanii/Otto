import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const captureDesigns = bool.fromEnvironment('OTTO_CAPTURE_DESIGNS');

void registerDesignFonts() {
  if (!captureDesigns) return;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
    for (final name in ['Inter', 'JetBrainsMono']) {
      final bytes = rootBundle.load('assets/fonts/$name.ttf');
      for (final family in name == 'Inter'
          ? ['Inter', 'Roboto', 'Ahem']
          : ['JetBrains Mono']) {
        await (FontLoader(family)..addFont(bytes)).load();
      }
    }
  });
}

Future<void> captureDesign(WidgetTester tester, String name) async {
  if (!captureDesigns) return;
  await tester.pump();
  final view = tester.binding.renderViews.first;
  final layer = view.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final ratio = tester.view.devicePixelRatio;
    final image = await layer.toImage(ui.Offset.zero & (view.size * ratio),
        pixelRatio: 1 / ratio);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory('build/design-review')
        ..createSync(recursive: true);
      File('${directory.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
