import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/design.dart';
import 'package:openmap/personalization.dart';

void main() {
  const channel = MethodChannel('openmap/media');
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MediaPrefs media;
  final calls = <MethodCall>[];
  var imageBytes = Uint8List(32);
  var clipLength = 1200;
  String? directory;

  setUp(() async {
    calls.clear();
    directory = null;
    imageBytes = Uint8List(32);
    clipLength = 1200;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'directory' => directory,
        'voices' => {'zh-test': '本机测试音色'},
        'speak' || 'play' => true,
        'pickAudio' => {
          'bytes': Uint8List.fromList('RIFF....WAVE'.codeUnits),
          'ms': clipLength,
        },
        'pickImage' => {'bytes': imageBytes},
        _ => null,
      };
    });
    media = MediaPrefs();
    await media.load();
  });

  tearDown(() {
    media.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> open(WidgetTester tester, Brightness mode) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(mode),
        builder: (_, child) => MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(1.3),
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  pushPage(context, PersonalizationPage(prefs: media)),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  testWidgets('small phone can preview both headings and cancel a draft', (
    tester,
  ) async {
    await open(tester, Brightness.dark);
    await tester.tap(find.text('正北向上'));
    await tester.tap(find.text('模拟右转'));
    await tester.pumpAndSettle();
    expect(find.text('车头向上'), findsOneWidget);
    expect(
      calls.singleWhere((c) => c.method == 'speak').arguments['text'],
      contains('湖滨路'),
    );
    await tester.ensureVisible(find.text('小车'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小车'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入图片'));
    await tester.pumpAndSettle();
    expect(find.textContaining('仅支持静态'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '箭头')).selected,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('crop square PNG, rotate and reject a transparent replacement', (
    tester,
  ) async {
    Future<void> waitForImage(Finder finder) async {
      for (var i = 0; i < 50; i++) {
        await tester.pumpAndSettle();
        if (finder.evaluate().isNotEmpty) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(finder, findsOneWidget);
    }

    final cache = await tester.runAsync(
      () => Directory.systemTemp.createTemp('openmap-media-'),
    );
    directory = cache!.path;
    addTearDown(() async {
      final file = File('${cache.path}/vehicle.media');
      if (await file.exists()) await file.delete();
      await cache.delete();
    });
    await tester.runAsync(media.load);
    await open(tester, Brightness.light);
    for (final transparent in [false, true]) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      if (!transparent) canvas.drawColor(Colors.green, BlendMode.src);
      final picture = recorder.endRecording();
      await tester.runAsync(() async {
        final image = await picture.toImage(20, 40);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        imageBytes = bytes!.buffer.asUint8List();
        image.dispose();
        picture.dispose();
      });
      final select = find.text(transparent ? '替换图片' : '导入图片');
      await tester.ensureVisible(select);
      await tester.pumpAndSettle();
      await tester.tap(select);
      await waitForImage(find.text('校正车头'));
      await tester.tap(find.byTooltip('向右旋转 90 度'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('使用图片'));
      await waitForImage(
        transparent ? find.textContaining('完全透明') : find.text('自定义'),
      );
      if (transparent) {
        expect(find.textContaining('完全透明'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
      }
      expect(find.text('自定义'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.text('保存'));
    await waitForImage(find.text('打开'));
    final restored = MediaPrefs();
    await tester.runAsync(restored.load);
    await tester.pumpWidget(MaterialApp(home: restored.marker(90)));
    expect(find.byType(Image), findsOneWidget);
    await tester.runAsync(restored.reset);
    expect(cache.listSync(), isEmpty);
    restored.dispose();
  });

  testWidgets(
    'invalid replacement preserves saved arrival audio, reset removes it',
    (tester) async {
      await open(tester, Brightness.light);
      await tester.fling(find.byType(ListView), const Offset(0, -1400), 2200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入音频').last);
      await tester.pumpAndSettle();
      expect(find.byTooltip('试听到达语'), findsOneWidget);
      clipLength = 5001;
      await tester.tap(find.text('替换'));
      await tester.pumpAndSettle();
      expect(find.textContaining('录音不能超过'), findsOneWidget);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(media.hasClip('arrive'), isTrue);
      expect(media.hasClip('start'), isFalse);
      await media.playClip('arrive');
      expect(calls.where((c) => c.method == 'play'), hasLength(1));
      await media.reset();
      expect(media.hasClip('arrive'), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'no native speech reports unavailable without breaking navigation',
    () async {
      messenger.setMockMethodCallHandler(channel, null);
      await media.load();
      await media.speak('前方右转');
      expect(media.voiceAvailable, isFalse);
      await media.stop();
    },
  );
}
