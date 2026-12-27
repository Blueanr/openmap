part of 'personalization.dart';

bool _at(Uint8List bytes, int index, String tag) {
  if (bytes.length < tag.length + index) return false;
  for (var i = 0; i < tag.length; i++) {
    if (bytes[i + index] != tag.codeUnitAt(i)) return false;
  }
  return true;
}

String? _audioType(Uint8List bytes) {
  if (_at(bytes, 0, 'RIFF') && _at(bytes, 8, 'WAVE')) return 'wav';
  if (_at(bytes, 4, 'ftyp')) return 'm4a';
  if (_at(bytes, 0, 'ID3') ||
      (bytes.length > 2 && bytes[0] == 255 && (bytes[1] & 0xe6) == 0xe2)) {
    return 'mp3';
  }
  return null;
}

Future<ui.Image> _decodeImage(Uint8List bytes) async {
  if (bytes.length > 5 * 1024 * 1024) {
    throw const FormatException('图片不能超过 5 MB');
  }
  String format;
  if (_at(bytes, 0, '\x89PNG\r\n\x1a\n')) {
    format = 'png';
    // Some platform decoders report only the still fallback frame of APNG.
    final data = ByteData.sublistView(bytes);
    for (var i = 8; i + 12 <= bytes.length; i += 12 + data.getUint32(i)) {
      if (_at(bytes, i + 4, 'acTL')) throw const FormatException('请选择静态图片');
      if (_at(bytes, i + 4, 'IDAT')) break;
    }
  } else if (_at(bytes, 0, '\xff\xd8\xff')) {
    format = 'jpg';
  } else if (_at(bytes, 0, 'RIFF') && _at(bytes, 8, 'WEBP')) {
    format = 'webp';
    if (_at(bytes, 12, 'VP8X') && bytes.length > 20 && (bytes[20] & 2) != 0) {
      throw const FormatException('请选择静态图片');
    }
  } else {
    throw const FormatException('仅支持静态 PNG、JPEG 或 WebP 图片');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final width = descriptor.width;
      final height = descriptor.height;
      // Bound the decoded preview before allocating the full raster.
      if (math.max(width, height) > 4096) {
        throw const FormatException('图片长边不能超过 4096 像素');
      }
      final scale = math.min(1.0, 1536 / math.max(width, height));
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (width * scale).round()),
        targetHeight: math.max(1, (height * scale).round()),
      );
      try {
        final error = validateAsset({
          'kind': 'image',
          'format': format,
          'bytes': bytes.length,
          'width': width,
          'height': height,
          'frames': codec.frameCount,
          'visible': true,
        });
        if (error != null) throw FormatException(error);
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

class _CropDialog extends StatefulWidget {
  const _CropDialog(this.image);
  final ui.Image image;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<_CropDialog> {
  double zoom = 1;
  double angle = 0;
  Offset offset = Offset.zero;
  String? error;
  bool saving = false;
  // showDialog returns at pop, before its outgoing animation stops painting.
  late final preview = widget.image.clone();
  _CropPainter get painter => _CropPainter(preview, zoom, angle, offset);

  @override
  void dispose() {
    preview.dispose();
    super.dispose();
  }

  Future<void> finish() async {
    setState(() => saving = true);
    try {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size.square(256));
      final picture = recorder.endRecording();
      final image = await picture.toImage(256, 256);
      picture.dispose();
      try {
        final pixels = (await image.toByteData())!;
        var visible = false;
        for (var i = 3; i < pixels.lengthInBytes; i += 4) {
          if (pixels.getUint8(i) != 0) {
            visible = true;
            break;
          }
        }
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        error = validateAsset({
          'kind': 'image',
          'format': 'png',
          'bytes': bytes.lengthInBytes,
          'width': 256,
          'height': 256,
          'frames': 1,
          'visible': visible,
        });
        if (mounted &&
            error == null &&
            ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(
            context,
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          );
        }
      } finally {
        image.dispose();
      }
    } catch (_) {
      error = '图片处理失败，请换一张图片';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    title: const Text('校正车头'),
    content: SizedBox(
      width: 280,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('拖动图片裁剪，将车头转向正上方。'),
            const Icon(Icons.arrow_upward_rounded),
            AspectRatio(
              aspectRatio: 1,
              child: LayoutBuilder(
                builder: (_, box) => GestureDetector(
                  onPanUpdate: (details) =>
                      setState(() => offset += details.delta / box.maxWidth),
                  child: ColoredBox(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    child: ClipRect(child: CustomPaint(painter: painter)),
                  ),
                ),
              ),
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            Row(
              children: [
                const Icon(Icons.zoom_in_rounded, semanticLabel: '缩放'),
                Expanded(
                  child: Slider(
                    min: .1,
                    max: 4,
                    value: zoom,
                    onChanged: (v) => setState(() => zoom = v),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                IconButton(
                  tooltip: '向右旋转 90 度',
                  icon: const Icon(Icons.rotate_right_rounded),
                  onPressed: () => setState(() => angle = (angle + 90) % 360),
                ),
                Expanded(
                  child: Slider(
                    min: 0,
                    max: 360,
                    divisions: 360,
                    value: angle,
                    label: '${angle.round()}°',
                    onChanged: (v) => setState(() => angle = v),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: saving ? null : finish,
        child: const Text('使用图片'),
      ),
    ],
  );
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.zoom, this.angle, this.offset);
  final ui.Image image;
  final double zoom, angle;
  final Offset offset;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.width;
    final scale = side * zoom / math.min(image.width, image.height);
    canvas.save();
    canvas.translate(side * (.5 + offset.dx), side * (.5 + offset.dy));
    canvas.rotate(angle * math.pi / 180);
    canvas.scale(scale);
    canvas.drawImage(
      image,
      Offset(-image.width / 2, -image.height / 2),
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CropPainter oldDelegate) => true;
}
