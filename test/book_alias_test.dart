import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/book_alias.dart';

void main() {
  test('norm turns punctuation into spaces', () {
    expect(BookAlias.norm('后院炸了？姐姐！'), '后院炸了 姐姐');
    expect(BookAlias.norm('a，b。c'), 'a b c');
  });

  test('queryOf takes the first segment of a punctuated long title', () {
    expect(BookAlias.queryOf('后院炸了？姐姐和丈母娘说不住'), '后院炸了');
    expect(BookAlias.queryOf('后院炸了'), '后院炸了');
    expect(BookAlias.queryOf(''), '');
  });

  test('matchesNames matches any alias segment', () {
    const names = ['后院炸了？姐姐和丈母娘说不住', '后院炸了？姐姐', '他她她她她她她她她，都有点癫！'];
    expect(BookAlias.matchesNames(names, '后院炸了'), isTrue);
    expect(BookAlias.matchesNames(names, '姐姐'), isTrue);
    expect(BookAlias.matchesNames(names, '完全无关'), isFalse);
    expect(BookAlias.matchesNames(names, ''), isFalse);
  });
}
