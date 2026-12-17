/**
 * 轻量词形还原：先用不规则词表，再按后缀规则生成候选词元，最多返回 3 个候选。
 * 词库中每条词还带有 lemma 字段，DictStore 会额外建立 lemma -> word 的索引兜底。
 */
const IRREGULAR: Map<string, string> = new Map<string, string>([
  ['am', 'be'], ['is', 'be'], ['are', 'be'], ['was', 'be'], ['were', 'be'], ['been', 'be'], ['being', 'be'],
  ['children', 'child'], ['men', 'man'], ['women', 'woman'], ['people', 'person'], ['feet', 'foot'],
  ['teeth', 'tooth'], ['mice', 'mouse'], ['geese', 'goose'], ['oxen', 'ox'],
  ['went', 'go'], ['gone', 'go'], ['did', 'do'], ['done', 'do'], ['had', 'have'], ['has', 'have'],
  ['made', 'make'], ['said', 'say'], ['saw', 'see'], ['seen', 'see'], ['took', 'take'], ['taken', 'take'],
  ['came', 'come'], ['knew', 'know'], ['known', 'know'], ['got', 'get'], ['gave', 'give'], ['given', 'give'],
  ['found', 'find'], ['thought', 'think'], ['told', 'tell'], ['became', 'become'], ['felt', 'feel'],
  ['left', 'leave'], ['kept', 'keep'], ['began', 'begin'], ['brought', 'bring'], ['bought', 'buy'],
  ['caught', 'catch'], ['taught', 'teach'], ['wrote', 'write'], ['written', 'write'], ['spoke', 'speak'],
  ['spoken', 'speak'], ['broke', 'break'], ['broken', 'break'], ['chose', 'choose'], ['chosen', 'choose'],
  ['drove', 'drive'], ['driven', 'drive'], ['ate', 'eat'], ['eaten', 'eat'], ['fell', 'fall'], ['fallen', 'fall'],
  ['grew', 'grow'], ['grown', 'grow'], ['ran', 'run'], ['sat', 'sit'], ['stood', 'stand'], ['understood', 'understand'],
  ['lost', 'lose'], ['paid', 'pay'], ['sent', 'send'], ['spent', 'spend'], ['built', 'build'], ['heard', 'hear'],
  ['held', 'hold'], ['meant', 'mean'], ['met', 'meet'], ['sold', 'sell'], ['won', 'win'], ['wore', 'wear'],
  ['worn', 'wear'], ['better', 'good'], ['best', 'good'], ['worse', 'bad'], ['worst', 'bad']
]);

const VOWELS: string = 'aeiou';

function isVowel(ch: string): boolean {
  return VOWELS.includes(ch);
}

export function lemmaCandidates(raw: string): string[] {
  const word: string = raw.toLowerCase().trim();
  const out: string[] = [];
  if (word.length === 0) {
    return out;
  }
  out.push(word);
  const irregular: string | undefined = IRREGULAR.get(word);
  if (irregular !== undefined) {
    out.push(irregular);
  }
  // 复数 / 三单
  if (word.endsWith('ies') && word.length > 3) {
    out.push(word.substring(0, word.length - 3) + 'y');
  }
  if (word.endsWith('es') && word.length > 2) {
    out.push(word.substring(0, word.length - 2));
    if (word.endsWith('sses') || word.endsWith('shes') || word.endsWith('ches') || word.endsWith('xes') || word.endsWith('zes')) {
      out.push(word.substring(0, word.length - 2));
    }
  }
  if (word.endsWith('s') && !word.endsWith('ss') && word.length > 2) {
    out.push(word.substring(0, word.length - 1));
  }
  // 过去式 / 过去分词
  if (word.endsWith('ied') && word.length > 3) {
    out.push(word.substring(0, word.length - 3) + 'y');
  }
  if (word.endsWith('ed') && word.length > 2) {
    const base1: string = word.substring(0, word.length - 2);
    out.push(base1);
    out.push(word.substring(0, word.length - 1));
    if (base1.length >= 2 && base1.charAt(base1.length - 1) === base1.charAt(base1.length - 2)) {
      out.push(base1.substring(0, base1.length - 1));
    }
  }
  // 现在分词
  if (word.endsWith('ying') && word.length > 4) {
    out.push(word.substring(0, word.length - 4) + 'ie');
  }
  if (word.endsWith('ing') && word.length > 3) {
    const base: string = word.substring(0, word.length - 3);
    out.push(base);
    out.push(base + 'e');
    if (base.length >= 2 && base.charAt(base.length - 1) === base.charAt(base.length - 2)) {
      out.push(base.substring(0, base.length - 1));
    }
  }
  // 比较级 / 最高级
  if (word.endsWith('ier') && word.length > 3) {
    out.push(word.substring(0, word.length - 3) + 'y');
  }
  if (word.endsWith('iest') && word.length > 4) {
    out.push(word.substring(0, word.length - 4) + 'y');
  }
  if (word.endsWith('er') && word.length > 2) {
    out.push(word.substring(0, word.length - 2));
    out.push(word.substring(0, word.length - 1));
  }
  if (word.endsWith('est') && word.length > 3) {
    out.push(word.substring(0, word.length - 3));
    out.push(word.substring(0, word.length - 2));
  }
  return out;
}

export function stripPunctuation(token: string): string {
  let s: string = token.trim();
  while (s.length > 0 && '.,!?;:"\'()[]{}“”‘’—–-'.includes(s.charAt(0))) {
    s = s.substring(1);
  }
  while (s.length > 0 && '.,!?;:"\'()[]{}“”‘’—–-'.includes(s.charAt(s.length - 1))) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/** 预留给发音/拼写提示：判断是否为元音开头 */
export function startsWithVowel(word: string): boolean {
  return word.length > 0 && isVowel(word.charAt(0).toLowerCase());
}

/** 常见缩合形式的整词映射（不规则变化） */
const CONTRACTION_FIXED: Map<string, string> = new Map<string, string>([
  ['can\'t', 'can'], ['won\'t', 'will'], ['shan\'t', 'shall'], ['ain\'t', 'be'],
  ['don\'t', 'do'], ['doesn\'t', 'does'], ['didn\'t', 'did'],
  ['isn\'t', 'is'], ['aren\'t', 'are'], ['wasn\'t', 'was'], ['weren\'t', 'were'],
  ['haven\'t', 'have'], ['hasn\'t', 'has'], ['hadn\'t', 'had'],
  ['wouldn\'t', 'would'], ['shouldn\'t', 'should'], ['couldn\'t', 'could'],
  ['mustn\'t', 'must'], ['needn\'t', 'need'], ['mightn\'t', 'might'], ['oughtn\'t', 'ought'],
  ['let\'s', 'let']
]);

/** 统一英文弯引号为直撇号，便于点击文本与词库匹配 */
export function normalizeApostrophe(raw: string): string {
  return raw.split('\u2019').join('\'').split('\u2018').join('\'').split('`').join('\'');
}

/**
 * 缩合词还原：don't -> do、it's -> it、I'm -> i、students' -> students。
 * 返回空串表示不是可还原的缩合词。
 */
export function contractionBase(raw: string): string {
  const word: string = normalizeApostrophe(raw.toLowerCase().trim());
  if (!word.includes('\'')) {
    return '';
  }
  const fixed: string | undefined = CONTRACTION_FIXED.get(word);
  if (fixed !== undefined) {
    return fixed;
  }
  if (word.endsWith('n\'t') && word.length > 3) {
    const stem: string = word.substring(0, word.length - 3);
    return CONTRACTION_FIXED.get(stem) !== undefined ? CONTRACTION_FIXED.get(stem)! : stem;
  }
  const suffixes: string[] = ['\'s', '\'re', '\'ve', '\'ll', '\'d', '\'m'];
  for (const suffix of suffixes) {
    if (word.endsWith(suffix) && word.length > suffix.length) {
      return word.substring(0, word.length - suffix.length);
    }
  }
  // 以 s 结尾的复数所有格：students' / teachers'
  if (word.endsWith('\'') && word.length > 1) {
    return word.substring(0, word.length - 1);
  }
  return '';
}

