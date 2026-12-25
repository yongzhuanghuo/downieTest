import 'dart:convert';
import 'dart:io';

import 'package:downie_test/core/sites/site_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late SiteCatalogData catalog;

  setUpAll(() {
    final raw = File('assets/site_catalog.json').readAsStringSync();
    catalog = SiteCatalogData.fromJson(
      Map<String, dynamic>.from(jsonDecode(raw) as Map),
    );
  });

  test('contains the full Downie 4 supported sites list', () {
    expect(catalog.total, 774);
    expect(catalog.sites.length, 774);
    expect(catalog.sites.where((s) => s.adult).length, 90);
    expect(
      catalog.sites.any((s) => s.name == '10 play' && s.host == '10play.com.au'),
      isTrue,
    );
    expect(
      catalog.sites.any((s) => s.name == 'YouTube' && s.host == 'youtube.com'),
      isTrue,
    );
    expect(catalog.sites.last.name, 'Česká Televize');
  });

  test('filters by query and adult visibility', () {
    expect(catalog.filter('').length, 684);
    expect(catalog.filter('', showAdult: true).length, 774);
    expect(
      catalog.filter('youtube').map((s) => s.name),
      contains('YouTube'),
    );
    expect(catalog.filter('4tube', showAdult: true), isNotEmpty);
    expect(catalog.filter('4tube'), isEmpty);
  });

  test('matches URLs to the most specific site host', () {
    final youtube = catalog.findForUrl(
      'https://www.youtube.com/watch?v=abc',
    );
    expect(youtube?.name, 'YouTube');
    expect(youtube?.host, 'youtube.com');

    final bbc = catalog.findForUrl('https://www.bbc.co.uk/iplayer/episode/1');
    expect(bbc?.host, 'bbc.co.uk');
    expect(catalog.findForUrl('https://example.invalid/video'), isNull);
  });
}
