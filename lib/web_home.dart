import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'core.dart' show distanceLabel, minutes;
import 'design.dart';
import 'device_location.dart';
import 'live_guide.dart';
import 'live_position.dart';
import 'map_browser.dart';
import 'personalization.dart';
import 'web_service.dart';

/// Changing credentials replaces the entire in-memory workspace.
class WebHome extends StatelessWidget {
  const WebHome({
    super.key,
    required this.profile,
    required this.onSettings,
    required this.onServices,
    this.service,
    this.media,
    this.device = const DeviceLocation(),
  });

  final Profile profile;
  final VoidCallback onSettings;
  final VoidCallback onServices;
  final WebService? service;
  final MediaPrefs? media;
  final DeviceLocation device;

  @override
  Widget build(BuildContext context) =>
      _Workspace(key: ObjectKey(profile), home: this);
}

class _Workspace extends StatefulWidget {
  const _Workspace({super.key, required this.home});
  final WebHome home;

  @override
  State<_Workspace> createState() => _WorkspaceState();
}

enum _Field { origin, destination }

class _WorkspaceState extends State<_Workspace> {
  final _city = TextEditingController();
  final _query = TextEditingController();
  final _lng = TextEditingController();
  final _lat = TextEditingController();
  final _scroll = ScrollController();
  final _requests = RequestSequence();
  late final _service = widget.home.service ?? WebService(widget.home.profile);
  Profile get profile => widget.home.profile;
  bool get _canSearch => profile.enabled.contains('search');
  bool get _canMap => profile.enabled.contains('map');
  bool get _canPlan => profile.enabled.contains('plan');
  late bool _manual = !_canSearch;
  late bool _browse = _canMap;
  bool _fromGps = false, _opening = false;
  _Field? _field = _Field.destination;
  List<WebPlace>? _places;
  WebPlace? _from, _to;
  List<WebRoute> _routes = [];
  int _selected = 0;
  int _zoom = 15;
  WebRoute? get _route => _routes.isEmpty ? null : _routes[_selected];
  bool get _hasLine => (_route?.points.length ?? 0) > 1;
  ui.Image? _image;
  String? _loading, _error;
  VoidCallback? _retry;

  @override
  void dispose() {
    _stop();
    for (final controller in [_city, _query, _lng, _lat, _scroll]) {
      controller.dispose();
    }
    _image?.dispose();
    super.dispose();
  }

  void _stop() {
    _requests.invalidate();
    _service.cancel();
    _loading = _error = null;
    _retry = null;
  }

  void _top() {
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  // Transport enforces the eight-second timeout. Cancelling also invalidates
  // callbacks already decoding an image or waiting in the event queue.
  Future<void> _request<T>(
    String label,
    Future<T> Function() send,
    void Function(T) accept,
    VoidCallback retry,
  ) async {
    _stop();
    final request = _requests.begin();
    setState(() => _loading = label);
    try {
      if (_service.source != profile.source) {
        throw const ServiceError('mismatch');
      }
      final result = await send();
      if (!mounted || !_requests.current(request)) {
        if (result is ui.Image) result.dispose();
        return;
      }
      setState(() => _loading = null);
      accept(result);
    } catch (error) {
      if (!mounted || !_requests.current(request)) return;
      setState(() {
        _loading = null;
        _error = error is ServiceError ? error.toString() : '服务返回的数据无法显示';
        _retry = retry;
      });
    }
  }

  void _changeQuery([String? value]) {
    if (_places == null && _error == null && _loading == null) return;
    setState(() {
      _stop();
      _places = null;
    });
  }

  void _search() {
    _top();
    final city = _city.text.trim();
    final query = _query.text.trim();
    if (city.isEmpty || query.isEmpty) {
      setState(() => _error = '请填写城市和地点关键词');
      return;
    }
    _places = null;
    _request('正在搜索地点', () => _service.search(city, query), (places) {
      if (places.any((place) => place.source != profile.source)) {
        throw const ServiceError('mismatch');
      }
      setState(() => _places = places);
    }, _search);
  }

  void _coordinate() {
    final lng = double.tryParse(_lng.text.trim());
    final lat = double.tryParse(_lat.text.trim());
    if (lng == null ||
        lat == null ||
        !lng.isFinite ||
        !lat.isFinite ||
        lng.abs() > 180 ||
        lat.abs() > 90) {
      setState(() => _error = '请输入有效坐标，经度在 ±180 以内，纬度在 ±90 以内');
      return;
    }
    final name = _field == _Field.origin ? '自选起点' : '自选终点';
    _choose(WebPlace(profile.source, name, '', lng, lat));
  }

  void _edit(_Field? field) {
    _top();
    setState(() {
      _stop();
      _field = field;
      _browse = false;
      _places = null;
      _query.clear();
      _lng.clear();
      _lat.clear();
    });
  }

  void _back() {
    if (_browse) {
      _setBrowser(false);
    } else if (_field != null && _to != null) {
      _edit(null);
    } else {
      _discardMap();
      _from = _to = null;
      _routes = [];
      _edit(_Field.destination);
      _browse = _canMap;
    }
  }

  void _setBrowser(bool visible) {
    _top();
    setState(() {
      _stop();
      _browse = visible;
    });
  }

  Future<void> _useGps() async {
    if (_opening) return;
    _opening = true;
    _top();
    setState(_stop);
    final result = await showDialog<WebPlace>(
      context: context,
      builder: (_) => OriginDialog(
        device: widget.home.device,
        service: widget.home.service ?? WebService(profile),
      ),
    );
    _opening = false;
    if (mounted && result != null) _choose(result, gps: true);
  }

  Future<void> _navigate() async {
    final route = _route;
    final target = _to;
    final media = widget.home.media;
    if (_opening ||
        route == null ||
        target == null ||
        !route.navigable ||
        !_canMap ||
        media == null) {
      return;
    }
    _opening = true;
    try {
      if (!await confirm(
            context,
            '开始前台导航？',
            '${_fromGps ? '起点变化时将从当前位置重新规划。' : '已手选起点，开始后将从手机当前位置重新规划。'}\n\n'
                '${locationExplanation(profile.source)}偏航时会向同一平台重新算路。\n\n'
                '实验性路线引导，可能误判路口和立交。请以现场交通标志为准，勿在驾驶时操作手机。切后台或锁屏会暂停。'
                '${media.voiceAvailable ? '' : '当前无可用中文语音，仅有图文引导。'}',
            '同意并开始',
          ) ||
          !mounted) {
        return;
      }
      await pushPage<void>(
        context,
        LiveGuide(
          profile: profile,
          route: route,
          destination: target,
          media: media,
          manualStart: !_fromGps,
          device: widget.home.device,
          service: widget.home.service,
        ),
      );
    } finally {
      _opening = false;
    }
  }

  void _choose(WebPlace place, {bool gps = false}) {
    if (place.source != profile.source) {
      message(context, '地点来源不符，请重新选择');
      return;
    }
    final origin = _field == _Field.origin;
    if (origin && place.lng == _to!.lng && place.lat == _to!.lat) {
      setState(() => _error = '起点和终点相同，请更换地点');
      return;
    }
    _edit(null);
    _discardMap();
    _routes = [];
    _zoom = 15;
    if (origin) {
      _fromGps = gps;
      _from = place;
      _plan();
    } else {
      _from = null;
      _to = place;
      _loadMap();
    }
  }

  void _plan() {
    _request('正在规划驾车路线', () => _service.plan(_from!, _to!), (routes) {
      if (routes.isEmpty) throw const ServiceError('empty');
      if (routes.any((route) => route.source != profile.source)) {
        throw const ServiceError('mismatch');
      }
      setState(() {
        _routes = routes.take(3).toList();
        _selected = 0;
      });
      _loadMap();
    }, _plan);
  }

  void _discardMap() {
    _image?.dispose();
    _image = null;
  }

  void _loadMap() {
    if (!_canMap) return;
    _discardMap();
    _request(
      '正在加载静态地图',
      () async {
        final bytes = await _service.map(_to!, route: _route, zoom: _zoom);
        // Keep the provider image out of the shared ImageCache. Preserve all
        // attribution and copyright marks by displaying the complete frame.
        final codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: 660,
          allowUpscaling: false,
        );
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      },
      (image) => setState(() => _image = image),
      _loadMap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final canBack = _to != null || _canMap && !_browse;
    return PopScope(
      canPop: !canBack,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && canBack) _back();
      },
      child: Scaffold(
        appBar: _browse
            ? null
            : AppBar(
                automaticallyImplyLeading: false,
                leading: canBack
                    ? BackButton(onPressed: _back)
                    : const Padding(
                        padding: EdgeInsets.all(11),
                        child: ClipRRect(
                          borderRadius: BorderRadius.all(Radius.circular(10)),
                          child: CustomPaint(painter: BrandIcon()),
                        ),
                      ),
                title: TextButton(
                  onPressed: widget.home.onServices,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          profile.source.label,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 17,
                          ),
                        ),
                      ),
                      const Icon(Icons.expand_more),
                    ],
                  ),
                ),
                actions: [
                  IconButton(
                    onPressed: widget.home.onSettings,
                    tooltip: '设置',
                    icon: const Icon(Icons.settings_outlined),
                  ),
                ],
              ),
        body: SafeArea(
          child: _browse
              ? MapBrowser(
                  profile: profile,
                  device: widget.home.device,
                  service: widget.home.service,
                  onSearch: () => _setBrowser(false),
                  onPick: (p, gps) => _choose(p, gps: gps),
                  onBack: () => _setBrowser(false),
                  onSettings: widget.home.onSettings,
                  onServices: widget.home.onServices,
                  initial: _to ?? _service.sample,
                  destination: _to,
                  start: _field == _Field.origin,
                  route: _field == null ? _route : null,
                )
              : ListView(
                  controller: _scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                  children: [
                    if (_field != null) ..._editor() else ..._details(),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _status() => Semantics(
    liveRegion: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loading case final label?) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          Row(
            children: [
              Expanded(child: Text(label)),
              TextButton(
                onPressed: () => setState(_stop),
                child: const Text('取消'),
              ),
            ],
          ),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: 12),
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          if (_retry != null)
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: () => setState(_stop),
                  child: const Text('取消'),
                ),
                TextButton.icon(
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('重试'),
                ),
              ],
            ),
        ],
      ],
    ),
  );

  Iterable<Widget> _editor() sync* {
    final start = _field == _Field.origin;
    final colors = Theme.of(context).colorScheme;
    yield Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            start ? '从哪里出发？' : '想去哪里？',
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            start
                ? '前往 ${_to!.name}'
                : '查询将直接发送至${profile.source.label}，可能消耗平台额度。',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
    if (start || _canMap) {
      yield Wrap(
        children: [
          if (start)
            TextButton.icon(
              onPressed: _useGps,
              icon: const Icon(Icons.my_location),
              label: const Text('从我的位置出发'),
            ),
          if (_canMap)
            TextButton.icon(
              onPressed: () => _setBrowser(true),
              icon: const Icon(Icons.map_outlined),
              label: const Text('地图选点'),
            ),
        ],
      );
    }
    yield Panel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_manual) ...[
            Text(
              '仅输入 ${profile.source.crs} 坐标',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            for (final (label, controller) in [('经度', _lng), ('纬度', _lat)]) ...[
              TextField(
                controller: controller,
                onChanged: _changeQuery,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: InputDecoration(labelText: label),
              ),
              const SizedBox(height: 12),
            ],
            FilledButton(
              onPressed: _coordinate,
              child: Text(start ? '用作起点' : '用作终点'),
            ),
          ] else ...[
            TextField(
              controller: _city,
              enableSuggestions: false,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              onChanged: _changeQuery,
              decoration: const InputDecoration(
                labelText: '城市',
                prefixIcon: Icon(Icons.location_city_rounded),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _query,
              enableSuggestions: false,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              onChanged: _changeQuery,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                labelText: start ? '输入起点' : '搜地点或地址',
                prefixIcon: const Icon(Icons.search),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _loading == null ? _search : null,
              child: const Text('搜索'),
            ),
          ],
          if (_canSearch && (_canMap || _canPlan))
            TextButton(
              onPressed: () {
                _changeQuery();
                setState(() => _manual = !_manual);
              },
              child: Text(_manual ? '按名称搜索' : '手动输入坐标'),
            ),
          _status(),
        ],
      ),
    );
    if (_places case final results?) {
      yield SectionTitle(
        results.isEmpty ? '没有找到地点，试试其他城市或关键词' : '选择${start ? '起点' : '目的地'}',
      );
      for (final place in results) {
        yield ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(
            place.name,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            place.address.isEmpty ? _coordinates(place) : place.address,
          ),
          leading: Icon(Icons.place_outlined, color: colors.primary),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _choose(place),
        );
      }
    } else {
      yield const SectionTitle('当前服务');
      yield Text(
        [
          if (_canMap) '静态地图',
          if (_canSearch) '地点搜索',
          if (_canPlan) '驾车规划',
        ].join(' · '),
      );
      yield const SizedBox(height: 6);
      yield Text(
        '仅在主动定位或导航时申请位置权限。',
        style: TextStyle(color: colors.onSurfaceVariant),
      );
    }
  }

  String _coordinates(WebPlace p) =>
      '${p.source.crs}\n经度 ${p.lng.toStringAsFixed(6)}\n纬度 ${p.lat.toStringAsFixed(6)}';

  Widget _location(WebPlace place, _Field field) {
    final start = field == _Field.origin;
    return ListTile(
      title: Text(
        place.name,
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      subtitle: Text(
        [
          if (place.address.isNotEmpty) place.address,
          _coordinates(place),
        ].join('\n'),
      ),
      leading: Icon(
        start ? Icons.trip_origin : Icons.place,
        color: start ? pine : const Color(0xffd8493e),
      ),
      trailing: IconButton(
        onPressed: () => _edit(field),
        tooltip: start ? '修改起点' : '修改终点',
        icon: const Icon(Icons.edit_outlined),
      ),
      contentPadding: const EdgeInsets.only(left: 14, right: 4),
      onTap: () => _edit(field),
    );
  }

  Iterable<Widget> _details() sync* {
    if (_canMap && _loading == null) {
      yield Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => _setBrowser(true),
          icon: const Icon(Icons.open_in_full),
          label: const Text('查看大图'),
        ),
      );
    }
    yield Panel(
      child: Column(
        children: [
          if (_from case final from?) ...[
            _location(from, _Field.origin),
            const Divider(height: 1, indent: 52),
          ],
          _location(_to!, _Field.destination),
        ],
      ),
    );
    yield _status();
    if (_canMap && _loading == null && _error == null) {
      if (_image case final image?) {
        yield const SizedBox(height: 16);
        yield Semantics(
          image: true,
          label: '${profile.source.label} · ${_hasLine ? '路线全览' : '终点位置'}',
          child: AspectRatio(
            aspectRatio: 660 / 380,
            child: RawImage(image: image, fit: BoxFit.contain),
          ),
        );
        yield Row(
          children: [
            Expanded(
              child: Text(
                _hasLine
                    ? '路线全览 · 路径已简化'
                    : _route == null
                    ? '静态地图'
                    : '路径缺失，仅显示终点',
              ),
            ),
            if (!_hasLine)
              for (final delta in [-1, 1])
                IconButton(
                  tooltip: delta == 1 ? '放大' : '缩小',
                  onPressed: _zoom + delta < 4 || _zoom + delta > 17
                      ? null
                      : () {
                          _zoom += delta;
                          _loadMap();
                        },
                  icon: Icon(delta == 1 ? Icons.add : Icons.remove),
                ),
          ],
        );
      } else if (_from == null || _routes.isNotEmpty) {
        yield TextButton(onPressed: _loadMap, child: const Text('加载地图'));
      }
    }
    yield const SizedBox(height: 12);
    if (_from == null) {
      if (_canPlan) {
        yield FilledButton.icon(
          onPressed: () {
            _edit(_Field.origin);
            _useGps();
          },
          icon: const Icon(Icons.my_location_rounded),
          label: const Text('从我的位置出发'),
        );
      }
      yield TextButton.icon(
        onPressed: _canPlan ? () => _edit(_Field.origin) : null,
        icon: const Icon(Icons.directions),
        label: const Text('去这里'),
      );
      if (!_canPlan) yield const Text('当前服务未启用驾车规划，可在地图服务中检查权限。');
    } else if (_routes.isEmpty && _loading == null) {
      yield FilledButton(onPressed: _plan, child: const Text('重新规划'));
    } else if (_routes.isNotEmpty) {
      for (final (index, route) in _routes.indexed) {
        yield _routeCard(index, route);
      }
      yield const SizedBox(height: 8);
      yield FilledButton.icon(
        onPressed: _canMap && _route!.navigable && widget.home.media != null
            ? _navigate
            : null,
        icon: const Icon(Icons.navigation),
        label: const Text('开始导航'),
      );
      yield Center(
        child: Text(
          !_canMap
              ? '导航需先启用地图服务。'
              : !_route!.navigable
              ? '缺少连续的路线或分步指引，仅可预览。'
              : _fromGps
              ? '需要精确定位，锁屏或切后台将暂停。'
              : '手选路线供预览，导航将从实时位置重新规划。',
          textAlign: TextAlign.center,
        ),
      );
      yield const SectionTitle('分步指引');
      if (_route!.steps.isEmpty) yield const Text('平台未返回分步指引');
      for (final (i, step) in _route!.steps.indexed) {
        yield ListTile(
          leading: CircleAvatar(
            radius: 15,
            child: Text('${i + 1}', style: const TextStyle(fontSize: 12)),
          ),
          title: Text(step),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        );
      }
    }
  }

  Widget _routeCard(int index, WebRoute route) {
    final colors = Theme.of(context).colorScheme;
    final selected = _selected == index;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        radius: 16,
        color: selected ? colors.primaryContainer : colors.surface,
        child: ListTile(
          selected: selected,
          title: Text(
            '方案 ${index + 1}   ·   ${minutes(route.seconds)}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            [
              distanceLabel(route.meters),
              if (route.tolls != null) '过路费 ${route.tolls} 元',
            ].join('   '),
          ),
          trailing: Icon(selected ? Icons.check_circle : Icons.circle_outlined),
          onTap: () {
            if (selected) return;
            setState(() => _selected = index);
            _loadMap();
          },
        ),
      ),
    );
  }
}
