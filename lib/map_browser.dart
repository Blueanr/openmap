import 'package:flutter/material.dart';

import 'design.dart';
import 'device_location.dart';
import 'live_position.dart';
import 'online_map.dart';
import 'web_service.dart';

/// A foreground map can track the device, or return a point selected by hand.
/// Merely opening it never starts GPS.
class MapBrowser extends StatefulWidget {
  const MapBrowser({
    super.key,
    required this.profile,
    required this.device,
    required this.onSearch,
    required this.onPick,
    required this.start,
    required this.initial,
    this.destination,
    this.route,
    this.service,
    required this.onSettings,
    required this.onServices,
    required this.onBack,
  });
  final Profile profile;
  final DeviceLocation device;
  final VoidCallback onSearch, onServices, onSettings, onBack;
  final void Function(WebPlace, bool) onPick;
  final bool start;
  final WebPlace initial;
  final WebPlace? destination;
  final WebRoute? route;
  final WebService? service;

  @override
  State<MapBrowser> createState() => _MapBrowserState();
}

class _MapBrowserState extends State<MapBrowser> with WidgetsBindingObserver {
  final mapKey = GlobalKey<OnlineMapState>();
  late final feed = LivePosition(
    widget.device,
    widget.service ?? WebService(widget.profile),
  );
  bool following = true;
  MapFix? current;
  WebPlace? selected;
  String? notice;
  bool get tracking => feed.running;
  bool get overview => widget.destination != null && !widget.start;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.route case final route?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        mapKey.currentState?.fitPath(
          route.geometry.isEmpty ? route.points : route.geometry,
        );
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    feed.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (tracking &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused)) {
      _stop('已退出前台，定位停止');
    }
  }

  void _stop([String? reason]) {
    feed.stop();
    setState(() {
      current = null;
      following = false;
      notice = reason;
    });
  }

  Future<void> _locate() async {
    if (tracking) {
      setState(() => following = true);
      if (current != null) {
        mapKey.currentState?.recenter(current!.place, zoom: 16);
      }
      return;
    }
    if (!await confirm(
          context,
          '开启实时定位？',
          locationExplanation(widget.profile.source),
          '同意并定位',
        ) ||
        !mounted) {
      return;
    }
    setState(() {
      following = true;
      notice = '正在定位…';
    });
    feed.start(
      onFix: (fix) {
        final first = current == null;
        setState(() {
          current = fix;
          notice = null;
        });
        if (first && following) {
          mapKey.currentState?.recenter(fix.place, zoom: 16);
        }
      },
      onWeak: (reason) {
        setState(() {
          current = null;
          notice = reason;
        });
      },
      onFailure: (error) async {
        _stop(error.toString());
        if (error is LocationFailure &&
            await confirm(context, '无法定位', error.toString(), '系统设置') &&
            mounted) {
          try {
            await widget.device.openSettings();
          } catch (_) {
            if (mounted) message(context, '请从系统设置开启精确定位');
          }
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final route = widget.route;
    final path = route == null
        ? const <List<num>>[]
        : route.geometry.isEmpty
        ? route.points
        : route.geometry;
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              OnlineMap(
                controlsTop: 84,
                key: mapKey,
                profile: widget.profile,
                center: current?.place ?? widget.initial,
                marker: selected ?? widget.destination,
                path: path,
                position: current?.place,
                bearing: current?.gps.bearing ?? 0,
                initialZoom: widget.destination == null ? 12 : 15,
                service: widget.service,
                follow: following,
                onPan: () => setState(() => following = false),
                onPick: overview
                    ? null
                    : (p) => setState(() {
                        following = false;
                        selected = p;
                      }),
              ),
              Positioned(
                left: 12,
                right: 12,
                top: 10,
                child: Material(
                  color: colors.surface,
                  elevation: 5,
                  shadowColor: Colors.black38,
                  borderRadius: BorderRadius.circular(18),
                  child: SizedBox(
                    height: 58,
                    child: Row(
                      children: [
                        if (overview || widget.start)
                          BackButton(onPressed: widget.onBack)
                        else
                          IconButton(
                            tooltip: '设置',
                            icon: const Icon(Icons.menu_rounded),
                            onPressed: () {
                              _stop();
                              widget.onSettings();
                            },
                          ),
                        Expanded(
                          child: InkWell(
                            onTap: widget.onSearch,
                            child: SizedBox(
                              height: 54,
                              child: Row(
                                children: [
                                  Icon(
                                    overview
                                        ? Icons.place
                                        : Icons.search_rounded,
                                    color: colors.primary,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      overview
                                          ? widget.destination!.name
                                          : widget.profile.enabled.contains(
                                              'search',
                                            )
                                          ? widget.start
                                                ? '搜索出发地'
                                                : '搜地点或地址'
                                          : '输入坐标',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const VerticalDivider(indent: 16, endIndent: 16),
                        TextButton(
                          onPressed: () {
                            _stop();
                            widget.onServices();
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.profile.source == Provider.amap
                                    ? '高德'
                                    : '百度',
                              ),
                              const Icon(Icons.expand_more, size: 18),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (selected case final point?)
          Material(
            color: colors.surface,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 10, 12, 10),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '取消选点',
                    onPressed: () => setState(() => selected = null),
                    icon: const Icon(Icons.close),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.start ? '地图起点' : point.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 17,
                          ),
                        ),
                        Text(
                          '${point.lng.toStringAsFixed(5)}, ${point.lat.toStringAsFixed(5)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => widget.onPick(point, false),
                    icon: const Icon(Icons.directions),
                    label: Text(widget.start ? '从这里出发' : '选为终点'),
                  ),
                ],
              ),
            ),
          )
        else
          Material(
            color: colors.surface,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: tracking ? '回到我的位置' : '实时定位',
                    onPressed: _locate,
                    icon: Icon(
                      tracking && following
                          ? Icons.gps_fixed
                          : Icons.my_location_outlined,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          current == null
                              ? overview
                                    ? '路线与地点'
                                    : widget.start
                                    ? '长按地图选起点'
                                    : '长按地图选目的地'
                              : '定位精度约 ${current!.gps.accuracy.ceil()} 米',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          notice ??
                              (tracking
                                  ? following
                                        ? '跟随位置'
                                        : '已暂停跟随'
                                  : '${widget.profile.source.label} · ${widget.profile.source.crs}'),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (tracking)
                    IconButton(
                      tooltip: '停止定位',
                      onPressed: _stop,
                      icon: const Icon(Icons.stop_circle_outlined),
                    ),
                  if (widget.start && current != null)
                    TextButton(
                      onPressed: () => widget.onPick(current!.place, true),
                      child: const Text('从这里出发'),
                    ),
                  if (overview)
                    TextButton(
                      onPressed: widget.onSearch,
                      child: const Text('返回详情'),
                    ),
                  if (!overview &&
                      !widget.start &&
                      widget.profile.enabled.contains('plan'))
                    FilledButton.icon(
                      onPressed: widget.onSearch,
                      icon: const Icon(Icons.directions),
                      label: const Text('路线'),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A separate dialog bounds GPS access to the duration of an explicit request.
class OriginDialog extends StatefulWidget {
  const OriginDialog({super.key, required this.device, required this.service});
  final DeviceLocation device;
  final WebService service;
  @override
  State<OriginDialog> createState() => _OriginDialogState();
}

class _OriginDialogState extends State<OriginDialog>
    with WidgetsBindingObserver {
  late final feed = LivePosition(widget.device, widget.service);
  String? label;
  bool settings = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (feed.running &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused)) {
      feed.stop();
      setState(() => label = '定位已暂停，请重试');
    }
  }

  void _start() {
    setState(() {
      label = '正在获取当前位置…';
      settings = false;
    });
    feed.start(
      onFix: (fix) {
        feed.stop();
        if (ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context, fix.place);
        }
      },
      onWeak: (reason) => setState(() => label = reason),
      onFailure: (error) => setState(() {
        settings = error is LocationFailure;
        label = error.toString();
      }),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    feed.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('从我的位置出发'),
    content: Text(
      label ?? locationExplanation(widget.service.source, once: true),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      if (settings)
        TextButton(
          onPressed: () async {
            try {
              await widget.device.openSettings();
            } catch (_) {
              if (context.mounted) message(context, '请从系统设置开启精确定位');
            }
          },
          child: const Text('系统设置'),
        ),
      if (!feed.running)
        FilledButton(
          onPressed: _start,
          child: Text(label == null ? '同意并定位' : '重试'),
        ),
    ],
  );
}
