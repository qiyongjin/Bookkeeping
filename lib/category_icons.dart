import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'ledger.dart';
import 'theme.dart';

// Phosphor Duotone · assets/categories/LICENSE
const categoryIcons = {
  'fork-knife': (CategoryTone.orange, '餐饮 食品 饮食 吃饭 美食 餐费 外卖'),
  'car': (CategoryTone.blue, '交通 行车 通勤 用车 出行 汽车'),
  'shopping-bag': (CategoryTone.rose, '购物 采购 网购 百货'),
  'house': (CategoryTone.teal, '居家 家庭 住房 家居 家用'),
  'game-controller': (CategoryTone.violet, '娱乐 游戏 玩乐 休闲'),
  'briefcase': (CategoryTone.green, '工资 薪水 月薪 薪资'),
  'medal': (CategoryTone.amber, '奖金 年终奖 绩效'),
  'chart-line-up': (CategoryTone.green, '理财 投资 基金 股票 股息 利息 分红'),
  'envelope-simple': (CategoryTone.red, '红包 压岁钱'),
  'squares-four': (CategoryTone.slate, '其他 杂费 杂项'),
  'bread': (CategoryTone.amber, '早餐 早饭 早茶 面包'),
  'bowl-food': (CategoryTone.orange, '午餐 午饭 中餐 工作餐'),
  'cooking-pot': (CategoryTone.red, '晚餐 晚饭 火锅 夜宵'),
  'coffee': (CategoryTone.brown, '咖啡 下午茶 星巴克 瑞幸'),
  'train': (CategoryTone.blue, '地铁 轨道 轻轨'),
  'bus': (CategoryTone.teal, '公交 巴士 大巴'),
  'taxi': (CategoryTone.amber, '打车 出租车 网约车 滴滴'),
  'broom': (CategoryTone.teal, '日用品 日常用品 生活用品 清洁 家政'),
  't-shirt': (CategoryTone.violet, '衣物 服装 衣服 服饰 鞋包 穿搭'),
  'key': (CategoryTone.teal, '房租 租房 租金'),
  'drop': (CategoryTone.blue, '水电 水费 电费 燃气'),
  'buildings': (CategoryTone.slate, '物业 维修 物管'),
  'music-notes': (CategoryTone.violet, '音乐 演唱会'),
  'film-slate': (CategoryTone.rose, '电影 影视 影院'),
  'money': (CategoryTone.green, '基本工资 底薪'),
  'laptop': (CategoryTone.blue, '兼职收入 兼职 副业 外快'),
  'hand-coins': (CategoryTone.teal, '补贴 津贴 补助'),
  'package': (CategoryTone.orange, '快递费 快递 物流 运费 邮寄'),
  'cherries': (CategoryTone.rose, '水果 生鲜'),
  'cookie': (CategoryTone.amber, '零食 点心 甜品 蛋糕'),
  'tea-bag': (CategoryTone.teal, '奶茶 饮料 饮品 茶饮'),
  'shopping-cart': (CategoryTone.green, '超市 买菜 菜市'),
  'gas-pump': (CategoryTone.orange, '加油 油费 充电'),
  'bicycle': (CategoryTone.teal, '骑行 单车 自行车'),
  'airplane': (CategoryTone.blue, '旅行 旅游 机票 航班 出差'),
  'train-regional': (CategoryTone.blue, '高铁 火车 动车'),
  'bed': (CategoryTone.violet, '住宿 酒店 民宿'),
  'first-aid-kit': (CategoryTone.red, '医疗 医院 看病 药品 买药 健康 门诊'),
  'shield-check': (CategoryTone.blue, '保险 社保'),
  'book-open': (CategoryTone.blue, '教育 学习 培训 书籍 读书 学费'),
  'barbell': (CategoryTone.teal, '健身 运动 瑜伽 跑步'),
  'paw-print': (CategoryTone.brown, '宠物 猫粮 狗粮 养猫 养狗'),
  'baby': (CategoryTone.rose, '育儿 宝宝 母婴 孩子'),
  'gift': (CategoryTone.rose, '送礼 礼物 人情 礼金 请客'),
  'heart': (CategoryTone.red, '爱心 公益 捐款 恋爱'),
  'device-mobile': (CategoryTone.blue, '手机 话费 通讯 通信 流量 宽带'),
  'flower-lotus': (CategoryTone.rose, '美容 美妆 护肤 理发 化妆'),
  'credit-card': (CategoryTone.violet, '信用卡 还款 银行卡'),
  'wallet': (CategoryTone.green, '钱包 现金 零钱'),
  'piggy-bank': (CategoryTone.rose, '储蓄 存款 存钱'),
  'bank': (CategoryTone.slate, '银行 房贷 贷款'),
  'receipt': (CategoryTone.blue, '报销 手续费 税费'),
  'arrows-left-right': (CategoryTone.blue, '转账'),
  'coins': (CategoryTone.amber, '余额 借贷 借出 借入 收款 代付'),
  'camera': (CategoryTone.violet, '数码 摄影 相机'),
  'beer-stein': (CategoryTone.amber, '烟酒 啤酒 酒水'),
  'tree-evergreen': (CategoryTone.green, '绿植 花草 园艺'),
};

const _legacy = {
  'coffee': 'coffee',
  'truck': 'car',
  'shoppingbag': 'shopping-bag',
  'home': 'house',
  'music': 'music-notes',
  'briefcase': 'briefcase',
  'gift': 'gift',
  'creditcard': 'credit-card',
  'heart': 'heart',
  'layers': 'squares-four',
};

bool validCategoryIcon(Object? id) =>
    _legacy.containsKey(id) ||
    (id is String &&
        id.startsWith('ph:') &&
        categoryIcons.containsKey(id.substring(3)));

final _keywords = {
  for (final item in categoryIcons.entries)
    for (final word in item.value.$2.split(' ')) word: item.key,
};

String? _match(String name) {
  if (name.isEmpty) return null;
  if (_keywords.containsKey(name)) return _keywords[name];
  String? best;
  for (final word in _keywords.keys) {
    if (word.length > (best?.length ?? 0) && name.contains(word)) best = word;
  }
  return _keywords[best];
}

String suggestCategoryIcon(String name, {String? fallback}) =>
    _match(name.trim()) ?? fallback ?? 'squares-four';

String categoryKey(RowData row) {
  final id = row['icon'];
  if (id is String && id.startsWith('ph:') && validCategoryIcon(id)) {
    return id.substring(3);
  }
  final parent = row['parent'] as String? ?? '';
  final child = row['child'] as String? ?? '';
  // 旧版默认分类共用父图标，自建分类默认咖啡杯。
  final preset = defaults.any(
    (d) =>
        d.$1 == parent && d.$2 == id && (child.isEmpty || d.$3.contains(child)),
  );
  if (!preset &&
      id != 'coffee' &&
      _legacy.containsKey(id) &&
      (row['flow'] ?? '收支') == '收支') {
    return _legacy[id]!;
  }
  return _match(child) ?? _match(parent) ?? _legacy[id] ?? 'squares-four';
}

Widget categoryBadge(
  String key, {
  double size = 42,
  bool plain = false,
  bool selected = false,
}) {
  final color = categoryIcons[key]!.$1.color;
  final side = plain ? size : size * .61;
  final icon = SvgPicture.asset(
    'assets/categories/$key-duotone.svg',
    width: side,
    height: side,
    excludeFromSemantics: true,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  );
  if (plain) return icon;
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Color.alphaBlend(color.withValues(alpha: .11), LedgerColors.paper),
      borderRadius: BorderRadius.circular(size * .36),
      border: selected ? Border.all(color: LedgerColors.blue, width: 2) : null,
    ),
    child: icon,
  );
}
