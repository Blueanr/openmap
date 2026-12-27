import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'design.dart';
import 'preferences.dart';
import 'personalization.dart';
import 'web_service.dart';

const guide = 'https://github.com/Blueanr/openmap/blob/main/docs/web-keys.md';
const _version = '0.4.0';
const functions = {'locate': '坐标转换', 'search': '地点搜索', 'plan': '驾车路线'};
const _features = {'map': '矢量地图', ...functions};
const _vectorNotice =
    '矢量地图使用 OpenStreetMap（OSM）数据。启用后，手机向 OpenFreeMap 请求当前视口的地图瓦片和字形。'
    '这些请求会透露浏览区域，不包含高德或百度密钥。';
const _locationNotice = '普通定位仅在前台进行。后台导航需每次出发时单独同意，锁屏或切到后台后仍会使用位置，直到本次导航结束。';

extension on Provider {
  String get keyName => this == Provider.amap ? 'Web 服务 Key' : '服务端 AK';
}

class SettingsPage extends StatelessWidget {
  const SettingsPage(this.prefs, {super.key});
  final Preferences prefs;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: prefs,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 48),
        children: [
          Panel(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.layers_rounded),
                  title: const Text('地图服务'),
                  subtitle: Text(prefs.current?.source.label ?? '澜城 · 模拟导航'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => pushPage(context, ServicesPage(prefs)),
                ),
                const Divider(indent: 56, height: 1),
                ListTile(
                  leading: const Icon(Icons.navigation_rounded),
                  title: const Text('导航个性化'),
                  subtitle: const Text('车标、离线语音与自录提示'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => pushPage(
                    context,
                    PersonalizationPage(prefs: prefs.media),
                  ),
                ),
              ],
            ),
          ),
          const SectionTitle('外观'),
          Panel(
            child: Column(
              children: [
                for (final entry in {
                  ThemeMode.system: '跟随系统',
                  ThemeMode.light: '浅色',
                  ThemeMode.dark: '深色',
                }.entries)
                  ListTile(
                    title: Text(entry.value),
                    trailing: prefs.theme == entry.key
                        ? Icon(
                            Icons.check_circle,
                            color: Theme.of(context).colorScheme.primary,
                          )
                        : null,
                    onTap: () => prefs.changeTheme(entry.key),
                  ),
              ],
            ),
          ),
          const SectionTitle('隐私与开源'),
          Panel(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('数据与权限'),
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('数据与权限'),
                      content: const SingleChildScrollView(
                        child: Text(
                          '模拟导航使用虚构道路，无需联网和定位。车标与录音仅在本机处理，语音使用设备离线中文音色。\n\n'
                          '$_vectorNotice\n\n'
                          '检测和查询时，手机通过 HTTPS 将密钥、城市、关键词或坐标直接发送给所选平台。开启定位或导航后，手机会持续发送 GPS 坐标进行转换，偏航时重新算路。请求可能消耗配额或产生费用。\n\n'
                          '$_locationNotice\n\n'
                          '应用将密钥存入本机安全存储，不保存搜索记录、路线或轨迹。可在地图服务页删除本机密钥并撤回同意。要作废密钥，请前往对应平台控制台。',
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('知道了'),
                        ),
                      ],
                    ),
                  ),
                ),
                ListTile(
                  title: const Text('查看源代码'),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () =>
                      openLink(context, 'https://github.com/Blueanr/openmap'),
                ),
                ListTile(
                  title: const Text('开源许可'),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: '择途',
                    applicationVersion: _version,
                  ),
                ),
                ListTile(
                  title: Text(
                    '清除本机数据',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  onTap: () async {
                    if (!await confirm(
                      context,
                      '清除本机数据？',
                      '将删除车标、录音、偏好与已保存的密钥，并撤回同意。如需作废密钥，请在平台控制台撤销。',
                      '清除',
                    )) {
                      return;
                    }
                    try {
                      await prefs.reset();
                      if (context.mounted) {
                        Navigator.popUntil(context, (r) => r.isFirst);
                      }
                    } catch (_) {
                      if (context.mounted) {
                        message(context, '部分数据未能清除，请解锁设备后重试');
                      }
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Center(child: Text('择途  $_version   ·   Apache-2.0')),
        ],
      ),
    ),
  );
}

class ServicesPage extends StatelessWidget {
  const ServicesPage(
    this.prefs, {
    super.key,
    this.createService = WebService.new,
  });
  final Preferences prefs;
  final WebService Function(Profile) createService;

  Future<void> choose(BuildContext context, Profile? next) async {
    if (prefs.started &&
        prefs.current != next &&
        !await confirm(
          context,
          '切换地图服务？',
          '会清空当前搜索结果、选点和路线，保留车标与语音偏好。',
          '切换',
        )) {
      return;
    }
    await prefs.select(next);
    if (context.mounted) Navigator.popUntil(context, (r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: prefs,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('地图服务')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 48),
        children: [
          const SectionTitle('本机服务'),
          Panel(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: const Icon(Icons.explore_rounded),
              title: const Text('澜城 · 模拟导航'),
              subtitle: const Text('无需密钥、网络和定位'),
              trailing: Icon(
                prefs.current == null && prefs.started
                    ? Icons.check_circle
                    : Icons.chevron_right,
              ),
              onTap: () => choose(context, null),
            ),
          ),
          const SectionTitle('添加地图服务'),
          if (Preferences.allowWeb)
            const Text(
              '使用自己的密钥直连高德或百度。OpenFreeMap 提供矢量地图。导航需要精确定位、坐标转换和完整的驾车路线。',
            )
          else
            const Text('当前为独立演示包，未启用 Web 服务。'),
          if (prefs.legacyRemoved)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('旧版配置已移除，请重新填写所选平台的密钥。'),
            ),
          if (prefs.storageError) const Text('无法读取安全存储，请解锁后重新打开应用。'),
          for (final source in Provider.values) ...[
            const SizedBox(height: 12),
            _provider(context, source, prefs.profiles[source]),
          ],
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: () => openLink(context, guide),
            icon: const Icon(Icons.menu_book_outlined),
            label: const Text('密钥申请与使用指南'),
          ),
          const SectionTitle('当前安装包'),
          const _Identity(),
        ],
      ),
    ),
  );

  Widget _provider(BuildContext context, Provider source, Profile? profile) {
    final active = profile != null && prefs.current == profile;
    final pending = prefs.needsVectorConsent(source);
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          ListTile(
            title: Text(
              source.label,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              profile == null
                  ? '${source.keyName} · ${source.crs}'
                  : '${source.keyName} ${profile.maskedKey}\n${pending ? '矢量地图待重新确认' : profile.enabled.map((key) => _features[key]).join('、')}',
            ),
            trailing: active
                ? Icon(
                    Icons.check_circle,
                    color: Theme.of(context).colorScheme.primary,
                  )
                : const Icon(Icons.chevron_right),
            onTap: () => profile != null && !pending
                ? choose(context, profile)
                : configure(context, source),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              TextButton(
                onPressed: () => openLink(context, source.console),
                child: const Text('申请密钥'),
              ),
              TextButton(
                onPressed: () => openLink(context, source.pricing),
                child: const Text('费用与配额'),
              ),
              if (Preferences.allowWeb)
                TextButton(
                  onPressed: () => configure(context, source),
                  child: Text(
                    profile == null
                        ? '添加'
                        : pending
                        ? '重新确认'
                        : '编辑与重检',
                  ),
                ),
              if (profile != null)
                IconButton(
                  tooltip: '删除密钥并撤回同意',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (!await confirm(
                      context,
                      '删除${source.label}密钥？',
                      '将撤回同意，从本机移除 ${profile.maskedKey} 并清空该服务的路线。平台上的密钥仍然有效，可在控制台撤销。',
                      '删除',
                    )) {
                      return;
                    }
                    try {
                      await prefs.remove(source);
                    } catch (_) {
                      if (context.mounted) message(context, '未能删除，请解锁设备后重试');
                    }
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  void configure(BuildContext context, Provider source) {
    if (!Preferences.allowWeb) {
      openLink(context, guide);
      return;
    }
    pushPage(context, _ConnectPage(prefs, source, createService));
  }
}

class _Identity extends StatefulWidget {
  const _Identity();
  @override
  State<_Identity> createState() => _IdentityState();
}

class _IdentityState extends State<_Identity> {
  late final Future<Map<String, String>?> identity = const MethodChannel(
    'openmap/media',
  ).invokeMapMethod<String, String>('identity');
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: identity,
    builder: (context, snapshot) {
      final data = snapshot.data;
      return Panel(
        child: Column(
          children: [
            for (final item in {
              '应用标识': data?['id'] ?? 'com.blueanr.openmap',
              if (data?['sha1'] != null) '签名 SHA-1': data!['sha1']!,
            }.entries)
              ListTile(
                title: Text(item.key),
                subtitle: Text(item.value),
                trailing: IconButton(
                  tooltip: '复制${item.key}',
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: item.value));
                    message(context, '已复制${item.key}');
                  },
                ),
              ),
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text('开发包与发行包签名可能不同。申请 Web 服务密钥无需使用移动端签名。'),
            ),
          ],
        ),
      );
    },
  );
}

class _ConnectPage extends StatefulWidget {
  const _ConnectPage(this.prefs, this.source, this.createService);
  final Preferences prefs;
  final Provider source;
  final WebService Function(Profile) createService;
  @override
  State<_ConnectPage> createState() => _ConnectState();
}

class _ConnectState extends State<_ConnectPage> {
  // Keep saved credentials out of the text field and its undo history.
  final keyInput = TextEditingController();
  Profile? get saved => widget.prefs.profiles[widget.source];
  bool get rechecking => saved != null && keyInput.text.isEmpty;
  bool consent = false, busy = false;
  WebService? api;
  final results = <String, String>{};
  Profile? tested;
  @override
  void dispose() {
    api?.cancel();
    keyInput.dispose();
    super.dispose();
  }

  void clear() {
    setState(() {
      results.clear();
      tested = null;
    });
  }

  Future<void> test() async {
    if (!consent || busy) return;
    FocusScope.of(context).unfocus();
    final apiKey = rechecking ? saved!.apiKey : keyInput.text.trim();
    if (!Profile.validKey(apiKey)) {
      message(context, '请检查${widget.source.keyName}，仅支持 8–128 位字母、数字、下划线和连字符');
      return;
    }
    final client = widget.createService(Profile(widget.source, apiKey, {}));
    setState(() {
      busy = true;
      tested = null;
      results.clear();
      api = client;
    });
    final good = <String>{};
    await Future.wait(
      functions.keys.map((key) async {
        String hint;
        try {
          await client.probe(key);
          good.add(key);
          hint = '可用';
        } catch (e) {
          hint = e is ServiceError ? e.toString() : '无法验证，请检查服务返回值';
        }
        if (mounted && api == client) setState(() => results[key] = hint);
      }),
    );
    if (!mounted || api != client) return;
    final usable = capabilities(
      installed: functions.keys,
      licensed: good,
      verified: good,
      permitted: functions.keys,
    );
    setState(() {
      busy = false;
      api = null;
      if (usable.isNotEmpty) {
        tested = Profile(widget.source, apiKey, {'map', ...usable});
      }
    });
  }

  Future<void> save() async {
    if (!consent || busy || tested == null) return;
    final next = tested!;
    if (widget.prefs.started &&
        !await confirm(
          context,
          '启用${widget.source.label}？',
          '将保存密钥 ${next.maskedKey} 和本次检测通过的功能，清空现有搜索、选点和路线，保留车标与语音偏好。',
          '确认启用',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    try {
      await widget.prefs.save(next, vectorConsent: consent);
      if (mounted) Navigator.popUntil(context, (r) => r.isFirst);
    } catch (_) {
      if (mounted) {
        setState(() => busy = false);
        message(context, '安全存储写入失败，请解锁设备后重试');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.source.label)),
    body: ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 48),
      children: [
        Text(
          '填写${widget.source.keyName}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text('仅限本人申请和使用。请勿输入 SK、安全密钥、签名私钥或管理密码。'),
        Wrap(
          children: [
            TextButton.icon(
              onPressed: () => openLink(context, widget.source.console),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('申请密钥'),
            ),
            TextButton(
              onPressed: () => openLink(context, widget.source.pricing),
              child: const Text('费用与配额'),
            ),
          ],
        ),
        Panel(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (saved case final current?) ...[
                if (widget.prefs.needsVectorConsent(widget.source))
                  const Text('已保留旧版密钥。新增矢量地图数据源，请阅读下方说明，确认后重新检测。'),
                Text('已保存 ${current.maskedKey}，留空可重新检测，填写新密钥可替换。'),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: keyInput,
                enabled: !busy,
                onChanged: (_) => clear(),
                keyboardType: TextInputType.visiblePassword,
                enableIMEPersonalizedLearning: false,
                enableSuggestions: false,
                autocorrect: false,
                autofillHints: null,
                spellCheckConfiguration:
                    const SpellCheckConfiguration.disabled(),
                obscureText: true,
                decoration: InputDecoration(
                  labelText: widget.source.keyName,
                  prefixIcon: const Icon(Icons.key_rounded),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '手机通过 HTTPS 直连${widget.source.label}，发送密钥和查询所需的城市、关键词或坐标。检测使用北京公开样例，不读取设备位置。',
              ),
              const SizedBox(height: 8),
              const Text(_vectorNotice),
              const SizedBox(height: 8),
              const Text(_locationNotice),
              const SizedBox(height: 8),
              const Text(
                '启用后密钥存入本机安全存储。设备被控制时仍可能泄露。切换网络可能改变出口 IP，导致白名单校验失败。需要额外签名的密钥无法使用。',
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: consent,
                title: const Text(
                  '已确认平台授权，同意直连所选平台并使用 OpenFreeMap。检测会调用三个接口，可能消耗配额或产生费用。',
                  style: TextStyle(fontSize: 14),
                ),
                onChanged: busy
                    ? null
                    : (value) {
                        consent = value ?? false;
                        clear();
                      },
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: !consent || busy ? null : test,
                  child: Text(
                    busy
                        ? '处理中…'
                        : rechecking
                        ? '重新检测'
                        : '检测服务',
                  ),
                ),
              ),
              if (busy && tested == null)
                TextButton(
                  onPressed: () {
                    api?.cancel();
                    setState(() {
                      api = null;
                      busy = false;
                      results.clear();
                    });
                  },
                  child: const Text('取消检测'),
                ),
            ],
          ),
        ),
        const SectionTitle('功能检测'),
        if (!busy && results.isNotEmpty && tested == null && saved != null)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text('本次检测未通过，原密钥及功能保持不变。'),
          ),
        Panel(
          child: Column(
            children: [
              const ListTile(
                title: Text('矢量地图'),
                subtitle: Text('启用后由 OpenFreeMap 按需加载，不参与密钥检测。'),
              ),
              for (final item in functions.entries)
                ListTile(
                  title: Text(item.value),
                  subtitle: Text(results[item.key] ?? (busy ? '正在检测' : '待验证')),
                  trailing: results[item.key] == '可用'
                      ? const Icon(Icons.check_circle, color: pine)
                      : null,
                ),
              const ListTile(
                title: Text('实时定位与导航 · 实验功能'),
                subtitle: Text('Web 服务不含导航 SDK。应用根据手机定位和路线详情计算进度，使用本机语音播报。'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (tested != null)
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(
              tested!.enabled.containsAll(functions.keys) ? '启用服务' : '仅启用可用功能',
            ),
          ),
      ],
    ),
  );
}
