/**
 * AI 生成文章：内置写作场景、关键词线索、示例主题与增强提示词本地组装。
 * 场景 key 需与服务端 PromptTemplates 中的映射保持一致；服务端对未知 key 会回退到 daily。
 */

export interface ArticleSceneDef {
  key: string;
  label: string;
  goal: string;
  keywords: string[];
  sampleTopics: string[];
}

export interface ArticleElements {
  time: string;
  place: string;
  people: string;
  event: string;
}

export const MAX_KEYWORDS: number = 8;
export const MAX_TOPIC_LEN: number = 200;
export const MAX_PROMPT_LEN: number = 1500;
export const MAX_KEYWORD_LEN: number = 20;

export const ARTICLE_SCENES: ArticleSceneDef[] = [
  {
    key: 'daily',
    label: '日常生活',
    goal: '描写日常细节与真实感受，语气自然亲切',
    keywords: ['早晨通勤', '家务分工', '邻里关系', '菜市场', '天气变化', '健康作息', '周末安排', '城市生活'],
    sampleTopics: ['A morning in my city', 'My weekend routine', 'A small change in my daily life']
  },
  {
    key: 'campus',
    label: '校园学习',
    goal: '围绕校园经历展开，体现学习方法与个人成长',
    keywords: ['图书馆', '社团活动', '考试周', '宿舍生活', '运动会', '师生交流', '小组作业', '学习方法'],
    sampleTopics: ['My first week at college', 'How I prepare for exams', 'A club activity I enjoyed']
  },
  {
    key: 'travel',
    label: '旅行探索',
    goal: '记录行程见闻，表达文化体验与个人感受',
    keywords: ['行程规划', '交通出行', '住宿体验', '当地美食', '风景名胜', '迷路求助', '拍照留念', '文化差异'],
    sampleTopics: ['A weekend trip to the mountains', 'Travelling by train', 'A place I want to visit again']
  },
  {
    key: 'work',
    label: '职场办公',
    goal: '呈现沟通协作场景，表达职业思考与成长',
    keywords: ['会议汇报', '邮件沟通', '团队协作', '面试经历', '实习生活', '时间管理', '客户沟通', '职业规划'],
    sampleTopics: ['My first internship', 'Working with a great team', 'A busy day at the office']
  },
  {
    key: 'tech',
    label: '科技生活',
    goal: '说明科技对生活的影响，并进行辩证思考',
    keywords: ['智能手机', 'AI 助手', '在线学习', '移动支付', '隐私安全', '社交媒体', '智能家居', '数字习惯'],
    sampleTopics: ['How AI changes our study', 'The app I use every day', 'Life without my phone']
  },
  {
    key: 'culture',
    label: '文化节日',
    goal: '介绍节日习俗，比较中外文化差异',
    keywords: ['传统节日', '地方习俗', '饮食文化', '礼仪习惯', '中外差异', '文化地标', '民间艺术', '家庭团聚'],
    sampleTopics: ['Spring Festival in my hometown', 'A traditional dish I love', 'Cultural differences I noticed']
  },
  {
    key: 'health',
    label: '健康运动',
    goal: '分享健康习惯或运动经历，并给出建议',
    keywords: ['晨跑', '健身房', '均衡饮食', '睡眠作息', '团队运动', '心理健康', '户外运动', '健康习惯'],
    sampleTopics: ['Why I started running', 'My favourite sport', 'How I keep a healthy routine']
  },
  {
    key: 'story',
    label: '故事记叙',
    goal: '讲述完整情节，包含冲突、转折与感悟',
    keywords: ['一次意外', '帮助他人', '误会化解', '雨夜', '久别重逢', '成长瞬间', '一次冒险', '难忘的礼物'],
    sampleTopics: ['A small act of kindness', 'An unforgettable rainy day', 'A mistake that taught me something']
  },
  {
    key: 'opinion',
    label: '观点议论',
    goal: '明确提出立场，给出论据并收束结论',
    keywords: ['网络利弊', '环保行动', '终身学习', '志愿服务', '科技与人类', '教育方式', '健康生活', '城市交通'],
    sampleTopics: ['Should students use AI tools?', 'Why reading still matters', 'How to protect our environment']
  },
  {
    key: 'exam',
    label: '考试应用文',
    goal: '练习书信、通知、演讲稿等规范应用文体',
    keywords: ['书信', '通知', '演讲稿', '倡议书', '日记', '看图作文', '活动通知', '建议信'],
    sampleTopics: ['A letter to my pen pal', 'A speech on school life', 'An invitation to a school event']
  }
];

export function articleSceneByKey(key: string): ArticleSceneDef {
  for (const sc of ARTICLE_SCENES) {
    if (sc.key === key) {
      return sc;
    }
  }
  return ARTICLE_SCENES[0];
}

/** 主题多行输入在提示词中折叠成单行展示，保留内容顺序 */
export function flattenTopic(topic: string): string {
  return topic.trim().replace(/\r\n/g, '\n').replace(/\n+/g, ' / ');
}

export function buildEnhancedPrompt(scene: ArticleSceneDef, keywords: string[], topic: string,
  elements: ArticleElements, cefrLevel: string, wordCount: number): string {
  const lines: string[] = [];
  lines.push('【任务】为中文英语学习者写一篇英文阅读文章。');
  lines.push(`【场景】${scene.label}：${scene.goal}。`);
  const topicText: string = flattenTopic(topic);
  lines.push(topicText.length > 0
    ? `【主题】${topicText}`
    : '【主题】未指定，请围绕场景、关键词和要素自行构思具体内容。');
  if (keywords.length > 0) {
    lines.push(`【内容线索/关键词】${keywords.join('、')}（必须自然融入内容，不要机械罗列）`);
  } else {
    lines.push('【内容线索/关键词】未指定，请围绕主题自行展开。');
  }
  const parts: string[] = [];
  if (elements.time.trim().length > 0) {
    parts.push(`时间：${elements.time.trim()}`);
  }
  if (elements.place.trim().length > 0) {
    parts.push(`地点：${elements.place.trim()}`);
  }
  if (elements.people.trim().length > 0) {
    parts.push(`人物：${elements.people.trim()}`);
  }
  if (elements.event.trim().length > 0) {
    parts.push(`事件：${elements.event.trim()}`);
  }
  if (parts.length > 0) {
    lines.push(`【必备要素】${parts.join('；')}`);
  } else {
    lines.push('【必备要素】未指定，可按主题补充合理的时间、地点、人物和事件。');
  }
  lines.push(`【语言与篇幅】CEFR ${cefrLevel}，约 ${wordCount} 词，3–6 个自然段，用词和句式符合 ${cefrLevel} 水平。`);
  lines.push('【输出要求】只输出英文正文，不要标题、Markdown、中文解释或批注；保证内容连贯、有具体细节。');
  return lines.join('\n');
}
