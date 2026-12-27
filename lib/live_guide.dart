import 'dart:async';

import 'package:flutter/material.dart';

import 'core.dart' show arrivalTime, distanceLabel, minutes;
import 'design.dart';
import 'device_location.dart';
import 'live_position.dart';
import 'live_trip.dart';
import 'online_map.dart';
import 'personalization.dart';
import 'web_service.dart';

class LiveGuide extends StatefulWidget {
  const LiveGuide({
    super.key,
    required this.profile,
    required this.route,
    required this.destination,
    required this.device,
    required this.manualStart,
    required this.media,
    this.allowBackground = false,
    this.service,
  });
  final Profile profile;
  final WebRoute route;
  final WebPlace destination;
  final DeviceLocation device;
  final bool manualStart;
  final bool allowBackground;
  final MediaPrefs media;
  final WebService? service;
  @override
  State<LiveGuide> createState() => _LiveGuideState();
}

class _LiveGuideState extends State<LiveGuide> with WidgetsBindingObserver {
  final _map = GlobalKey<OnlineMapState>();
  bool _follow = true, _asking = false;
  late final LiveTrip trip;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    trip = LiveTrip(
      position: LivePosition(
        widget.device,
        widget.service ?? WebService(widget.profile),
      ),
      planner: widget.service ?? WebService(widget.profile),
      route: widget.route,
      manualStart: widget.manualStart,
      allowBackground: widget.allowBackground,
      destination: widget.destination,
      media: widget.media,
    )..start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!trip.backgroundActive) trip.pause();
    } else if (state == AppLifecycleState.resumed && trip.active) {
      unawaited(widget.device.setAwake(true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    trip.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_asking) return;
    _asking = true;
    final stop =
        trip.state == TripState.arrived ||
        trip.state == TripState.ended ||
        await confirm(context, '结束导航？', '将停止实时定位、导航服务和语音播报。', '结束导航');
    if (mounted && stop) Navigator.pop(context);
    _asking = false;
  }

  void _overview() {
    setState(() => _follow = !_follow);
    if (!_follow) {
      _map.currentState?.fitPath(trip.route.geometry);
    } else if (trip.marker case final marker?) {
      _map.currentState?.recenter(marker, zoom: 16);
    }
  }

  IconData _icon(String text) {
    if (text.contains('掉头') || text.contains('调头')) {
      return Icons.u_turn_left_rounded;
    }
    if (text.contains('左前') || text.contains('靠左')) {
      return Icons.turn_slight_left;
    }
    if (text.contains('右前') || text.contains('靠右')) {
      return Icons.turn_slight_right;
    }
    if (text.contains('左')) return Icons.turn_left_rounded;
    if (text.contains('右')) return Icons.turn_right_rounded;
    if (text.startsWith('直行')) return Icons.straight;
    return Icons.route_rounded;
  }

  Widget _banner(double height) {
    final p = trip.progress;
    return Container(
      width: double.infinity,
      color: deep,
      constraints: BoxConstraints(maxHeight: height * .35),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Row(
          children: [
            Icon(
              p == null ? Icons.gps_not_fixed : _icon(p.action),
              size: 54,
              color: mint,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p == null
                        ? '实时导航'
                        : p.action.isEmpty
                        ? '距本路段终点'
                        : '下一步',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  if (p != null)
                    Text(
                      distanceLabel(p.toNext.round()),
                      style: const TextStyle(
                        fontSize: 34,
                        height: 1.12,
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  Text(
                    trip.status,
                    style: const TextStyle(
                      fontSize: 19,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _message() {
    final arrived =
        trip.state == TripState.arrived || trip.state == TripState.ended;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              arrived ? Icons.flag_circle_rounded : Icons.location_off_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 58,
            ),
            const SizedBox(height: 12),
            Text(
              arrived ? trip.status : '导航已暂停',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              arrived ? widget.destination.name : trip.status,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            if (trip.settingsNeeded)
              TextButton(
                onPressed: () async {
                  try {
                    await widget.device.openSettings();
                  } catch (_) {
                    if (mounted) message(context, '请在系统设置中允许精确定位');
                  }
                },
                child: const Text('系统设置'),
              ),
            if (!arrived)
              FilledButton.icon(
                onPressed: () {
                  _follow = true;
                  trip.start();
                },
                icon: const Icon(Icons.my_location),
                label: const Text('重新定位并算路'),
              ),
            TextButton(
              onPressed: _finish,
              child: Text(arrived ? '完成' : '结束导航'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottom(double height) {
    final compact = height < 620;
    final mode = switch (trip.backgroundMode) {
      BackgroundMode.foreground => '仅前台',
      BackgroundMode.waiting => '定位后开启锁屏引导',
      BackgroundMode.requesting => '正在开启锁屏引导',
      BackgroundMode.enabled => '锁屏引导已开启',
      BackgroundMode.denied => '后台权限或通知不可用，仅前台',
    };
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, compact ? 4 : 10, 12, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (trip.progress != null)
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    Text(
                      '剩余 ${minutes(trip.seconds)}',
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w800,
                        fontSize: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${distanceLabel(trip.remaining)}   约 ${arrivalTime(trip.seconds)} 到达',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ListenableBuilder(
              listenable: widget.media,
              builder: (_, _) => Text(
                '${widget.profile.source.label} · $mode  /  ${trip.muted
                    ? '已静音'
                    : widget.media.voiceAvailable
                    ? '本机语音'
                    : '语音不可用，仅图文'}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            ),
            Row(
              children: [
                IconButton(
                  onPressed: trip.toggleMute,
                  tooltip: trip.muted ? '恢复播报' : '静音',
                  icon: Icon(
                    trip.muted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _overview,
                    icon: Icon(
                      _follow ? Icons.route_rounded : Icons.my_location,
                    ),
                    label: Text(_follow ? '全览' : '跟随'),
                  ),
                ),
                TextButton.icon(
                  onPressed: _finish,
                  icon: const Icon(Icons.close_rounded),
                  style: TextButton.styleFrom(foregroundColor: colors.error),
                  label: const Text('结束'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _finish();
    },
    child: Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (_, box) => ListenableBuilder(
            listenable: trip,
            builder: (context, _) {
              if (!trip.active) return _message();
              final point = trip.route.geometry.first;
              final initial = WebPlace(
                trip.route.source,
                '起点',
                '',
                point.first.toDouble(),
                point.last.toDouble(),
              );
              return Column(
                children: [
                  _banner(box.maxHeight),
                  Expanded(
                    child: OnlineMap(
                      key: _map,
                      profile: widget.profile,
                      center: trip.marker ?? initial,
                      follow: _follow,
                      initialZoom: 16,
                      marker: widget.destination,
                      position: trip.marker,
                      path: trip.route.geometry,
                      media: widget.media,
                      bearing:
                          trip.progress?.bearing ?? trip.fix?.gps.bearing ?? 0,
                      onPan: () => setState(() => _follow = false),
                    ),
                  ),
                  _bottom(box.maxHeight),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}
