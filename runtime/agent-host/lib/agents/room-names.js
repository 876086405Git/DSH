// What a member of a room is called. A member is one session, and an agent may have
// several in one room, so the agent's name does not tell them apart: each gets a name of
// its own when it sits down, which the person and the others know it by from then on.
//
// The names of one room are of one kind, and rooms on a host are of different kinds while
// there are kinds left, so a name also tells which room its bearer is of. No name is in two
// kinds: the kind of a room is read off the names it has.
export const KINDS = [
  { // plants bees make honey of
    zh: ['洋槐', '椴树', '桂花', '荔枝', '龙眼', '枇杷', '柑橘', '薄荷', '丁香', '苜蓿', '红枣', '石楠', '茴香', '紫云', '山茶', '杏子', '雪梨', '茉莉', '柚子', '忍冬', '荞麦', '芝麻', '乌桕', '百里'],
    en: ['Clover', 'Linden', 'Acacia', 'Heather', 'Sage', 'Thyme', 'Aster', 'Borage', 'Sorrel', 'Yarrow', 'Willow', 'Maple', 'Hazel', 'Laurel', 'Basil', 'Fennel', 'Sumac', 'Poppy', 'Daisy', 'Myrtle', 'Tupelo', 'Manuka', 'Tansy', 'Lotus'],
  },
  { // stones
    zh: ['琥珀', '玛瑙', '翡翠', '珊瑚', '青金', '碧玺', '松石', '欧泊', '水晶', '黑曜', '琉璃', '青玉', '墨玉', '紫晶', '月光', '托帕'],
    en: ['Amber', 'Agate', 'Jade', 'Coral', 'Lapis', 'Opal', 'Topaz', 'Garnet', 'Onyx', 'Pearl', 'Ruby', 'Beryl', 'Jasper', 'Quartz', 'Zircon', 'Spinel'],
  },
  { // stars
    zh: ['天狼', '织女', '参宿', '大角', '心宿', '毕宿', '轩辕', '天津', '河鼓', '开阳', '摇光', '天枢', '天璇', '天玑', '玉衡', '北落'],
    en: ['Sirius', 'Vega', 'Altair', 'Rigel', 'Deneb', 'Capella', 'Antares', 'Polaris', 'Mira', 'Spica', 'Castor', 'Pollux', 'Regulus', 'Procyon', 'Arcturus', 'Canopus'],
  },
  { // animals
    zh: ['白鹭', '云雀', '雪鸮', '赤狐', '灰鲸', '水獭', '松鼠', '游隼', '麋鹿', '雨燕', '猞猁', '海豚', '鹈鹕', '岩羊', '金雕', '夜鹭'],
    en: ['Heron', 'Lark', 'Otter', 'Lynx', 'Finch', 'Wren', 'Osprey', 'Marten', 'Ibis', 'Swift', 'Puffin', 'Stoat', 'Kestrel', 'Egret', 'Robin', 'Plover'],
  },
  { // sweets
    zh: ['汤圆', '年糕', '青团', '麻薯', '豆沙', '芋泥', '糯米', '杏仁', '栗子', '山楂', '话梅', '莲子', '桃酥', '米酿', '茶冻', '梅子'],
    en: ['Mochi', 'Scone', 'Miso', 'Nori', 'Udon', 'Pesto', 'Praline', 'Truffle', 'Waffle', 'Bagel', 'Nougat', 'Sorbet', 'Toffee', 'Crumpet', 'Pecan', 'Fudge'],
  },
  { // teas
    zh: ['龙井', '毛尖', '普洱', '白毫', '银针', '寿眉', '滇红', '祁红', '乌龙', '单丛', '水仙', '岩茶', '雀舌', '瓜片', '猴魁', '金骏'],
    en: ['Assam', 'Darjeeling', 'Oolong', 'Sencha', 'Matcha', 'Keemun', 'Ceylon', 'Pekoe', 'Chai', 'Rooibos', 'Jasmine', 'Hojicha', 'Yunnan', 'Gyokuro', 'Bancha', 'Nilgiri'],
  },
  { // the twenty-four terms of the year; winds
    zh: ['立春', '雨水', '惊蛰', '春分', '清明', '谷雨', '立夏', '小满', '芒种', '夏至', '小暑', '大暑', '立秋', '处暑', '白露', '秋分', '寒露', '霜降', '立冬', '小雪', '大雪', '冬至', '小寒', '大寒'],
    en: ['Zephyr', 'Mistral', 'Sirocco', 'Chinook', 'Bora', 'Levant', 'Monsoon', 'Foehn', 'Harmattan', 'Khamsin', 'Ostro', 'Gregale', 'Libeccio', 'Ponente', 'Simoom', 'Etesian'],
  },
  { // colours
    zh: ['月白', '天青', '黛蓝', '胭脂', '藕荷', '竹青', '秋香', '鸦青', '绛紫', '妃色', '缃色', '霁蓝', '松绿', '赭石', '石青', '苍绿'],
    en: ['Indigo', 'Ochre', 'Sienna', 'Umber', 'Azure', 'Cobalt', 'Crimson', 'Saffron', 'Teal', 'Mauve', 'Sepia', 'Russet', 'Celadon', 'Vermilion', 'Cerulean', 'Ivory'],
  },
  { // mountains
    zh: ['昆仑', '太行', '祁连', '秦岭', '天山', '衡山', '泰山', '华山', '嵩山', '峨眉', '武夷', '雁荡', '黄山', '庐山', '长白', '贺兰'],
    en: ['Denali', 'Fuji', 'Etna', 'Olympus', 'Rainier', 'Shasta', 'Elbrus', 'Matterhorn', 'Eiger', 'Logan', 'Whitney', 'Kenya', 'Atlas', 'Hood', 'Sinai', 'Teide'],
  },
  { // rivers and lakes
    zh: ['洞庭', '鄱阳', '太湖', '洱海', '漓江', '湘江', '钱塘', '澜沧', '怒江', '汾河', '渭水', '洛水', '淮河', '赣江', '岷江', '沅江'],
    en: ['Danube', 'Rhine', 'Seine', 'Thames', 'Nile', 'Volga', 'Loire', 'Tiber', 'Ganges', 'Indus', 'Amazon', 'Yukon', 'Shannon', 'Tagus', 'Elbe', 'Rhone'],
  },
  { // instruments
    zh: ['古琴', '琵琶', '箜篌', '竹笛', '洞箫', '编钟', '扬琴', '二胡', '月琴', '阮咸', '唢呐', '古筝', '芦笙', '柳琴', '排箫', '陶埙'],
    en: ['Cello', 'Viola', 'Oboe', 'Harp', 'Lute', 'Fife', 'Piano', 'Banjo', 'Bugle', 'Tuba', 'Flute', 'Organ', 'Sitar', 'Zither', 'Cornet', 'Bassoon'],
  },
  { // skies
    zh: ['朝霞', '晚霞', '薄雾', '微风', '细雨', '初雪', '晴空', '流云', '霜华', '骤雨', '彩虹', '星夜', '月晕', '晨露', '暮云', '清风'],
    en: ['Cirrus', 'Nimbus', 'Stratus', 'Cumulus', 'Aurora', 'Drizzle', 'Tempest', 'Thunder', 'Rainbow', 'Frost', 'Mist', 'Haze', 'Dew', 'Sleet', 'Dawn', 'Dusk'],
  },
  { // the sea
    zh: ['海星', '海马', '水母', '鲸鲨', '蝠鲼', '海葵', '砗磲', '玳瑁', '儒艮', '飞鱼', '鹦螺', '海兔', '旗鱼', '翻车', '电鳐', '章鱼'],
    en: ['Marlin', 'Nautilus', 'Urchin', 'Manta', 'Dugong', 'Squid', 'Kelp', 'Conch', 'Oyster', 'Limpet', 'Krill', 'Tuna', 'Cod', 'Bass', 'Seal', 'Orca'],
  },
  { // spices
    zh: ['肉桂', '八角', '花椒', '豆蔻', '草果', '陈皮', '姜黄', '香茅', '紫苏', '罗勒', '迷迭', '番红', '胡椒', '山奈', '白芷', '甘草'],
    en: ['Cumin', 'Clove', 'Nutmeg', 'Ginger', 'Pepper', 'Paprika', 'Anise', 'Cardamom', 'Turmeric', 'Vanilla', 'Cinnamon', 'Caraway', 'Tarragon', 'Oregano', 'Dill', 'Mace'],
  },
  { // the hours of the day; Greek letters
    zh: ['夜半', '鸡鸣', '平旦', '日出', '子夜', '清晨', '日中', '午后', '傍晚', '日入', '黄昏', '人定', '破晓', '拂晓', '晌午', '薄暮'],
    en: ['Alpha', 'Beta', 'Gamma', 'Delta', 'Epsilon', 'Zeta', 'Eta', 'Theta', 'Iota', 'Kappa', 'Lambda', 'Sigma', 'Omega', 'Omicron', 'Upsilon', 'Rho'],
  },
  { // creatures of myth; gods
    zh: ['白泽', '麒麟', '凤凰', '玄武', '朱雀', '青龙', '白虎', '貔貅', '鲲鹏', '饕餮', '烛龙', '毕方', '重明', '应龙', '狻猊', '獬豸'],
    en: ['Apollo', 'Athena', 'Hermes', 'Artemis', 'Hera', 'Iris', 'Orion', 'Helios', 'Selene', 'Eos', 'Nyx', 'Pan', 'Echo', 'Gaia', 'Hestia', 'Triton'],
  },
  { // trees
    zh: ['银杏', '梧桐', '香樟', '白桦', '水杉', '红枫', '垂柳', '青松', '翠柏', '榕树', '楠木', '黄杨', '合欢', '紫荆', '玉兰', '海棠'],
    en: ['Oak', 'Elm', 'Ash', 'Birch', 'Cedar', 'Alder', 'Aspen', 'Beech', 'Larch', 'Spruce', 'Rowan', 'Cypress', 'Juniper', 'Poplar', 'Hickory', 'Sequoia'],
  },
  { // fruit
    zh: ['杨梅', '樱桃', '石榴', '柿子', '山竹', '芒果', '青提', '蜜桃', '甜橙', '柠檬', '椰子', '菠萝', '蓝莓', '草莓', '木瓜', '葡萄'],
    en: ['Mango', 'Peach', 'Plum', 'Cherry', 'Lemon', 'Lime', 'Fig', 'Guava', 'Papaya', 'Lychee', 'Melon', 'Quince', 'Apricot', 'Kiwi', 'Pomelo', 'Citron'],
  },
  { // old cities
    zh: ['长安', '洛阳', '金陵', '姑苏', '临安', '汴梁', '扬州', '成都', '大理', '敦煌', '楼兰', '凉州', '幽州', '荆州', '襄阳', '岳阳'],
    en: ['Kyoto', 'Vienna', 'Lisbon', 'Prague', 'Florence', 'Venice', 'Oslo', 'Cairo', 'Athens', 'Geneva', 'Havana', 'Seville', 'Bruges', 'Lima', 'Porto', 'Verona'],
  },
  { // coffee
    zh: ['拿铁', '摩卡', '美式', '澳白', '手冲', '冷萃', '浓缩', '瑰夏', '浅烘', '深烘', '水洗', '蓝山', '日晒', '冰滴', '馥白', '短笛'],
    en: ['Latte', 'Mocha', 'Espresso', 'Cortado', 'Macchiato', 'Ristretto', 'Lungo', 'Affogato', 'Doppio', 'Americano', 'Arabica', 'Robusta', 'Geisha', 'Bourbon', 'Typica', 'Kona'],
  },
  { // cloth
    zh: ['云锦', '蜀锦', '宋锦', '缂丝', '香云', '素纱', '绫罗', '棉麻', '亚麻', '羊绒', '丝绒', '雪纺', '织锦', '软缎', '提花', '蜡染'],
    en: ['Linen', 'Silk', 'Velvet', 'Denim', 'Tweed', 'Satin', 'Wool', 'Cotton', 'Cashmere', 'Chiffon', 'Flannel', 'Corduroy', 'Muslin', 'Brocade', 'Damask', 'Taffeta'],
  },
  { // spacecraft
    zh: ['嫦娥', '玉兔', '天宫', '神舟', '天问', '祝融', '北斗', '悟空', '墨子', '羲和', '夸父', '鹊桥', '天舟', '梦天', '问天', '巡天'],
    en: ['Voyager', 'Pioneer', 'Cassini', 'Galileo', 'Hubble', 'Kepler', 'Juno', 'Rosetta', 'Sputnik', 'Vostok', 'Gemini', 'Mercury', 'Viking', 'Mariner', 'Ranger', 'Skylab'],
  },
  { // constellations
    zh: ['猎户', '天琴', '天鹅', '仙后', '仙女', '天蝎', '狮子', '金牛', '双子', '白羊', '天秤', '射手', '摩羯', '水瓶', '双鱼', '巨蟹'],
    en: ['Lyra', 'Cygnus', 'Draco', 'Aquila', 'Hydra', 'Perseus', 'Andromeda', 'Cassiopeia', 'Pegasus', 'Phoenix', 'Lupus', 'Corvus', 'Vela', 'Carina', 'Leo', 'Aries'],
  },
  { // what old poems see; kinds of poem
    zh: ['听雨', '观潮', '望舒', '扶摇', '青冥', '流萤', '飞鸿', '归雁', '孤舟', '残荷', '疏影', '暗香', '落梅', '折柳', '踏歌', '采薇'],
    en: ['Sonnet', 'Haiku', 'Ballad', 'Ode', 'Elegy', 'Lyric', 'Epic', 'Verse', 'Stanza', 'Rhyme', 'Canto', 'Idyll', 'Limerick', 'Villanelle', 'Sestina', 'Couplet'],
  },
  { // parts of a house
    zh: ['飞檐', '斗拱', '回廊', '水榭', '月洞', '花窗', '影壁', '藻井', '雀替', '垂花', '抱厦', '游廊', '照壁', '漏窗', '栏杆', '天井'],
    en: ['Arch', 'Dome', 'Spire', 'Vault', 'Atrium', 'Portico', 'Gable', 'Cornice', 'Pergola', 'Loggia', 'Turret', 'Oriel', 'Belfry', 'Cloister', 'Rotunda', 'Gazebo'],
  },
  { // old tunes; how music is played
    zh: ['流水', '高山', '广陵', '阳春', '白雪', '渔樵', '平沙', '潇湘', '酒狂', '关山', '幽兰', '阳关', '汉宫', '长清', '鸥鹭', '梅花'],
    en: ['Allegro', 'Adagio', 'Andante', 'Presto', 'Largo', 'Vivace', 'Forte', 'Legato', 'Staccato', 'Tempo', 'Rubato', 'Dolce', 'Lento', 'Scherzo', 'Cadenza', 'Sonata'],
  },
];

const any = from => from[Math.floor(Math.random() * from.length)];

/**
 * A name for one more member of the room called `title`, in the language that is written
 * in and of the kind the names `here` are of: one nobody here has, and nobody `around` (the
 * host's other rooms) while there are such. Undefined once the room has had them all: that
 * one goes by its agent's name.
 */
export function seatName(title, here, around = new Set()) {
  const kinds = KINDS.map(kind => kind[/[\u3400-\u9fff]/.test(title ?? '') ? 'zh' : 'en']);
  const unused = kinds.filter(kind => !kind.some(name => around.has(name)));
  const kind = kinds.find(each => each.some(name => here.has(name))) ?? any(unused.length > 0 ? unused : kinds);
  const free = kind.filter(name => !here.has(name)), rare = free.filter(name => !around.has(name));
  return any(rare.length > 0 ? rare : free);
}
