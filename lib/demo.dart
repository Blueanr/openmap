import 'dart:async';

import 'package:flutter/material.dart';

import 'city_map.dart';
import 'city.dart';
import 'core.dart';
import 'design.dart';
import 'preferences.dart';
import 'search.dart';
import 'guidance.dart';

class Demo extends StatefulWidget {
  const Demo({
    super.key,
    required this.prefs,
    required this.onServices,
    required this.onSettings,
  });
  final Preferences prefs;
  final VoidCallback onServices, onSettings;
  @override
  State<Demo> createState() => _DemoState();
}

class _DemoState extends State<Demo> with WidgetsBindingObserver {
  final camera = CityMapController();
  Place start = myPlace;
  Place? end;
  List<DriveRoute> routes = [];
  int selected = 0;
  Journey? trip;
  Timer? clock, retry;
  bool get welcome => !widget.prefs.started;
  bool get preview => routes.isNotEmpty && trip == null;
  bool get running => trip != null;
  bool get arrived => trip?.phase == Phase.arrived;
  bool following = false, dialog = false;
  bool? pickingStart;
  int audioId = 0, tripId = 0;
  int pace = 4;
  bool get canPop => trip == null && end == null && pickingStart == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (welcome) camera.overview();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    clock?.cancel();
    retry?.cancel();
    if (running) {
      audioId++;
      unawaited(widget.prefs.media.stop());
    }
    camera.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || !running) return;
    if (trip!.phase == Phase.guiding || trip!.phase == Phase.rerouting) {
      send(ActionId.pause);
    } else {
      audioId++;
      unawaited(widget.prefs.media.stop());
    }
  }

  Future<void> search({bool origin = false}) async {
    final result = await pushPage<Object>(context, PlaceSearch(start: origin));
    if (!mounted || running || result == null) return;
    if (result is Place) {
      choose(result, origin: origin);
    } else if (result == 'pick') {
      setState(() => pickingStart = origin);
    }
  }

  void choose(Place p, {bool? origin}) {
    if (running || welcome) return;
    final asStart = origin ?? pickingStart ?? false;
    if (asStart && end?.point == p.point) {
      message(context, '起点与目的地相同，请重新选择');
      return;
    }
    setState(() {
      pickingStart = null;
      routes = [];
      if (asStart) {
        start = p;
      } else {
        end = p;
      }
    });
    if (asStart) {
      plan();
    } else {
      camera.center(p.point);
    }
  }

  void plan() {
    final result = DriveRoute.plan(start.point, end!.point);
    if (result.isEmpty) {
      message(context, '起点与目的地相同，请修改地点');
      return;
    }
    setState(() {
      routes = result;
      selected = 0;
    });
    camera.overview();
  }

  Future<void> depart() async {
    if (running || dialog) return;
    dialog = true;
    final manual = start != myPlace;
    final ok = await confirm(
      context,
      '开始模拟导航？',
      '${manual ? '将从手选起点模拟出发，不使用真实位置。\n' : ''}全程使用虚构道路，仅在前台演示，请勿用于实际驾驶。\n\n${widget.prefs.media.voiceAvailable ? '使用本机中文语音，模拟行程将加速播放。' : '本机离线中文语音不可用，当前仅有图文引导。'}',
      '开始模拟',
    );
    dialog = false;
    if (!ok || !mounted || running) return;
    final first = Journey.start(++tripId, routes[selected]);
    camera.center(first.position);
    setState(() {
      following = true;
      pace = 4;
      trip = first;
    });
    unawaited(audio(first, 'start'));
    clock = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!dialog && trip?.phase == Phase.guiding) send(ActionId.tick);
    });
  }

  Future<void> audio(Journey snapshot, [String? event]) async {
    final id = ++audioId;
    final media = widget.prefs.media;
    if (snapshot.cancel) await media.stop();
    if (!mounted ||
        audioId != id ||
        snapshot.speech == null ||
        snapshot.muted) {
      return;
    }
    if (event != null && media.hasClip(event)) {
      await media.playClip(event);
    } else {
      await media.speak(snapshot.speech!);
    }
  }

  void send(ActionId action, {bool fail = false}) {
    final prev = trip;
    if (prev == null || arrived) return;
    final next = prev.send(action, seconds: prev.distance <= 350 ? 1 : pace);
    setState(() => trip = next);
    if (next.cancel || next.speech != null) {
      unawaited(audio(next, arrived ? 'arrive' : null));
    }
    if (next.phase != Phase.rerouting) retry?.cancel();
    if (next.phase == Phase.rerouting && prev.phase != Phase.rerouting) {
      retry = Timer(const Duration(seconds: 2), () {
        if (mounted &&
            trip?.trip == next.trip &&
            trip?.revision == next.revision &&
            trip?.phase == Phase.rerouting) {
          send(fail ? ActionId.offline : ActionId.success);
        }
      });
    }
    if (arrived) {
      clock?.cancel();
      following = false;
      camera.overview();
    }
  }

  void clear() {
    if (running) {
      clock?.cancel();
      retry?.cancel();
      if (!arrived) send(ActionId.end);
      audioId++;
      unawaited(widget.prefs.media.stop());
    }
    setState(() {
      end = null;
      trip = null;
      routes = [];
      start = myPlace;
      pickingStart = null;
      following = false;
    });
    camera.center(kHome);
  }

  Future<void> back() async {
    if (dialog) return;
    if (pickingStart != null) {
      setState(() => pickingStart = null);
      return;
    }
    if (running && !arrived) {
      dialog = true;
      final exit = await confirm(
        context,
        '结束导航？',
        '将停止模拟行程和播报，不播放到达语。',
        '确认结束',
      );
      dialog = false;
      if (!exit || !mounted) return;
    } else if (preview) {
      setState(() => routes = []);
      camera.center(end!.point);
      return;
    }
    clear();
  }

  Future<void> scenario() async {
    if (dialog) return;
    dialog = true;
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 0, 20, 12),
              child: Text(
                '模拟导航 · 行程事件',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ),
            for (final option in [
              ('reroute', Icons.alt_route, '模拟偏航'),
              ('failure', Icons.cloud_off, '偏航后断网'),
              ('weak', Icons.gps_off, '定位信号弱'),
              ('offline', Icons.wifi_off, '网络不可用'),
              ('pause', Icons.pause_circle_outline, '暂停模拟'),
              ('pace', Icons.speed, '切换到 ${pace == 4 ? '5' : '20'} 倍速'),
            ])
              ListTile(
                leading: Icon(option.$2),
                title: Text(option.$3),
                onTap: () => Navigator.pop(context, option.$1),
              ),
          ],
        ),
      ),
    );
    dialog = false;
    if (!mounted || result == null || trip?.phase != Phase.guiding) return;
    if (result == 'pace') {
      setState(() => pace = pace == 4 ? 1 : 4);
      return;
    }
    if (result == 'failure') {
      send(ActionId.reroute, fail: true);
      return;
    }
    send(ActionId.values.byName(result));
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final compact = screen.height < 660 || screen.width < 350;
    final bottom = welcome
        ? 280.0
        : running
        ? (arrived ? 174.0 : 145.0)
        : preview
        ? 204.0
        : end == null
        ? 139.0
        : 154.0;
    final top = running && !arrived
        ? 167.0
        : preview
        ? 157.0
        : 126.0;
    final visible = EdgeInsets.fromLTRB(
      6,
      safe.top + top,
      6,
      safe.bottom + bottom,
    );
    final active = trip;
    final pick = pickingStart != null;
    final geo = welcome
        ? const [
            [kHome, Offset(500, 600), Offset(800, 600)],
          ]
        : running
        ? [active!.route.points]
        : routes.map((r) => r.points).toList();
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) back();
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              ignoring: welcome,
              child: CityMap(
                controller: camera,
                routes: geo,
                selected: running ? 0 : selected,
                destination: welcome ? places.first.point : end?.point,
                origin: running ? null : start.point,
                position: active?.position ?? kHome,
                heading: active?.heading ?? 0,
                marker: running || welcome
                    ? widget.prefs.media.marker(active?.heading ?? 0)
                    : const _Location(),
                following: following,
                insets: visible,
                onPlace: (p) {
                  if (!preview || pick) choose(p);
                },
                onLongPress: (p) => choose(
                  Place('地图选点', '澜城 · 自定义地点', p, Icons.pin_drop, pine),
                ),
                onPan: () {
                  if (following) setState(() => following = false);
                },
                onRoute: (n) {
                  if (preview) setState(() => selected = n);
                },
              ),
            ),
            SafeArea(
              minimum: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Stack(
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (welcome)
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: Panel(
                              padding: EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              child: Brand(),
                            ),
                          )
                        else if (running && !arrived)
                          ListenableBuilder(
                            listenable: widget.prefs.media,
                            builder: (_, _) => Guidance(
                              trip: active!,
                              voice: widget.prefs.media.voiceAvailable,
                              onRetry: () => send(ActionId.resume),
                            ),
                          )
                        else if (pick)
                          Panel(
                            child: ListTile(
                              leading: IconButton(
                                tooltip: '返回',
                                onPressed: back,
                                icon: const Icon(Icons.arrow_back),
                              ),
                              title: Text(
                                '长按地图选择${pickingStart! ? '起点' : '目的地'}',
                              ),
                            ),
                          )
                        else if (preview)
                          _endpoints()
                        else if (!arrived)
                          _toolbar(),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Panel(
                              radius: 18,
                              color: deep,
                              child: InkWell(
                                onTap: welcome
                                    ? null
                                    : running
                                    ? (trip?.phase == Phase.guiding
                                          ? scenario
                                          : null)
                                    : widget.onServices,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 13,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.explore_outlined,
                                        color: mint,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        running && !arrived && following
                                            ? '模拟导航  ·  ${active!.distance <= 350 ? 5 : pace * 5}×'
                                            : '模拟导航',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      if (!welcome &&
                                          (!running ||
                                              active?.phase == Phase.guiding))
                                        const Icon(
                                          Icons.expand_more,
                                          color: Colors.white,
                                          size: 18,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (running && !following && !arrived)
                              Flexible(
                                child: Panel(
                                  radius: 16,
                                  child: TextButton.icon(
                                    onPressed: () {
                                      camera.center(active!.position);
                                      setState(() => following = true);
                                    },
                                    icon: const Icon(
                                      Icons.navigation,
                                      size: 18,
                                    ),
                                    label: const FittedBox(child: Text('回到跟随')),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!welcome && !running && !pick) ...[
                          Align(
                            alignment: Alignment.centerRight,
                            child: Panel(
                              radius: 18,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!compact && !preview) ...[
                                    IconButton(
                                      tooltip: '放大',
                                      onPressed: () => camera.zoom(1.5),
                                      icon: const Icon(Icons.add),
                                    ),
                                    IconButton(
                                      tooltip: '缩小',
                                      onPressed: () => camera.zoom(1 / 1.5),
                                      icon: const Icon(Icons.remove),
                                    ),
                                  ],
                                  IconButton(
                                    tooltip: preview ? '路线全览' : '回到模拟位置',
                                    onPressed: preview
                                        ? camera.overview
                                        : () => camera.center(kHome),
                                    icon: Icon(
                                      preview
                                          ? Icons.fit_screen
                                          : Icons.my_location,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (welcome)
                          _welcome()
                        else if (arrived)
                          _arrival()
                        else if (running)
                          NavBar(
                            trip: active!,
                            onExit: back,
                            onOverview: () {
                              setState(() => following = false);
                              camera.overview();
                            },
                            onMute: () => send(
                              active.muted ? ActionId.unmute : ActionId.mute,
                            ),
                          )
                        else if (pick)
                          FilledButton.tonal(
                            onPressed: back,
                            child: const Text('取消选点'),
                          )
                        else if (preview)
                          _routePanel()
                        else if (end != null)
                          _placePanel()
                        else
                          _discover(),
                      ],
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

  Widget _welcome() => Panel(
    radius: 28,
    padding: const EdgeInsets.all(22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '去哪里，由你选',
          style: TextStyle(
            fontSize: 27,
            letterSpacing: -.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          Preferences.allowWeb
              ? '用自己的高德 Key 或百度 AK 看地图、定位和导航，也可以在澜城体验模拟行程。'
              : '在虚构的澜城体验模拟导航，无需联网或定位。',
          style: TextStyle(
            height: 1.5,
            fontSize: 15,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: Preferences.allowWeb
              ? widget.onServices
              : () => widget.prefs.select(null),
          icon: const Icon(
            Preferences.allowWeb ? Icons.add_rounded : Icons.navigation_rounded,
          ),
          label: const Text(Preferences.allowWeb ? '添加地图服务' : '先体验'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: Preferences.allowWeb
              ? () => widget.prefs.select(null)
              : widget.onServices,
          icon: const Icon(
            Preferences.allowWeb ? Icons.navigation_rounded : Icons.add_rounded,
          ),
          label: const Text(Preferences.allowWeb ? '先体验' : '添加地图服务'),
        ),
      ],
    ),
  );

  Widget _toolbar() => Panel(
    radius: 21,
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
    child: Row(
      children: [
        TextButton(
          onPressed: () => message(context, '模拟导航仅提供虚构城市澜城，可在地图服务中切换来源'),
          child: const Text(
            '澜城',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        Container(width: 1, height: 20, color: Theme.of(context).dividerColor),
        Expanded(
          child: InkWell(
            onTap: search,
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    const Icon(Icons.search_rounded, size: 22),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '搜地点或地址',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: '设置',
          onPressed: widget.onSettings,
          icon: const Icon(Icons.tune_rounded),
        ),
      ],
    ),
  );

  Widget _discover() => Panel(
    padding: const EdgeInsets.fromLTRB(16, 14, 0, 13),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              '探索澜城',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            Flexible(
              flex: 3,
              child: Text(
                '长按地图可选点',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 16),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 49,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: places.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final place = places[index];
              return Material(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(15),
                child: InkWell(
                  borderRadius: BorderRadius.circular(15),
                  onTap: () => choose(place),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    child: Row(
                      children: [
                        Icon(place.icon, color: place.color, size: 20),
                        const SizedBox(width: 7),
                        Text(
                          place.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _placePanel() => Panel(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
            backgroundColor: end!.color.withValues(alpha: .14),
            child: Icon(end!.icon, color: end!.color),
          ),
          title: Text(
            end!.name,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          subtitle: Text(end!.address),
          trailing: IconButton(
            tooltip: '取消选点',
            onPressed: clear,
            icon: const Icon(Icons.close),
          ),
        ),
        const SizedBox(height: 6),
        FilledButton.icon(
          onPressed: plan,
          icon: const Icon(Icons.directions),
          label: const Text('去这里'),
        ),
      ],
    ),
  );

  Widget _endpoints() => Panel(
    child: Row(
      children: [
        IconButton(
          tooltip: '返回地点',
          onPressed: back,
          icon: const Icon(Icons.arrow_back),
        ),
        Expanded(
          child: Column(
            children: [
              for (final isStart in [true, false])
                InkWell(
                  onTap: () => search(origin: isStart),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 11,
                          color: isStart
                              ? const Color(0xff00a580)
                              : const Color(0xffe85b48),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            isStart ? start.name : end!.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const Icon(Icons.edit_outlined, size: 17),
                        const SizedBox(width: 16),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _routePanel() => Panel(
    padding: const EdgeInsets.all(13),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final (i, r) in routes.indexed) ...[
              if (i != 0) const SizedBox(width: 7),
              Expanded(
                child: Material(
                  borderRadius: BorderRadius.circular(15),
                  color: selected == i
                      ? Theme.of(context).colorScheme.primaryContainer
                      : Theme.of(context).colorScheme.surfaceContainerLow,
                  child: InkWell(
                    onTap: () => setState(() => selected = i),
                    borderRadius: BorderRadius.circular(15),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 11,
                        horizontal: 5,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          width: 1.6,
                          color: selected == i
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                        ),
                      ),
                      child: Column(
                        children: [
                          FittedBox(
                            child: Text(
                              r.name,
                              style: TextStyle(
                                color: selected == i
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          FittedBox(
                            child: Text(
                              minutes(r.seconds),
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          FittedBox(
                            child: Text(
                              distanceLabel(r.meters),
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: depart,
          icon: const Icon(Icons.navigation),
          label: const Text('开始导航'),
        ),
      ],
    ),
  );

  Widget _arrival() => Panel(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              Icons.check_circle_rounded,
              size: 32,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 10),
            const Text(
              '已到达目的地',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(end!.name),
        ),
        FilledButton(onPressed: clear, child: const Text('返回地图')),
      ],
    ),
  );
}

class _Location extends StatelessWidget {
  const _Location();
  @override
  Widget build(BuildContext context) => Container(
    width: 46,
    height: 46,
    alignment: Alignment.center,
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      color: Color(0x332d7ef1),
    ),
    child: Container(
      width: 23,
      height: 23,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xff267cf7),
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: const [BoxShadow(color: Color(0x35063568), blurRadius: 5)],
      ),
    ),
  );
}
