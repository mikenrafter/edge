import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ui2/theme.dart';
final _k = GlobalKey();
void main() {
  testWidgets('fab', (t) async {
    t.view.physicalSize = const Size(400, 200); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    const shape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16)));
    Widget v(Widget fab) => Expanded(child: Center(child: fab));
    await t.pumpWidget(RepaintBoundary(key: _k, child: MaterialApp(theme: buildTheme(Brightness.dark), home: Scaffold(body: Row(children: [
      v(FloatingActionButton(onPressed: () {}, child: const Icon(Icons.add))),
      v(FloatingActionButton(onPressed: () {}, shape: shape, backgroundColor: const Color(0xFF5C5FD6), child: const Icon(Icons.add))),
      v(FloatingActionButton(onPressed: () {}, shape: shape, elevation: 0, focusElevation: 0, hoverElevation: 0, highlightElevation: 0, backgroundColor: const Color(0xFF5C5FD6), child: const Icon(Icons.add))),
    ])))));
    await t.pump(const Duration(milliseconds: 500));
    final b = t.renderObject<RenderRepaintBoundary>(find.byKey(_k));
    await t.runAsync(() async { final i = await b.toImage(); final d = await i.toByteData(format: ui.ImageByteFormat.png); await File('${Platform.environment['SHOTS_OUT']}/fab.png').create(recursive: true); await File('${Platform.environment['SHOTS_OUT']}/fab.png').writeAsBytes(d!.buffer.asUint8List()); });
  });
}
