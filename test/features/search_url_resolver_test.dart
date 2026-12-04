import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_engine_controller.dart';

void main() {
  group('SearchUrlResolver Specification Tests', () {
    test('1. hiker:// 虚拟协议必须保留原始中文关键词，禁止过早 URL 编码', () {
      final resolved = SearchEngineController.resolveSearchUrl(
        rawSearchUrl: 'hiker://empty##**##fypage',
        fallbackUrl: 'hiker://empty',
        keyword: '沧元图',
        hasSearchFind: true,
        page: 1,
      );

      expect(resolved, equals('hiker://empty##沧元图##1'));
    });

    test('2. 包含 searchFind 脚本的规则必须保留原始中文关键词', () {
      final resolved = SearchEngineController.resolveSearchUrl(
        rawSearchUrl: 'http://example.com/api/search?wd=**&page=fypage',
        fallbackUrl: 'http://example.com',
        keyword: '流浪地球 2',
        hasSearchFind: true,
        page: 2,
      );

      // 有 searchFind JS 脚本处理时，关键词直接保留供脚本传参
      expect(resolved, equals('http://example.com/api/search?wd=流浪地球 2&page=2'));
    });

    test('3. 无 searchFind 脚本的普通 HTTP 爬虫规则执行标准 Uri.encodeComponent 编码', () {
      final resolved = SearchEngineController.resolveSearchUrl(
        rawSearchUrl: 'https://site.com/search.php?keyword=**',
        fallbackUrl: 'https://site.com',
        keyword: '沧元图',
        hasSearchFind: false,
        page: 1,
      );

      expect(resolved, equals('https://site.com/search.php?keyword=%E6%B2%A7%E5%85%83%E5%9B%BE'));
    });

    test('4. 支持 %% 替代占位符并正确替换', () {
      final resolved = SearchEngineController.resolveSearchUrl(
        rawSearchUrl: 'hiker://empty##%%##fypage',
        fallbackUrl: 'hiker://empty',
        keyword: '斗罗大陆',
        hasSearchFind: true,
        page: 1,
      );

      expect(resolved, equals('hiker://empty##斗罗大陆##1'));
    });

    test('5. 当 rawSearchUrl 为空时正确回退到 fallbackUrl 并替换', () {
      final resolved = SearchEngineController.resolveSearchUrl(
        rawSearchUrl: '',
        fallbackUrl: 'hiker://empty##**##fypage',
        keyword: '凡人修仙传',
        hasSearchFind: true,
        page: 3,
      );

      expect(resolved, equals('hiker://empty##凡人修仙传##3'));
    });

    test('6. 支持 fypage@-1@*24@ 偏移步长、[firstPage=...] 与相对路径补全域名', () {
      expect(
        SearchEngineController.resolveSearchUrl(
          rawSearchUrl: 'hiker://empty##https://api.copy4000.com/search?q=**&offset=fypage@-1@*24@',
          fallbackUrl: 'hiker://empty',
          keyword: '一人之下',
          hasSearchFind: true,
          page: 1,
        ),
        equals('hiker://empty##https://api.copy4000.com/search?q=一人之下&offset=0'),
      );
      expect(
        SearchEngineController.resolveSearchUrl(
          rawSearchUrl: 'https://www.dongman.la/manhua/so/**/fypage.html[firstPage=https://www.dongman.la/manhua/so/**]',
          fallbackUrl: 'https://www.dongman.la',
          keyword: '斗罗',
          hasSearchFind: true,
          page: 1,
        ),
        equals('https://www.dongman.la/manhua/so/斗罗'),
      );
      expect(
        SearchEngineController.resolveSearchUrl(
          rawSearchUrl: '/s-**---------fypage.html',
          fallbackUrl: 'hiker://empty##https://dm84.tv/show-1------fypage.html',
          keyword: '斗罗',
          hasSearchFind: true,
          page: 1,
        ),
        equals('https://dm84.tv/s-斗罗---------1.html'),
      );
    });
  });
}
