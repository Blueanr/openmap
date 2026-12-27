import 'package:flutter/material.dart';

/// Fictional Cartesian coordinates. One block is 100 units, north is up.
const kHome = Offset(500, 900);
const cityBounds = Rect.fromLTWH(0, 0, 1200, 1600);

class Place {
  const Place(this.name, this.address, this.point, this.icon, this.color);

  final String name;
  final String address;
  final Offset point;
  final IconData icon;
  final Color color;
}

const _culture = Color(0xff8062bc);
const _green = Color(0xff259260);
const _food = Color(0xffd46a25);
const _travel = Color(0xff377aca);
const _shop = Color(0xffc65488);
const _care = Color(0xffd74755);

// Ordered by label priority when several places would overlap.
const List<Place> places = [
  Place(
    '湖畔书店',
    '湖滨路 28 号',
    Offset(800, 600),
    Icons.menu_book_rounded,
    _culture,
  ),
  Place('清波公园', '梧桐路 16 号南门', Offset(400, 657), Icons.park_rounded, _green),
  Place('澜城站', '白露路 1 号东广场', Offset(283, 1200), Icons.train_rounded, _travel),
  Place('白鹭咖啡', '花溪路 51 号', Offset(600, 772), Icons.local_cafe_rounded, _food),
  Place(
    '星河广场',
    '南山路 88 号',
    Offset(273, 900),
    Icons.shopping_bag_rounded,
    _shop,
  ),
  Place(
    '市美术馆',
    '松风路 7 号',
    Offset(700, 976),
    Icons.account_balance_rounded,
    _culture,
  ),
  Place(
    '云杉花园',
    '云杉大道 108 号',
    Offset(500, 1060),
    Icons.local_florist_rounded,
    _green,
  ),
  Place(
    '澜城机场',
    '水杉路 2 号 T1 航站楼',
    Offset(100, 300),
    Icons.flight_rounded,
    _travel,
  ),
  Place('滨湖酒店', '桂香路 33 号', Offset(900, 700), Icons.hotel_rounded, _travel),
  Place(
    '市中心医院',
    '桂香路 126 号门诊部',
    Offset(900, 1100),
    Icons.local_hospital_rounded,
    _care,
  ),
  Place('南山森林公园', '远山路 81 号', Offset(700, 1400), Icons.forest_rounded, _green),
  Place('澜城大学', '安宁街 8 号', Offset(600, 200), Icons.school_rounded, _culture),
  Place(
    '晴川码头',
    '长青路 13 号',
    Offset(1100, 500),
    Icons.directions_boat_rounded,
    _travel,
  ),
  Place(
    '澜城剧院',
    '石桥街 27 号',
    Offset(1000, 1300),
    Icons.theater_comedy_rounded,
    _culture,
  ),
  Place('西岸体育场', '桃林街 120 号', Offset(200, 1000), Icons.stadium_rounded, _green),
  Place(
    '东风加油站',
    '东风路 115 号',
    Offset(541, 500),
    Icons.local_gas_station_rounded,
    _travel,
  ),
  Place('桃林小馆', '桃林街 62 号', Offset(200, 600), Icons.restaurant_rounded, _food),
  Place(
    '花溪夜市',
    '花溪路 138 号',
    Offset(600, 1164),
    Icons.ramen_dining_rounded,
    _food,
  ),
  Place(
    '湖畔停车场',
    '栖霞路 17 号地下停车场',
    Offset(800, 500),
    Icons.local_parking_rounded,
    _travel,
  ),
  Place('明月影城', '明月街 36 号', Offset(400, 400), Icons.movie_rounded, _culture),
  Place(
    '听泉茶室',
    '听泉路 12 号',
    Offset(900, 100),
    Icons.emoji_food_beverage_rounded,
    _food,
  ),
  Place(
    '兰亭客运站',
    '兰亭路 155 号',
    Offset(300, 1500),
    Icons.directions_bus_rounded,
    _travel,
  ),
  Place(
    '和平便利店',
    '和平街 29 号',
    Offset(343, 1000),
    Icons.storefront_rounded,
    _shop,
  ),
  Place(
    '长乐地铁站',
    '长乐路 28 号 A 口',
    Offset(265, 800),
    Icons.subway_rounded,
    _travel,
  ),
  Place(
    '春晓面馆',
    '春晓街 60 号',
    Offset(738, 700),
    Icons.ramen_dining_rounded,
    _food,
  ),
];

// Street names match the horizontal and vertical roads of the Rust demo.
const northSouth = [
  '水杉路',
  '桃林街',
  '兰亭路',
  '梧桐路',
  '云杉大道',
  '花溪路',
  '松风路',
  '栖霞路',
  '桂香路',
  '石桥街',
  '长青路',
];
const eastWest = [
  '听泉路',
  '安宁街',
  '晴川路',
  '明月街',
  '东风路',
  '湖滨路',
  '春晓街',
  '长乐路',
  '南山路',
  '和平街',
  '朝阳路',
  '白露路',
  '景明街',
  '远山路',
  '星河街',
];
