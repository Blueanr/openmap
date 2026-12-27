import 'package:flutter/material.dart';

import 'city.dart';
import 'core.dart';
import 'design.dart';

const myPlace = Place(
  '我的位置',
  '云杉大道与南山路交叉口',
  kHome,
  Icons.my_location_rounded,
  pine,
);

class PlaceSearch extends StatefulWidget {
  const PlaceSearch({super.key, this.start = false});
  final bool start;
  @override
  State<PlaceSearch> createState() => _PlaceSearchState();
}

class _PlaceSearchState extends State<PlaceSearch> {
  final query = TextEditingController();
  String term = '';
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = places.where((p) => '${p.name}${p.address}'.contains(term));
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.start ? '修改起点' : '在澜城搜索'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'pick'),
            child: const Text('地图选点'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Panel(
                radius: 16,
                child: TextField(
                  controller: query,
                  keyboardType: TextInputType.text,
                  autofocus: true,
                  onChanged: (s) => setState(() => term = s.trim()),
                  decoration: InputDecoration(
                    hintText: '搜地点或地址',
                    filled: false,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: term.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空',
                            icon: const Icon(Icons.cancel_outlined),
                            onPressed: () {
                              query.clear();
                              setState(() => term = '');
                            },
                          ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  if (term.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, bottom: 12),
                      child: Text(
                        widget.start ? '选择出发位置' : '模拟导航 · 探索虚构地点',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (matches.isEmpty)
                    Center(
                      child: Column(
                        children: [
                          const SizedBox(height: 34),
                          const Icon(Icons.travel_explore, size: 44),
                          const SizedBox(height: 14),
                          const Text('澜城中未找到地点，换个关键词试试'),
                          TextButton(
                            onPressed: () => Navigator.pop(context, 'pick'),
                            child: const Text('在地图上选点'),
                          ),
                        ],
                      ),
                    ),
                  for (final place in [
                    if (widget.start && term.isEmpty) myPlace,
                    ...matches,
                  ])
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      leading: CircleAvatar(
                        backgroundColor: place.color.withValues(alpha: .13),
                        child: Icon(place.icon, color: place.color),
                      ),
                      title: Text(
                        place.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(place.address),
                      trailing: place == myPlace
                          ? null
                          : Text(
                              distanceLabel(
                                ((place.point - kHome).distance * 8600 / 600)
                                    .round(),
                              ),
                              style: const TextStyle(fontSize: 13),
                            ),
                      onTap: () => Navigator.pop(context, place),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
