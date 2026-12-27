import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'design.dart';
import 'preferences.dart';
import 'personalization.dart';
import 'web_service.dart';

const guide = 'https://github.com/Blueanr/openmap/blob/main/server/README.md';
const functions = {'map': '静态地图', 'search': '地点搜索', 'plan': '驾车路线'};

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
                          '模拟导航使用虚构道路，无需联网和定位。车标与录音只在本机处理，语音使用设备离线中文音色。\n\n启用 Web 服务后，检测和查询会将相关城市、关键词或坐标发给你配置的个人服务，并由它调用所选地图平台。请先了解双方的数据处理方式。\n\n本应用不保存搜索记录、路线或轨迹。可在地图服务页删除连接并撤回同意，服务端密钥需在平台控制台撤销。',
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
                    applicationVersion: '0.1.0',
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
                      '将删除车标、录音、偏好与已保存的连接，并撤回同意。服务端凭据须另行撤销。',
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
          const Center(child: Text('择途  0.1.0   ·   Apache-2.0')),
        ],
      ),
    ),
  );
}

class ServicesPage extends StatelessWidget {
  const ServicesPage(this.prefs, {super.key});
  final Preferences prefs;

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
          const Text('使用个人部署的 Web 服务。支持静态图、地点搜索与驾车规划。实时导航、车标替换和语音引导仅在模拟模式可用。'),
          if (!Preferences.allowWeb)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('当前为独立演示包。请在获准后按指南自行构建 Web 服务版。'),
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
            label: const Text('个人服务与构建指南'),
          ),
          const SectionTitle('当前安装包'),
          const _Identity(),
        ],
      ),
    ),
  );

  Widget _provider(BuildContext context, Provider source, Profile? profile) {
    final active = profile != null && prefs.current == profile;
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
                  ? 'Web 服务 · ${source.crs}'
                  : '令牌 ••••${profile.token.substring(profile.token.length - 4)}\n${profile.enabled.map((key) => functions[key]).join('、')}',
            ),
            trailing: active
                ? Icon(
                    Icons.check_circle,
                    color: Theme.of(context).colorScheme.primary,
                  )
                : const Icon(Icons.chevron_right),
            onTap: () => profile != null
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
                  child: Text(profile == null ? '添加' : '编辑'),
                ),
              if (profile != null)
                IconButton(
                  tooltip: '删除连接并撤回同意',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (!await confirm(
                      context,
                      '删除${source.label}连接？',
                      '将撤回同意，移除本机连接令牌并清空该服务的路线。平台密钥请在控制台撤销。',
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
    pushPage(context, _ConnectPage(prefs, source));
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
  const _ConnectPage(this.prefs, this.source);
  final Preferences prefs;
  final Provider source;
  @override
  State<_ConnectPage> createState() => _ConnectState();
}

class _ConnectState extends State<_ConnectPage> {
  late final url = TextEditingController(
    text: widget.prefs.profiles[widget.source]?.url,
  );
  final token = TextEditingController();
  bool consent = false, busy = false;
  WebService? api;
  final results = <String, String>{};
  Profile? tested;
  @override
  void dispose() {
    api?.cancel();
    url.dispose();
    token.dispose();
    super.dispose();
  }

  void clear() {
    setState(() {
      results.clear();
      tested = null;
    });
  }

  Future<void> test() async {
    FocusScope.of(context).unfocus();
    final base = url.text.trim().replaceFirst(RegExp(r'/+$'), '');
    if (!Profile.validUrl(base) ||
        !RegExp(r'^[a-zA-Z0-9_-]{32,128}$').hasMatch(token.text.trim())) {
      message(context, '请输入 HTTPS 服务地址与 32–128 位个人服务令牌');
      return;
    }
    final client = WebService(
      Profile(widget.source, base, token.text.trim(), {}),
    );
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
      if (usable.isNotEmpty) {
        tested = Profile(widget.source, base, client.config.token, usable);
      }
    });
  }

  Future<void> save() async {
    final next = tested!;
    if (widget.prefs.started &&
        !await confirm(
          context,
          '启用${widget.source.label}？',
          '会清空现有搜索、选点和路线，保留车标与语音。此平台原有的本机连接将被替换。',
          '确认启用',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    try {
      await widget.prefs.save(next);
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
    appBar: AppBar(title: Text('连接${widget.source.label}')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 48),
      children: [
        Text(
          widget.source == Provider.amap ? '高德 · Web 服务 Key' : '百度 · 服务端 AK',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text('请在个人服务端配置平台密钥。这里只填写自己的服务地址与连接令牌，请勿输入平台 Key、AK、私钥或管理密码。'),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => openLink(context, guide),
            icon: const Icon(Icons.open_in_new, size: 18),
            label: const Text('查看部署与配置步骤'),
          ),
        ),
        Panel(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              TextField(
                controller: url,
                enabled: !busy,
                onChanged: (_) => clear(),
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '个人服务地址',
                  hintText: 'https://maps.example.com',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: token,
                enabled: !busy,
                onChanged: (_) => clear(),
                enableSuggestions: false,
                autocorrect: false,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '个人服务令牌',
                  hintText: 'OPENMAP_TOKEN',
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: consent,
                title: const Text(
                  '已确认服务归属和平台授权，同意发送样例及后续查询数据。检测会调用三个接口，可能消耗配额。',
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
                  child: Text(busy ? '处理中…' : '检测服务'),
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
        Panel(
          child: Column(
            children: [
              for (final item in functions.entries)
                ListTile(
                  title: Text(item.value),
                  subtitle: Text(results[item.key] ?? (busy ? '正在检测' : '待验证')),
                  trailing: results[item.key] == '可用'
                      ? const Icon(Icons.check_circle, color: pine)
                      : null,
                ),
              const ListTile(
                title: Text('实时导航、车标、语音'),
                subtitle: Text('Web 服务规划版未接入'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (tested != null)
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(tested!.enabled.length == 3 ? '启用服务' : '仅启用可用功能'),
          ),
      ],
    ),
  );
}
