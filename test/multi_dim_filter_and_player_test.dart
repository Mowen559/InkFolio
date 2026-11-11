import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/filter_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔多级分类 @@ 规范与高级筛选解析器测试', () {
    test('标准三级多维分类 @@ 语法解析', () {
      const rawNames = '类型&电影&电视剧@@地区&全部&内地&欧美@@年份&全部&2024&2023';
      const rawUrls = '&movie&tv@@&all&mainland&us@@&all&2024&2023';

      final dims = FilterDimension.parseHikerDimensions(rawNames, rawUrls);
      expect(dims.length, 3);

      // 第一维度：类型
      expect(dims[0].key, 'dim_0');
      expect(dims[0].options.length, 3);
      expect(dims[0].options[0].label, '类型');
      expect(dims[0].options[0].value, '');
      expect(dims[0].options[1].label, '电影');
      expect(dims[0].options[1].value, 'movie');
      expect(dims[0].options[2].label, '电视剧');
      expect(dims[0].options[2].value, 'tv');

      // 第二维度：地区
      expect(dims[1].key, 'dim_1');
      expect(dims[1].options.length, 4);
      expect(dims[1].options[0].label, '地区');
      expect(dims[1].options[1].label, '全部');
      expect(dims[1].options[1].value, 'all');
      expect(dims[1].options[2].label, '内地');
      expect(dims[1].options[2].value, 'mainland');
      expect(dims[1].options[3].label, '欧美');
      expect(dims[1].options[3].value, 'us');

      // 第三维度：年份
      expect(dims[2].key, 'dim_2');
      expect(dims[2].options.length, 4);
      expect(dims[2].options[1].label, '全部');
      expect(dims[2].options[1].value, 'all');
      expect(dims[2].options[2].label, '2024');
      expect(dims[2].options[2].value, '2024');
    });

    test('单维度分类（无 @@）解析回退与空安全', () {
      const singleNames = '热播&电影&剧集';
      const singleUrls = 'hot&movie&tv';

      final dims = FilterDimension.parseHikerDimensions(singleNames, singleUrls);
      expect(dims.length, 1);
      expect(dims[0].options.length, 3);
      expect(dims[0].options[0].label, '热播');
      expect(dims[0].options[0].value, 'hot');

      // 空入参防御
      expect(FilterDimension.parseHikerDimensions(null, null), isEmpty);
      expect(FilterDimension.parseHikerDimensions('', ''), isEmpty);
      expect(FilterDimension.parseHikerDimensions('   ', '   '), isEmpty);
    });

    test('多维度组合参数拼接验证 (规范 6.3 fyclass 拼接)', () {
      final dims = FilterDimension.parseHikerDimensions(
        '电影&电视剧@@内地&欧美@@2024&2023',
        'movie&tv@@mainland&us@@2024&2023',
      );

      final Map<String, String> selected = {
        'dim_0': 'movie',
        'dim_1': 'mainland',
        'dim_2': '2024',
      };

      final combined = dims.map((d) => selected[d.key] ?? '').join('*');
      expect(combined, 'movie*mainland*2024');
    });
  });
}
