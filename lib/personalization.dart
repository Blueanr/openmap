import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';

part 'media_editor.dart';
part 'media_marker.dart';

const _channel = MethodChannel('openmap/media');

enum _Style { arrow, car, custom }

class _Draft {
  _Draft();
  _Style style = _Style.arrow;
  int size = 1;
  bool indicator = false;
  Uint8List? image;
  String? voice;
  double speed = 1;
  final clips = <String, Uint8List>{};

  Map<String, Object?> encode() => {
    'style': style.name,
    'size': size,
    'indicator': indicator,
    'image': image,
    'voice': voice,
    'speed': speed,
    'clips': clips,
  };

  _Draft.from(Map data) {
    style = _Style.values.byName(data['style']);
    size = (data['size'] as int).clamp(0, 2);
    indicator = data['indicator'];
    image = data['image'];
    voice = data['voice'];
    speed = (data['speed'] as double).clamp(.8, 1.2);
    clips.addAll((data['clips'] as Map).cast<String, Uint8List>());
    if (style == _Style.custom && image == null) style = _Style.arrow;
  }

  Widget marker(double heading) {
    final width = [36.0, 46.0, 56.0][size];
    final arrow = CustomPaint(painter: const _MarkerPainter(false));
    return Semantics(
      label: '我的车标',
      child: Transform.rotate(
        angle: heading * math.pi / 180,
        child: SizedBox.square(
          dimension: width,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              switch (style) {
                _Style.arrow => arrow,
                _Style.car => CustomPaint(painter: const _MarkerPainter(true)),
                _Style.custom => Image.memory(
                  image!,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => arrow,
                ),
              },
              if (indicator)
                const Positioned(
                  top: -13,
                  left: 0,
                  right: 0,
                  child: Icon(
                    Icons.expand_less_rounded,
                    size: 23,
                    color: Color(0xff00745c),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class MediaPrefs extends ChangeNotifier {
  _Draft _saved = _Draft();
  File? _file;
  Map<String, String> _voices = {};
  bool _available = false;
  bool get voiceAvailable => _available;
  bool hasClip(String event) => _saved.clips.containsKey(event);
  Widget marker(double heading) => _saved.marker(heading);

  /// One transparent sprite per map style. MapLibre rotates it on the GPU.
  Future<Uint8List> vehicleSprite() async {
    final side = [72, 92, 112][_saved.size];
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final size = Size.square(side.toDouble());
    var custom = false;
    if (_saved.style == _Style.custom && _saved.image != null) {
      try {
        final codec = await ui.instantiateImageCodec(
          _saved.image!,
          targetWidth: side,
        );
        try {
          final image = (await codec.getNextFrame()).image;
          canvas.drawImageRect(
            image,
            Rect.fromLTWH(
              0,
              0,
              image.width.toDouble(),
              image.height.toDouble(),
            ),
            Offset.zero & size,
            Paint()..filterQuality = FilterQuality.high,
          );
          image.dispose();
          custom = true;
        } finally {
          codec.dispose();
        }
      } catch (_) {
        // Keep the built-in marker available for damaged imports.
      }
    }
    if (!custom) {
      canvas.save();
      _MarkerPainter(_saved.style == _Style.car).paint(canvas, size);
      canvas.restore();
    }
    if (_saved.indicator) {
      final x = side / 2;
      final arrow = Path()
        ..moveTo(x - 9, 11)
        ..lineTo(x, 3)
        ..lineTo(x + 9, 11);
      canvas.drawPath(
        arrow,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..color = const Color(0xff00745c),
      );
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(side, side);
    picture.dispose();
    try {
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
          .asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> load() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'unavailable') _setAvailable(false);
    });
    try {
      final root = await _channel.invokeMethod<String>('directory');
      if (root != null) {
        final file = _file = File('$root/vehicle.media');
        if (await file.exists()) {
          final data = await file.readAsBytes();
          final settings = const StandardMessageCodec().decodeMessage(
            ByteData.sublistView(data),
          );
          _saved = _Draft.from(settings as Map);
        }
      }
    } catch (_) {
      // An unsupported host or a damaged preferences file uses built-in defaults.
      _saved = _Draft();
    }
    await _refreshVoices();
  }

  Future<void> _refreshVoices() async {
    try {
      _voices = await _channel.invokeMapMethod<String, String>('voices') ?? {};
    } catch (_) {
      _voices = {};
    }
    _available = _voices.isNotEmpty;
    notifyListeners();
  }

  void _setAvailable(bool value) {
    if (value == _available) return;
    _available = value;
    notifyListeners();
  }

  // Commit the edited marker and both short clips as one atomic, backup-excluded file.
  Future<void> _save(_Draft draft) async {
    final file = _file;
    if (file != null) {
      final data = const StandardMessageCodec().encodeMessage(draft.encode())!;
      final staged = File('${file.path}.tmp');
      await staged.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await staged.rename(file.path);
    } else if (Platform.isIOS || Platform.isAndroid) {
      throw const FileSystemException('本机存储不可用');
    }
    _saved = draft;
    notifyListeners();
  }

  Future<void> reset() async {
    await stop();
    final file = _file;
    if (file != null) {
      for (final item in [file, File('${file.path}.tmp')]) {
        if (await item.exists()) await item.delete();
      }
    }
    _saved = _Draft();
    notifyListeners();
  }

  Future<void> speak(String text) => _say(text, _saved);
  Future<void> _say(String text, _Draft draft) async {
    try {
      _setAvailable(
        await _channel.invokeMethod<bool>('speak', {
              'text': text,
              'voice': draft.voice,
              'rate': draft.speed,
            }) ==
            true,
      );
    } catch (_) {
      _setAvailable(false);
    }
  }

  Future<void> playClip(String event) async {
    final bytes = _saved.clips[event];
    if (bytes != null) await _play(bytes);
  }

  Future<bool> _play(Uint8List data) async {
    try {
      return await _channel.invokeMethod<bool>('play', data) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // No native player on the test host.
    } on PlatformException {
      // Nothing to stop when the OS has already interrupted playback.
    }
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    stop();
    super.dispose();
  }
}

class PersonalizationPage extends StatefulWidget {
  const PersonalizationPage({super.key, required this.prefs});
  final MediaPrefs prefs;

  @override
  State<PersonalizationPage> createState() => _PersonalizationPageState();
}

class _PersonalizationPageState extends State<PersonalizationPage> {
  late final _Draft draft = _Draft.from(widget.prefs._saved.encode());
  bool? night;
  bool headUp = false;
  bool busy = false;
  int turns = 0;

  @override
  void initState() {
    super.initState();
    widget.prefs._refreshVoices().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    widget.prefs.stop();
    super.dispose();
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> importAsset({String? event}) async {
    if (busy) return;
    setState(() => busy = true);
    const imageHelp = '请选择 5 MB 以内的静态 PNG、JPEG 或 WebP 图片';
    const audioHelp = '请选择 5 秒、2 MB 以内的 MP3、M4A 或 WAV 音频';
    try {
      final data = await _channel.invokeMapMethod<String, Object?>(
        event == null ? 'pickImage' : 'pickAudio',
      );
      if (data == null || !mounted) return;
      final bytes = data['bytes'] as Uint8List;
      if (event == null) {
        final image = await _decodeImage(bytes);
        try {
          if (!mounted) return;
          final cropped = await showDialog<Uint8List>(
            context: context,
            builder: (_) => _CropDialog(image),
          );
          if (cropped != null && mounted) {
            draft.image = cropped;
            draft.style = _Style.custom;
          }
        } finally {
          image.dispose();
        }
      } else {
        final format = _audioType(bytes);
        if (format == null) throw const FormatException(audioHelp);
        final error = validateAsset({
          'kind': 'audio',
          'format': format,
          'bytes': bytes.length,
          'durationMs': data['ms'],
        });
        if (error != null) throw FormatException(error);
        draft.clips[event] = bytes;
      }
    } on PlatformException catch (error) {
      message(
        error.code == 'size'
            ? (event == null ? imageHelp : audioHelp)
            : error.message ?? '无法打开此文件',
      );
    } on MissingPluginException {
      message('请在 Android 或 iOS 上选择文件');
    } on FormatException catch (error) {
      message(error.message);
    } catch (_) {
      message('无法读取文件，请确认内容完整且格式正确');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.prefs._save(draft);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } catch (_) {
      message('保存失败，请检查本机剩余空间');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget section(String title, List<Widget> children) => Card(
    color: Theme.of(context).colorScheme.surface,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    elevation: 0,
    margin: const EdgeInsets.only(top: 16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );

  Widget clipTile(String event, String label) {
    final data = draft.clips[event];
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(label),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (data != null) ...[
              IconButton(
                tooltip: '试听$label',
                icon: const Icon(Icons.play_circle_outline_rounded),
                onPressed: () async {
                  if (!await widget.prefs._play(data)) message('播放失败，请重新选择音频');
                },
              ),
              IconButton(
                tooltip: '删除$label',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () {
                  widget.prefs.stop();
                  setState(() => draft.clips.remove(event));
                },
              ),
            ],
            TextButton(
              onPressed: () => importAsset(event: event),
              child: Text(data == null ? '导入音频' : '替换'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> sample(String line) async {
    await widget.prefs._say(line, draft);
    if (mounted && !widget.prefs.voiceAvailable) message('语音不可用，请先安装离线中文语音');
  }

  @override
  Widget build(BuildContext context) {
    final dark = night ?? Theme.of(context).brightness == Brightness.dark;
    final voices = widget.prefs._voices;
    final muted = voices.isEmpty;
    final hasVoice = voices.containsKey(draft.voice);
    return Scaffold(
      appBar: AppBar(title: const Text('导航个性化')),
      body: SafeArea(
        top: false,
        child: IgnorePointer(
          ignoring: busy,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  height: 178,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      TweenAnimationBuilder<double>(
                        tween: Tween(end: turns * 90.0),
                        duration: const Duration(milliseconds: 650),
                        curve: Curves.easeInOutCubic,
                        builder: (_, degrees, _) => CustomPaint(
                          painter: _RoadPainter(dark, headUp ? -degrees : 0),
                          child: Center(
                            child: draft.marker(headUp ? 0 : degrees),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 10,
                        left: 12,
                        child: Text(
                          '模拟导航',
                          style: TextStyle(
                            color: dark
                                ? Colors.white
                                : const Color(0xff284c43),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Positioned(
                        top: 8,
                        right: 8,
                        child: IconButton.filledTonal(
                          tooltip: dark ? '预览浅色地图' : '预览深色地图',
                          icon: Icon(
                            dark
                                ? Icons.light_mode_rounded
                                : Icons.dark_mode_rounded,
                          ),
                          onPressed: () => setState(() => night = !dark),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    onPressed: () => setState(() => headUp = !headUp),
                    icon: const Icon(Icons.explore_outlined),
                    label: Text(headUp ? '车头向上' : '正北向上'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      setState(() => turns++);
                      sample('前方 300 米，右转进入湖滨路。');
                    },
                    icon: const Icon(Icons.turn_right_rounded),
                    label: const Text('模拟右转'),
                  ),
                ],
              ),
              section('我的车标', [
                Wrap(
                  spacing: 8,
                  children: [
                    for (final style in _Style.values)
                      ChoiceChip(
                        label: Text(switch (style) {
                          _Style.arrow => '箭头',
                          _Style.car => '小车',
                          _Style.custom => draft.image == null ? '导入图片' : '自定义',
                        }),
                        selected: draft.style == style,
                        onSelected: (_) {
                          if (style == _Style.custom && draft.image == null) {
                            importAsset();
                            return;
                          }
                          setState(() => draft.style = style);
                        },
                      ),
                  ],
                ),
                if (draft.image != null)
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: () => importAsset(),
                        child: const Text('替换图片'),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          if (draft.style == _Style.custom) {
                            draft.style = _Style.arrow;
                          }
                          draft.image = null;
                        }),
                        child: const Text('删除图片'),
                      ),
                    ],
                  )
                else
                  const Text('静态 PNG、JPEG 或 WebP，最大 5 MB，长边不超过 4096 像素。'),
                const Divider(height: 24),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('大小'),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (var i = 0; i < 3; i++)
                          ChoiceChip(
                            label: Text(['小', '中', '大'][i]),
                            showCheckmark: false,
                            selected: i == draft.size,
                            onSelected: (_) => setState(() => draft.size = i),
                          ),
                      ],
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('方向指示'),
                  value: draft.indicator,
                  onChanged: (v) => setState(() => draft.indicator = v),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() {
                      draft.style = _Style.arrow;
                      draft.size = 1;
                      draft.indicator = false;
                    }),
                    child: const Text('恢复默认车标'),
                  ),
                ),
              ]),
              section('离线中文播报', [
                if (muted)
                  const Text('语音不可用，仅图文引导。请在系统中安装离线中文语音后重新进入。')
                else
                  DropdownButton<String>(
                    value: hasVoice ? draft.voice : null,
                    hint: const Text('本机默认中文音色'),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<String>(
                        value: null,
                        child: Text('本机默认中文音色'),
                      ),
                      for (final entry in voices.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(
                            entry.value,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => draft.voice = v),
                  ),
                if (!muted && !hasVoice && draft.voice != null)
                  const Text('原音色不可用，将使用本机默认中文音色。'),
                const SizedBox(height: 10),
                Text('语速  ${draft.speed.toStringAsFixed(1)} 倍'),
                Slider(
                  value: draft.speed,
                  min: .8,
                  max: 1.2,
                  divisions: 4,
                  onChanged: (v) => setState(() => draft.speed = v),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final item in {
                      '转弯': '前方 300 米，右转进入湖滨路。',
                      '偏航': '您已偏离路线，正在重新规划。',
                    }.entries)
                      OutlinedButton.icon(
                        onPressed: muted ? null : () => sample(item.value),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text('试听${item.key}'),
                      ),
                  ],
                ),
              ]),
              section('自录提示', [
                const Text('支持 MP3、M4A 或 WAV，每条不超过 5 秒和 2 MB。转向提示优先播放。'),
                clipTile('start', '出发语'),
                clipTile('arrive', '到达语'),
              ]),
              const SizedBox(height: 16),
              const Text('素材仅保存在本机。返回将放弃尚未保存的修改。', textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.all(16),
        child: FilledButton(
          onPressed: busy ? null : save,
          child: const Text('保存'),
        ),
      ),
    );
  }
}
