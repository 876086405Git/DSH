import 'social_types.dart' show VisitGift;

const _names = {
  VisitGift.tea: [
    ('烘过的糙米茶', 'toasted brown rice tea'),
    ('一壶橘皮红茶', 'black tea with orange peel'),
    ('带两片薄荷的绿茶', 'green tea with two mint leaves'),
    ('陶罐里的麦茶', 'a clay pot of barley tea'),
    ('一杯姜片热茶', 'a cup of sliced ginger tea'),
    ('半瓶温荞麦茶', 'half a flask of warm buckwheat tea'),
    ('用锡罐装的焙茶', 'roasted tea in a little tin'),
    ('一点苹果皮花茶', 'apple peel flower tea'),
  ],
  VisitGift.pebble: [
    ('一颗带白线的灰石子', 'a gray pebble with a white stripe'),
    ('打水漂的小扁石', 'a flat skipping stone'),
    ('屋檐下的青石子', 'a blue-gray stone from under the eaves'),
    ('弯月形的河石', 'a crescent river pebble'),
    ('一对点着黑斑的小卵石', 'a pair of black-flecked pebbles'),
    ('刚从雨沟拾的小圆石', 'a round stone from the rain gutter'),
    ('像纽扣的小棕石', 'a brown button-shaped pebble'),
    ('一颗浅红的溪石', 'a pale red creek pebble'),
  ],
  VisitGift.bookmark: [
    ('夹干的柳叶书签', 'a pressed willow leaf bookmark'),
    ('蓝布条书签', 'a bookmark cut from blue cloth'),
    ('一角旧船票书签', 'a bookmark made from a ferry ticket'),
    ('打了两个结的棉线书签', 'a cotton bookmark with two knots'),
    ('薄竹片书签', 'a thin bamboo bookmark'),
    ('带墨点的纸鱼书签', 'an ink-spotted paper fish bookmark'),
    ('一张折角的花纸书签', 'a folded piece of flowered paper'),
    ('缝着小铜扣的书带', 'a book ribbon with a brass button'),
  ],
  VisitGift.shell: [
    ('透出米粒光的白贝', 'a white shell with a pinprick of light'),
    ('窝着微光的小海螺', 'a little whelk with a glow inside'),
    ('亮着一道细纹的扇贝', 'a scallop with one bright ridge'),
    ('奶蓝色的小夜贝', 'a milky blue night shell'),
    ('一枚半透明的月牙贝', 'a translucent crescent shell'),
    ('壳沿发亮的粉色蛤壳', 'a pink clam shell with a luminous rim'),
    ('一枚像窗灯的黄贝壳', 'a yellow shell lit like a window'),
    ('藏着一点绿光的螺壳', 'a spiral shell with a glimmer of green'),
  ],
  // An empty-handed visitor can still carry home something from the host.
  VisitGift.none: [
    ('半截蓝粉笔', 'half a stick of blue chalk'),
    ('一小束晒干的百里香', 'a sprig of dried thyme'),
    ('卷好的一圈棉线', 'a little coil of cotton thread'),
    ('一粒花豆种子', 'a speckled bean seed'),
    ('一枚陶纽扣', 'a clay button'),
    ('绕线的小木轴', 'a wooden thread spool'),
    ('一片压平的小枫叶', 'a small pressed maple leaf'),
    ('半张带格纹的包糖纸', 'a square of checked candy paper'),
  ],
};

/// Two suggestions for the writer; the final name comes from the visit itself.
List<String> visitGiftIdeas(VisitGift gift, {required bool english}) {
  final names = [..._names[gift]!]..shuffle();
  return [for (final (zh, en) in names.take(2)) english ? en : zh];
}
