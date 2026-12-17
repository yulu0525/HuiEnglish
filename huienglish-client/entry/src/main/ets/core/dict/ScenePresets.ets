/**
 * 内置场景词表：未登录 / 离线 / AI 请求失败时的本地兜底。
 * 每组 6 词，单词释义、音标与例句通过 DictStore 本地词库补齐；AI 模式会生成更丰富的 4 组 × 8 词。
 */
export interface LocalSceneGroup {
  title: string;
  hint: string;
  words: string[];
}

export interface LocalScene {
  key: string;
  nameEn: string;
  nameZh: string;
  icon: string;
  desc: string;
  groups: LocalSceneGroup[];
}

export const LOCAL_SCENES: LocalScene[] = [
  {
    key: 'airport',
    nameEn: 'Airport & Flights',
    nameZh: '机场出行',
    icon: '✈️',
    desc: '值机、安检、登机与入境',
    groups: [
      { title: '乘机手续', hint: '值机、托运与登机', words: ['ticket', 'passport', 'luggage', 'check', 'board', 'seat'] },
      { title: '机场设施', hint: '航站楼里的地点与标识', words: ['airport', 'terminal', 'gate', 'security', 'counter', 'lounge'] },
      { title: '航班与到达', hint: '航班动态与出入境', words: ['flight', 'departure', 'arrival', 'delay', 'customs', 'visa'] }
    ]
  },
  {
    key: 'restaurant',
    nameEn: 'Restaurant & Ordering',
    nameZh: '餐厅点餐',
    icon: '🍽️',
    desc: '点餐、菜品与结账',
    groups: [
      { title: '点餐服务', hint: '入座、点单与推荐', words: ['menu', 'order', 'waiter', 'reserve', 'dish', 'special'] },
      { title: '食物饮品', hint: '常见菜品与饮料', words: ['soup', 'salad', 'steak', 'bread', 'dessert', 'drink'] },
      { title: '结账用语', hint: '买单、小费与发票', words: ['bill', 'tip', 'receipt', 'cash', 'card', 'service'] }
    ]
  },
  {
    key: 'hotel',
    nameEn: 'Hotel Stay',
    nameZh: '酒店住宿',
    icon: '🏨',
    desc: '预订、入住与客房服务',
    groups: [
      { title: '预订入住', hint: '前台办理与房卡', words: ['reserve', 'reception', 'check', 'room', 'key', 'guest'] },
      { title: '客房设施', hint: '房间里的用品与设备', words: ['bed', 'towel', 'shower', 'lift', 'blanket', 'lamp'] },
      { title: '服务与问题', hint: '清洁、维修与早餐', words: ['service', 'clean', 'noise', 'repair', 'laundry', 'breakfast'] }
    ]
  },
  {
    key: 'hospital',
    nameEn: 'Seeing a Doctor',
    nameZh: '医院就医',
    icon: '🏥',
    desc: '挂号、问诊与取药',
    groups: [
      { title: '就诊流程', hint: '挂号、预约与诊室', words: ['doctor', 'nurse', 'patient', 'register', 'appointment', 'clinic'] },
      { title: '症状描述', hint: '常见不适与过敏', words: ['fever', 'cough', 'headache', 'pain', 'cold', 'allergy'] },
      { title: '检查用药', hint: '检查、打针与买药', words: ['medicine', 'pill', 'test', 'injection', 'pharmacy', 'rest'] }
    ]
  },
  {
    key: 'shopping',
    nameEn: 'Shopping & Payment',
    nameZh: '购物消费',
    icon: '🛍️',
    desc: '挑选、付款与售后',
    groups: [
      { title: '挑选商品', hint: '价格、尺码与品牌', words: ['shop', 'price', 'size', 'color', 'brand', 'quality'] },
      { title: '付款结账', hint: '现金、刷卡与找零', words: ['cash', 'card', 'discount', 'receipt', 'change', 'pay'] },
      { title: '退换售后', hint: '退货、换货与投诉', words: ['refund', 'exchange', 'customer', 'service', 'complain', 'order'] }
    ]
  },
  {
    key: 'campus',
    nameEn: 'Campus Life',
    nameZh: '校园学习',
    icon: '📚',
    desc: '课程、校园生活与师生',
    groups: [
      { title: '课程学习', hint: '上课、作业与考试', words: ['class', 'lecture', 'course', 'homework', 'exam', 'grade'] },
      { title: '校园生活', hint: '图书馆、宿舍与社团', words: ['campus', 'library', 'dormitory', 'canteen', 'club', 'sport'] },
      { title: '师生同学', hint: '老师、同学与毕业', words: ['teacher', 'professor', 'student', 'classmate', 'librarian', 'graduate'] }
    ]
  },
  {
    key: 'office',
    nameEn: 'Office Work',
    nameZh: '职场办公',
    icon: '💼',
    desc: '会议、文件与同事沟通',
    groups: [
      { title: '日常工作', hint: '会议、报表与截止日期', words: ['meeting', 'report', 'email', 'schedule', 'deadline', 'project'] },
      { title: '办公用品', hint: '文件、电脑与工位', words: ['printer', 'document', 'folder', 'laptop', 'desk', 'screen'] },
      { title: '同事沟通', hint: '经理、客户与回复', words: ['manager', 'colleague', 'client', 'discuss', 'confirm', 'reply'] }
    ]
  },
  {
    key: 'business',
    nameEn: 'Business Meeting',
    nameZh: '商务会议',
    icon: '🤝',
    desc: '会议流程与商务谈判',
    groups: [
      { title: '会议流程', hint: '议程、演示与签约', words: ['agenda', 'presentation', 'proposal', 'negotiate', 'contract', 'sign'] },
      { title: '商务往来', hint: '合作、市场与预算', words: ['client', 'partner', 'market', 'profit', 'budget', 'invest'] },
      { title: '观点表达', hint: '同意、建议与目标', words: ['agree', 'suggest', 'confirm', 'target', 'strategy', 'result'] }
    ]
  },
  {
    key: 'bank',
    nameEn: 'Banking & Finance',
    nameZh: '银行金融',
    icon: '🏦',
    desc: '开户、存取与理财',
    groups: [
      { title: '账户业务', hint: '存款、取款与转账', words: ['account', 'deposit', 'withdraw', 'balance', 'transfer', 'loan'] },
      { title: '支付理财', hint: '利息、汇率与储蓄', words: ['credit', 'interest', 'exchange', 'currency', 'saving', 'invest'] },
      { title: '银行服务', hint: '柜台、密码与凭条', words: ['bank', 'teller', 'card', 'password', 'receipt', 'service'] }
    ]
  },
  {
    key: 'transport',
    nameEn: 'Public Transport',
    nameZh: '交通出行',
    icon: '🚇',
    desc: '公交、打车与问路',
    groups: [
      { title: '公共交通', hint: '公交、地铁与站台', words: ['bus', 'subway', 'train', 'station', 'ticket', 'platform'] },
      { title: '打车问路', hint: '出租车、车费与路线', words: ['taxi', 'driver', 'fare', 'meter', 'route', 'address'] },
      { title: '道路标识', hint: '街道、路口与方向', words: ['traffic', 'street', 'road', 'bridge', 'turn', 'arrive'] }
    ]
  },
  {
    key: 'travel',
    nameEn: 'Travel & Sightseeing',
    nameZh: '旅游观光',
    icon: '🗺️',
    desc: '景点、拍照与行程',
    groups: [
      { title: '景点游览', hint: '导游、博物馆与海滩', words: ['tour', 'guide', 'museum', 'castle', 'beach', 'sight'] },
      { title: '拍照纪念', hint: '照片、相机与纪念品', words: ['photo', 'camera', 'souvenir', 'gift', 'map', 'postcard'] },
      { title: '行程安排', hint: '旅行、酒店与计划', words: ['trip', 'journey', 'hotel', 'book', 'plan', 'visit'] }
    ]
  },
  {
    key: 'gym',
    nameEn: 'Gym & Fitness',
    nameZh: '运动健身',
    icon: '🏃',
    desc: '锻炼、器械与健康',
    groups: [
      { title: '健身锻炼', hint: '跑步、游泳与拉伸', words: ['exercise', 'gym', 'run', 'swim', 'stretch', 'train'] },
      { title: '器械场地', hint: '球场、哑铃与教练', words: ['ball', 'court', 'field', 'bike', 'weight', 'coach'] },
      { title: '健康状态', hint: '体力、肌肉与放松', words: ['healthy', 'energy', 'muscle', 'breath', 'sweat', 'relax'] }
    ]
  }
];
