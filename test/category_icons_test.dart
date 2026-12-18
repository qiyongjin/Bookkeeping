import 'package:bookkeeping/category_icons.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('图标可离线加载', () async {
    for (final key in categoryIcons.keys) {
      final svg = await SvgAssetLoader('assets/categories/$key-duotone.svg')
          .loadBytes(null);
      expect(svg.lengthInBytes, greaterThan(0), reason: key);
    }
  });

  test('默认分类、名称推荐与手选图标', () {
    for (final (parent, icon, children) in defaults) {
      expect(validCategoryIcon(icon), isTrue);
      final keys = {
        for (final child in ['', ...children])
          categoryKey({'parent': parent, 'child': child, 'icon': icon}),
      };
      expect(keys.length, children.length + 1, reason: parent);
    }
    expect(suggestCategoryIcon('每日咖啡'), 'coffee');
    expect(suggestCategoryIcon('兼职收入'), 'laptop');
    expect(suggestCategoryIcon('自定义', fallback: 'car'), 'car');
    expect(categoryKey({'parent': '宠物', 'icon': 'coffee'}), 'paw-print');
    expect(categoryKey({'parent': '咖啡', 'icon': 'ph:tea-bag'}), 'tea-bag');
    expect(categoryKey({'parent': '自定义', 'icon': 'heart'}), 'heart');
    expect(validCategoryIcon('ph:unknown'), isFalse);
  });
}
