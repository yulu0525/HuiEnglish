import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DictStore } from '../core/dict/DictStore';
import { VocabStore } from '../core/db/VocabStore';
import { SyncStore } from '../core/sync/SyncStore';
import { Pronouncer } from '../core/speech/Pronouncer';
import { QuizStore, QuizSessionRow } from '../core/quiz/QuizStore';
import { ApiClient, QuizItemPayload, QuizSessionPayload } from '../core/http/ApiClient';
import { VocabView, WordEntry } from '../core/model/Types';

const QUIZ_PREFS: string = 'huienglish_quiz';
const BATCH_OPTIONS: number[] = [5, 10, 15, 20];

const MODE_EN_TO_ZH: string = 'en_to_zh';
const MODE_ZH_TO_EN: string = 'zh_to_en';

const MARK_MASTERED: string = 'mastered';
const MARK_FUZZY: string = 'fuzzy';
const MARK_FORGOT: string = 'forgot';

const PHASE_SETUP: string = 'setup';
const PHASE_QUIZ: string = 'quiz';
const PHASE_RESULT: string = 'result';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_DANGER: string = '#9B3B2E';
const C_DANGER_SOFT: string = '#F6DEDB';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_HINT: string = '#8A9791';
const C_WHITE: string = '#FFFFFF';

interface QuizOption {
  wordId: number;
  label: string;
  correct: boolean;
}

interface QuizQuestion {
  word: WordEntry;
  mode: string;
  stem: string;
  options: QuizOption[];
}

interface QuizRecord {
  question: QuizQuestion;
  selectedIndex: number;
  correct: boolean;
  mark: string;
  /** 本次是否新加入生词本 */
  addedNew: boolean;
  /** 答错或标记忘记，但此前已在生词本 */
  existedInVocab: boolean;
  /** 自动加入生词本时发生异常 */
  addFailed: boolean;
  /** 本题提交时间（毫秒） */
  answeredAt: number;
}

/**
 * 单词测评：选择题自测单词掌握程度。
 * 支持看英文选中文 / 看中文选英文，作答后标记掌握 / 模糊 / 忘记；
 * 答错或标记忘记自动加入生词本，结束后汇总正确率、标记数量、答错列表与生词本情况。
 */
@Entry
@Component
struct QuizPage {
  @State phase: string = PHASE_SETUP;
  @State batchSize: number = 10;
  @State vocabCount: number = 0;
  @State questions: QuizQuestion[] = [];
  @State index: number = 0;
  @State selectedIndex: number = -1;
  @State currentMark: string = '';
  @State records: QuizRecord[] = [];
  @State loading: boolean = false;
  @State submitting: boolean = false;
  @State errorMsg: string = '';
  @State cloudSyncText: string = '';
  /** 自动发音：看英文选中文时题目出现后自动朗读英文单词 */
  @State autoSpeak: boolean = true;
  @State recentSessions: QuizSessionRow[] = [];
  private ctx: common.UIAbilityContext | null = null;
  private dict: DictStore = DictStore.get();
  private studyStart: number = 0;
  private sessionUuid: string = '';
  private quizStartedAt: number = 0;
  private refreshingRecent: boolean = false;
  private localSaveFailed: boolean = false;

  aboutToAppear(): void {
    this.ctx = getContext(this) as common.UIAbilityContext;
    if (this.ctx !== null && !this.dict.isLoaded()) {
      this.dict.load(this.ctx);
    }
    this.loadPrefsAndVocab();
  }

  onPageShow(): void {
    if (this.phase === PHASE_SETUP) {
      this.loadVocabCount();
      this.refreshRecent(true);
    }
  }

  /** 刷新最近测评记录；alsoPull=true 且已登录时先推送待同步批次并拉取云端最近记录 */
  private async refreshRecent(alsoPull: boolean): Promise<void> {
    if (this.ctx === null || this.refreshingRecent) {
      return;
    }
    this.refreshingRecent = true;
    try {
      if (alsoPull && ApiClient.isLoggedIn()) {
        await QuizStore.pushPending(this.ctx);
        await QuizStore.pullRecent(this.ctx, 20);
      }
      this.recentSessions = await QuizStore.listRecent(this.ctx, 5);
    } catch (e) {
      console.warn(`refresh recent quiz failed: ${JSON.stringify(e)}`);
    } finally {
      this.refreshingRecent = false;
    }
  }

  onPageHide(): void {
    Pronouncer.stop();
    this.flushStudy();
  }

  aboutToDisappear(): void {
    Pronouncer.stop();
    this.flushStudy();
  }

  private async flushStudy(): Promise<void> {
    if (this.ctx === null || this.studyStart <= 0) {
      return;
    }
    const seconds: number = Math.round((Date.now() - this.studyStart) / 1000);
    this.studyStart = 0;
    await VocabStore.addStudySeconds(this.ctx, seconds);
  }

  private async loadPrefsAndVocab(): Promise<void> {
    if (this.ctx !== null) {
      try {
        const prefs: preferences.Preferences = await preferences.getPreferences(this.ctx, QUIZ_PREFS);
        const saved: number = (await prefs.get('batchSize', 10)) as number;
        if (BATCH_OPTIONS.indexOf(saved) >= 0) {
          this.batchSize = saved;
        }
        const savedAutoSpeak: boolean = (await prefs.get('autoSpeak', true)) as boolean;
        this.autoSpeak = savedAutoSpeak;
      } catch (e) {
        console.warn(`load quiz prefs failed: ${JSON.stringify(e)}`);
      }
    }
    await this.loadVocabCount();
  }

  private async loadVocabCount(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const list: VocabView[] = await VocabStore.listVocab(this.ctx);
      this.vocabCount = this.validWordsFromVocab(list).length;
    } catch (e) {
      console.warn(`load quiz vocab count failed: ${JSON.stringify(e)}`);
    }
  }

  private async pickBatch(size: number): Promise<void> {
    this.batchSize = size;
    if (this.ctx === null) {
      return;
    }
    try {
      const prefs: preferences.Preferences = await preferences.getPreferences(this.ctx, QUIZ_PREFS);
      await prefs.put('batchSize', size);
      await prefs.flush();
    } catch (e) {
      console.warn(`save quiz prefs failed: ${JSON.stringify(e)}`);
    }
  }

  /** 保存自动发音开关；开启时若当前正在看英文选中文，立即试听一次 */
  private async toggleAutoSpeak(on: boolean): Promise<void> {
    this.autoSpeak = on;
    if (!on) {
      Pronouncer.stop();
    } else if (this.phase === PHASE_QUIZ) {
      this.speakCurrentIfAuto();
    }
    if (this.ctx === null) {
      return;
    }
    try {
      const prefs: preferences.Preferences = await preferences.getPreferences(this.ctx, QUIZ_PREFS);
      await prefs.put('autoSpeak', on);
      await prefs.flush();
    } catch (e) {
      console.warn(`save quiz autoSpeak failed: ${JSON.stringify(e)}`);
    }
  }

  /** 自动发音：仅「看英文选中文」朗读题干英文；「看中文选英文」不朗读，避免直接透题 */
  private speakCurrentIfAuto(): void {
    if (!this.autoSpeak) {
      return;
    }
    const q: QuizQuestion | null = this.currentQuestion();
    if (q === null || q.mode !== MODE_EN_TO_ZH) {
      return;
    }
    Pronouncer.speak(q.word.spelling, 'en-US');
  }

  /** 手动再听一次当前单词英文发音 */
  private speakCurrentWord(): void {
    const q: QuizQuestion | null = this.currentQuestion();
    if (q === null) {
      return;
    }
    Pronouncer.speak(q.word.spelling, 'en-US');
  }

  // ------------------------------------------------------------------ 出题

  private isValidWord(w: WordEntry): boolean {
    return w.spelling !== undefined && w.spelling !== null && w.spelling.trim().length > 0
      && w.meaningZh !== undefined && w.meaningZh !== null && w.meaningZh.trim().length > 0;
  }

  private validWordsFromVocab(vocab: VocabView[]): WordEntry[] {
    const out: WordEntry[] = [];
    for (const v of vocab) {
      if (v.word !== null && v.word !== undefined && this.isValidWord(v.word)) {
        out.push(v.word);
      }
    }
    return out;
  }

  private shuffleWords(list: WordEntry[]): WordEntry[] {
    const arr: WordEntry[] = list.slice();
    for (let i = arr.length - 1; i > 0; i--) {
      const j: number = Math.floor(Math.random() * (i + 1));
      const tmp: WordEntry = arr[i];
      arr[i] = arr[j];
      arr[j] = tmp;
    }
    return arr;
  }

  private buildOptions(word: WordEntry, mode: string, pool: WordEntry[]): QuizOption[] {
    const answerLabel: string = mode === MODE_EN_TO_ZH ? word.meaningZh.trim() : word.spelling.trim();
    const options: QuizOption[] = [{ wordId: word.id, label: answerLabel, correct: true }];
    const seen: Set<string> = new Set<string>();
    seen.add(answerLabel.toLowerCase());

    let guard: number = 0;
    while (options.length < 4 && guard < 300 && pool.length > 1) {
      guard += 1;
      const cand: WordEntry = pool[Math.floor(Math.random() * pool.length)];
      if (cand === undefined || cand.id === word.id) {
        continue;
      }
      const label: string = mode === MODE_EN_TO_ZH ? cand.meaningZh.trim() : cand.spelling.trim();
      const key: string = label.toLowerCase();
      if (label.length === 0 || seen.has(key)) {
        continue;
      }
      seen.add(key);
      options.push({ wordId: cand.id, label: label, correct: false });
    }

    if (options.length < 4 && pool.length > 1) {
      const start: number = Math.floor(Math.random() * pool.length);
      for (let i = 0; i < pool.length && options.length < 4; i++) {
        const cand: WordEntry = pool[(start + i) % pool.length];
        if (cand === undefined || cand.id === word.id) {
          continue;
        }
        const label: string = mode === MODE_EN_TO_ZH ? cand.meaningZh.trim() : cand.spelling.trim();
        const key: string = label.toLowerCase();
        if (label.length === 0 || seen.has(key)) {
          continue;
        }
        seen.add(key);
        options.push({ wordId: cand.id, label: label, correct: false });
      }
    }

    for (let i = options.length - 1; i > 0; i--) {
      const j: number = Math.floor(Math.random() * (i + 1));
      const tmp: QuizOption = options[i];
      options[i] = options[j];
      options[j] = tmp;
    }
    return options;
  }

  private buildQuestions(vocab: VocabView[], count: number): QuizQuestion[] {
    const pool: WordEntry[] = [];
    const all: WordEntry[] = this.dict.allWordsSorted();
    for (const w of all) {
      if (this.isValidWord(w)) {
        pool.push(w);
      }
    }

    const chosen: WordEntry[] = [];
    const chosenIds: Set<number> = new Set<number>();
    const vocabWords: WordEntry[] = this.shuffleWords(this.validWordsFromVocab(vocab));
    for (const w of vocabWords) {
      if (chosen.length >= count) {
        break;
      }
      if (!chosenIds.has(w.id)) {
        chosenIds.add(w.id);
        chosen.push(w);
      }
    }
    if (chosen.length < count) {
      const rest: WordEntry[] = this.shuffleWords(pool);
      for (const w of rest) {
        if (chosen.length >= count) {
          break;
        }
        if (!chosenIds.has(w.id)) {
          chosenIds.add(w.id);
          chosen.push(w);
        }
      }
    }

    const questions: QuizQuestion[] = [];
    for (const w of chosen) {
      const mode: string = Math.random() < 0.5 ? MODE_EN_TO_ZH : MODE_ZH_TO_EN;
      const stem: string = mode === MODE_EN_TO_ZH ? w.spelling : w.meaningZh;
      const options: QuizOption[] = this.buildOptions(w, mode, pool);
      questions.push({ word: w, mode: mode, stem: stem, options: options });
    }
    return questions;
  }

  // ------------------------------------------------------------------ 答题流程

  private async startQuiz(): Promise<void> {
    if (this.ctx === null || this.loading) {
      return;
    }
    this.loading = true;
    this.errorMsg = '';
    try {
      if (!this.dict.isLoaded()) {
        this.dict.load(this.ctx);
      }
      const vocab: VocabView[] = await VocabStore.listVocab(this.ctx);
      this.vocabCount = this.validWordsFromVocab(vocab).length;
      const questions: QuizQuestion[] = this.buildQuestions(vocab, this.batchSize);
      if (questions.length === 0) {
        this.errorMsg = '词库暂无可测评的单词';
        this.loading = false;
        return;
      }
      this.questions = questions;
      this.records = [];
      this.index = 0;
      this.selectedIndex = -1;
      this.currentMark = '';
      this.cloudSyncText = '';
      this.localSaveFailed = false;
      this.sessionUuid = QuizStore.newSessionUuid();
      this.quizStartedAt = Date.now();
      this.phase = PHASE_QUIZ;
      this.studyStart = Date.now();
      this.speakCurrentIfAuto();
    } catch (e) {
      this.errorMsg = `出题失败：${(e as Error).message}`;
    }
    this.loading = false;
  }

  private currentQuestion(): QuizQuestion | null {
    if (this.index < 0 || this.index >= this.questions.length) {
      return null;
    }
    return this.questions[this.index];
  }

  private currentOptions(): QuizOption[] {
    const q: QuizQuestion | null = this.currentQuestion();
    if (q === null) {
      return [];
    }
    return q.options;
  }

  private chooseOption(idx: number): void {
    if (this.selectedIndex >= 0) {
      return;
    }
    const q: QuizQuestion | null = this.currentQuestion();
    if (q === null || idx < 0 || idx >= q.options.length) {
      return;
    }
    const opt: QuizOption = q.options[idx];
    this.selectedIndex = idx;
    // 默认标记：答对记为掌握，答错记为忘记；用户可再手动修改
    this.currentMark = opt.correct ? MARK_MASTERED : MARK_FORGOT;
  }

  private correctLabel(q: QuizQuestion): string {
    for (const opt of q.options) {
      if (opt.correct) {
        return opt.label;
      }
    }
    return '';
  }

  private answeredCorrect(): boolean {
    const q: QuizQuestion | null = this.currentQuestion();
    if (q === null || this.selectedIndex < 0 || this.selectedIndex >= q.options.length) {
      return false;
    }
    return q.options[this.selectedIndex].correct;
  }

  private async commitCurrent(): Promise<void> {
    const q: QuizQuestion | null = this.currentQuestion();
    if (this.ctx === null || q === null || this.selectedIndex < 0 || this.submitting) {
      return;
    }
    const selected: QuizOption = q.options[this.selectedIndex];
    const correct: boolean = selected.correct;
    const mark: string = this.currentMark.length > 0
      ? this.currentMark
      : (correct ? MARK_MASTERED : MARK_FORGOT);

    this.submitting = true;
    try {
      let addedNew: boolean = false;
      let existedInVocab: boolean = false;
      let addFailed: boolean = false;
      const needAdd: boolean = !correct || mark === MARK_FORGOT;
      if (needAdd) {
        try {
          const added: boolean = await VocabStore.addWord(this.ctx, q.word.id, 'quiz', '');
          addedNew = added;
          existedInVocab = !added;
          if (added) {
            SyncStore.syncSoon(this.ctx);
          }
        } catch (e) {
          addFailed = true;
          promptAction.showToast({ message: `加入生词本失败：${(e as Error).message}` });
        }
      }

      const rec: QuizRecord = {
        question: q,
        selectedIndex: this.selectedIndex,
        correct: correct,
        mark: mark,
        addedNew: addedNew,
        existedInVocab: existedInVocab,
        addFailed: addFailed,
        answeredAt: Date.now()
      };
      const nextRecords: QuizRecord[] = this.records.concat([rec]);
      this.records = nextRecords;

      if (this.index + 1 >= this.questions.length) {
        await this.saveFinishedSession(nextRecords);
        this.flushStudy();
        this.phase = PHASE_RESULT;
        this.syncFinishedSession();
      } else {
        this.index += 1;
        this.selectedIndex = -1;
        this.currentMark = '';
        this.speakCurrentIfAuto();
      }
    } finally {
      this.submitting = false;
    }
  }

  private buildSessionPayload(recordsArr: QuizRecord[], finishedAt: number): QuizSessionPayload {
    const items: QuizItemPayload[] = [];
    for (let i = 0; i < recordsArr.length; i++) {
      const r: QuizRecord = recordsArr[i];
      items.push({
        seq: i,
        wordId: r.question.word.id,
        mode: r.question.mode,
        stem: r.question.stem,
        selectedLabel: this.selectedAnswerText(r),
        correct: r.correct,
        mark: r.mark,
        addedNew: r.addedNew,
        existedInVocab: r.existedInVocab,
        addFailed: r.addFailed,
        answeredAt: r.answeredAt
      });
    }
    return {
      clientUuid: this.sessionUuid,
      batchSize: this.batchSize,
      startedAt: this.quizStartedAt > 0 ? this.quizStartedAt : finishedAt,
      finishedAt: finishedAt,
      items: items
    };
  }

  /** 测评结束先落本地库（离线不丢），随后由 syncFinishedSession 上传云端 */
  private async saveFinishedSession(recordsArr: QuizRecord[]): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const payload: QuizSessionPayload = this.buildSessionPayload(recordsArr, Date.now());
      await QuizStore.saveSession(this.ctx, payload);
    } catch (e) {
      console.warn(`save quiz session failed: ${JSON.stringify(e)}`);
      this.localSaveFailed = true;
      this.cloudSyncText = `本机保存失败：${(e as Error).message}`;
    }
  }

  private async syncFinishedSession(): Promise<void> {
    if (this.ctx === null || this.localSaveFailed) {
      return;
    }
    if (!ApiClient.isLoggedIn()) {
      this.cloudSyncText = '未登录：本批记录已保存本机，登录后会自动同步到云端';
      return;
    }
    this.cloudSyncText = '正在同步到云端...';
    try {
      await QuizStore.pushPending(this.ctx);
      const pending: number = await QuizStore.pendingCount(this.ctx);
      this.cloudSyncText = pending === 0
        ? '已同步到云端'
        : '云端同步暂未完成：已保存本机，稍后自动重试';
      await this.refreshRecent(false);
    } catch (e) {
      this.cloudSyncText = '云端同步失败：已保存本机，稍后自动重试';
    }
  }

  private recentTime(ms: number): string {
    if (ms <= 0) {
      return '--';
    }
    const d: Date = new Date(ms);
    const mm: number = d.getMonth() + 1;
    const dd: number = d.getDate();
    const hh: number = d.getHours();
    const mi: number = d.getMinutes();
    return `${mm < 10 ? '0' : ''}${mm}-${dd < 10 ? '0' : ''}${dd} ${hh < 10 ? '0' : ''}${hh}:${mi < 10 ? '0' : ''}${mi}`;
  }

  private retryQuiz(): void {
    Pronouncer.stop();
    this.phase = PHASE_SETUP;
    this.questions = [];
    this.records = [];
    this.index = 0;
    this.selectedIndex = -1;
    this.currentMark = '';
    this.errorMsg = '';
    this.cloudSyncText = '';
    this.loadVocabCount();
    this.refreshRecent(true);
  }

  // ------------------------------------------------------------------ 结果统计

  private correctCount(): number {
    let n: number = 0;
    for (const r of this.records) {
      if (r.correct) {
        n += 1;
      }
    }
    return n;
  }

  private wrongCount(): number {
    return this.records.length - this.correctCount();
  }

  private rateText(): string {
    if (this.records.length === 0) {
      return '--';
    }
    return `${Math.round(this.correctCount() * 100 / this.records.length)}%`;
  }

  private markCount(mark: string): number {
    let n: number = 0;
    for (const r of this.records) {
      if (r.mark === mark) {
        n += 1;
      }
    }
    return n;
  }

  private markLabel(mark: string): string {
    if (mark === MARK_MASTERED) {
      return '掌握';
    }
    if (mark === MARK_FUZZY) {
      return '模糊';
    }
    return '忘记';
  }

  private wrongRecords(): QuizRecord[] {
    const out: QuizRecord[] = [];
    for (const r of this.records) {
      if (!r.correct) {
        out.push(r);
      }
    }
    return out;
  }

  /** 答对但标记为忘记的单词（同样会自动加入生词本） */
  private forgotCorrectRecords(): QuizRecord[] {
    const out: QuizRecord[] = [];
    for (const r of this.records) {
      if (r.correct && r.mark === MARK_FORGOT) {
        out.push(r);
      }
    }
    return out;
  }

  private addedNewCount(): number {
    let n: number = 0;
    for (const r of this.records) {
      if (r.addedNew) {
        n += 1;
      }
    }
    return n;
  }

  private existedCount(): number {
    let n: number = 0;
    for (const r of this.records) {
      if (r.existedInVocab) {
        n += 1;
      }
    }
    return n;
  }

  private addFailedCount(): number {
    let n: number = 0;
    for (const r of this.records) {
      if (r.addFailed) {
        n += 1;
      }
    }
    return n;
  }

  private vocabBadgeText(r: QuizRecord): string {
    if (r.addFailed) {
      return '加入失败';
    }
    return r.addedNew ? '已新加入生词本' : '已在生词本';
  }

  private vocabBadgeColor(r: QuizRecord): string {
    if (r.addFailed) {
      return C_DANGER;
    }
    return r.addedNew ? C_PRIMARY : C_SUB;
  }

  private vocabBadgeBg(r: QuizRecord): string {
    if (r.addFailed) {
      return C_DANGER_SOFT;
    }
    return r.addedNew ? C_PRIMARY_SOFT : '#F1EDE4';
  }

  private selectedAnswerText(r: QuizRecord): string {
    if (r.selectedIndex >= 0 && r.selectedIndex < r.question.options.length) {
      return r.question.options[r.selectedIndex].label;
    }
    return '';
  }

  // ------------------------------------------------------------------ 页面

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 10 }) {
          Text('‹ 返回')
            .fontSize(16)
            .fontColor(C_PRIMARY)
            .onClick(() => {
              router.back();
            })
          Text('单词测评')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          if (this.phase === PHASE_QUIZ) {
            Text(`${this.index + 1} / ${this.questions.length}`)
              .fontSize(12)
              .fontColor(C_SUB)
          }
        }
        .width('100%')

        if (this.phase === PHASE_QUIZ) {
          this.QuizView()
        } else if (this.phase === PHASE_RESULT) {
          this.ResultView()
        } else {
          this.SetupView()
          if (this.recentSessions.length > 0) {
            this.RecentView()
          }
        }

        Text('')
          .height(10)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .scrollBar(BarState.Off)
  }

  @Builder
  SetupView() {
    Column({ space: 10 }) {
      Text('测一测你对单词的掌握程度')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      Text('题型随机：给出英文单词选中文释义，或给出中文释义选英文单词。每题作答后可标记「掌握」「模糊」「忘记」，答错或标记「忘记」的单词会自动加入生词本。')
        .fontSize(12)
        .lineHeight(19)
        .fontColor(C_SUB)
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })

    Column({ space: 10 }) {
      Text('每批测评数量')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(BATCH_OPTIONS, (n: number) => {
          Text(`${n} 词`)
            .fontSize(13)
            .fontWeight(this.batchSize === n ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.batchSize === n ? Color.White : C_PRIMARY)
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .backgroundColor(this.batchSize === n ? C_PRIMARY : C_PRIMARY_SOFT)
            .borderRadius(14)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.pickBatch(n);
            })
        }, (n: number) => `${n}`)
      }
      .width('100%')

      Text(`生词本可测 ${this.vocabCount} 词 · 本批共 ${this.batchSize} 题`)
        .fontSize(12)
        .fontColor(C_SUB)
        .width('100%')
      Text(this.vocabCount === 0
        ? '生词本暂时为空，本批将从内置词库随机抽取单词进行测评。'
        : (this.vocabCount < this.batchSize
          ? '优先测评生词本中的单词，不足部分从内置词库随机补充。'
          : '优先从生词本中随机抽取单词进行测评。'))
        .fontSize(11)
        .lineHeight(17)
        .fontColor(C_HINT)
        .width('100%')

      Row() {
        Column({ space: 3 }) {
          Text('自动发音')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_INK)
          Text('看英文选中文时，题目出现后自动朗读英文单词；看中文选英文不自动朗读，避免直接给出答案。')
            .fontSize(11)
            .lineHeight(16)
            .fontColor(C_HINT)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Toggle({ type: ToggleType.Switch, isOn: this.autoSpeak })
          .selectedColor(C_PRIMARY)
          .onChange((isOn: boolean) => {
            if (isOn !== this.autoSpeak) {
              this.toggleAutoSpeak(isOn);
            }
          })
      }
      .width('100%')
      .padding({ top: 4 })

      if (this.errorMsg.length > 0) {
        Text(this.errorMsg)
          .fontSize(12)
          .fontColor(C_DANGER)
          .width('100%')
      }

      Button(this.loading ? '正在出题...' : `开始测评（${this.batchSize} 题）`)
        .width('100%')
        .height(46)
        .fontSize(15)
        .fontColor(Color.White)
        .backgroundColor(C_PRIMARY)
        .borderRadius(12)
        .enabled(!this.loading)
        .onClick(() => {
          this.startQuiz();
        })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  QuizView() {
    if (this.currentQuestion() !== null) {
      Column({ space: 14 }) {
        Row({ space: 8 }) {
          Text(this.currentQuestion()!.mode === MODE_EN_TO_ZH ? '看英文选中文' : '看中文选英文')
            .fontSize(11)
            .fontColor(C_PRIMARY)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(8)
          Text(this.autoSpeak ? '自动发音 开' : '自动发音 关')
            .fontSize(11)
            .fontColor(this.autoSpeak ? C_PRIMARY : C_HINT)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor(this.autoSpeak ? C_PRIMARY_SOFT : '#F1EDE4')
            .borderRadius(8)
            .onClick(() => {
              this.toggleAutoSpeak(!this.autoSpeak);
            })
          Blank()
          Text(`第 ${this.index + 1} / ${this.questions.length} 题`)
            .fontSize(12)
            .fontColor(C_SUB)
        }
        .width('100%')

        Column({ space: 8 }) {
          if (this.currentQuestion()!.mode === MODE_EN_TO_ZH) {
            Text(this.currentQuestion()!.stem)
              .fontSize(34)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_PRIMARY)
              .textAlign(TextAlign.Center)
              .width('100%')
            Text('请选择对应的中文释义')
              .fontSize(12)
              .fontColor(C_SUB)
              .textAlign(TextAlign.Center)
              .width('100%')
            Text('🔊 点击听发音')
              .fontSize(13)
              .fontColor(C_AMBER)
              .textAlign(TextAlign.Center)
              .width('100%')
              .padding({ top: 4, bottom: 2 })
              .onClick(() => {
                this.speakCurrentWord();
              })
          } else {
            Text(this.currentQuestion()!.stem)
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_PRIMARY)
              .textAlign(TextAlign.Center)
              .lineHeight(30)
              .width('100%')
            Text('请选择对应的英文单词')
              .fontSize(12)
              .fontColor(C_SUB)
              .textAlign(TextAlign.Center)
              .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 22, bottom: 22 })
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_LINE })
      }
      .width('100%')

      Column({ space: 10 }) {
        ForEach(this.currentOptions(), (opt: QuizOption, idx: number) => {
          Row({ space: 10 }) {
            Text(this.optionBadge(idx))
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.optionBadgeColor(idx))
              .width(24)
              .height(24)
              .textAlign(TextAlign.Center)
              .backgroundColor(this.optionBadgeBg(idx))
              .borderRadius(12)
            Text(opt.label)
              .fontSize(15)
              .fontWeight(this.selectedIndex >= 0 && opt.correct ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.optionTextColor(idx, opt))
              .layoutWeight(1)
              .textAlign(TextAlign.Start)
            if (this.selectedIndex >= 0 && opt.correct) {
              Text('✓')
                .fontSize(16)
                .fontColor(C_PRIMARY)
            } else if (this.selectedIndex === idx && !opt.correct) {
              Text('✕')
                .fontSize(16)
                .fontColor(C_DANGER)
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 13, bottom: 13 })
          .backgroundColor(this.optionBg(idx, opt))
          .borderRadius(12)
          .border({ width: 1, color: this.optionBorderColor(idx, opt) })
          .onClick(() => {
            this.chooseOption(idx);
          })
        }, (opt: QuizOption, idx: number) => `${this.index}_${idx}_${opt.wordId}_${opt.label}`)
      }
      .width('100%')

      if (this.selectedIndex >= 0 && this.currentQuestion() !== null) {
        Column({ space: 10 }) {
          Text(this.answeredCorrect()
            ? '回答正确'
            : `回答错误 · 正确答案：${this.correctLabel(this.currentQuestion()!)}`)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.answeredCorrect() ? C_PRIMARY : C_DANGER)
            .width('100%')

          if (this.currentQuestion()!.mode === MODE_ZH_TO_EN) {
            Text('🔊 听正确单词发音')
              .fontSize(13)
              .fontColor(C_AMBER)
              .width('100%')
              .padding({ top: 2, bottom: 2 })
              .onClick(() => {
                this.speakCurrentWord();
              })
          }

          Text('这道词你现在掌握得怎么样？可点击调整标记：')
            .fontSize(12)
            .fontColor(C_SUB)
            .width('100%')

          Row({ space: 8 }) {
            this.MarkButton(MARK_MASTERED, '掌握')
            this.MarkButton(MARK_FUZZY, '模糊')
            this.MarkButton(MARK_FORGOT, '忘记')
          }
          .width('100%')

          Text(this.markHint())
            .fontSize(11)
            .lineHeight(17)
            .fontColor(C_HINT)
            .width('100%')

          Button(this.submitting
            ? '正在保存...'
            : (this.index + 1 >= this.questions.length ? '查看测评结果' : '下一题'))
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontColor(Color.White)
            .backgroundColor(C_PRIMARY)
            .borderRadius(12)
            .enabled(!this.submitting)
            .onClick(() => {
              this.commitCurrent();
            })
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(14)
        .border({ width: 1, color: C_LINE })
      }
    }
  }

  private markHint(): string {
    if (this.currentMark === MARK_FORGOT) {
      return '标记为「忘记」：该单词会自动加入生词本。';
    }
    if (!this.answeredCorrect()) {
      return '答错的单词会自动加入生词本，也可继续调整标记。';
    }
    return '答对且未标记「忘记」的单词不会加入生词本。';
  }

  private optionBadge(idx: number): string {
    if (this.selectedIndex < 0) {
      return `${String.fromCharCode(65 + idx)}`;
    }
    const q: QuizQuestion | null = this.currentQuestion();
    if (q === null) {
      return `${String.fromCharCode(65 + idx)}`;
    }
    if (q.options[idx].correct) {
      return '✓';
    }
    if (this.selectedIndex === idx) {
      return '✕';
    }
    return `${String.fromCharCode(65 + idx)}`;
  }

  private optionBg(idx: number, opt: QuizOption): string {
    if (this.selectedIndex < 0) {
      return C_CARD;
    }
    if (opt.correct) {
      return C_PRIMARY_SOFT;
    }
    if (this.selectedIndex === idx) {
      return C_DANGER_SOFT;
    }
    return C_CARD;
  }

  private optionBorderColor(idx: number, opt: QuizOption): string {
    if (this.selectedIndex < 0) {
      return C_LINE;
    }
    if (opt.correct) {
      return C_PRIMARY;
    }
    if (this.selectedIndex === idx) {
      return C_DANGER;
    }
    return C_LINE;
  }

  private optionTextColor(idx: number, opt: QuizOption): string {
    if (this.selectedIndex < 0) {
      return C_INK;
    }
    if (opt.correct) {
      return C_PRIMARY;
    }
    if (this.selectedIndex === idx) {
      return C_DANGER;
    }
    return C_HINT;
  }

  private optionBadgeColor(idx: number): string {
    if (this.selectedIndex < 0) {
      return C_PRIMARY;
    }
    const q: QuizQuestion | null = this.currentQuestion();
    if (q === null) {
      return C_PRIMARY;
    }
    if (q.options[idx].correct) {
      return C_PRIMARY;
    }
    if (this.selectedIndex === idx) {
      return C_DANGER;
    }
    return C_HINT;
  }

  private optionBadgeBg(idx: number): string {
    if (this.selectedIndex < 0) {
      return C_PRIMARY_SOFT;
    }
    const q: QuizQuestion | null = this.currentQuestion();
    if (q === null) {
      return C_PRIMARY_SOFT;
    }
    if (q.options[idx].correct) {
      return C_PRIMARY_SOFT;
    }
    if (this.selectedIndex === idx) {
      return C_DANGER_SOFT;
    }
    return '#F1EDE4';
  }

  @Builder
  MarkButton(mark: string, label: string) {
    Text(label)
      .fontSize(13)
      .fontWeight(this.currentMark === mark ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.markTextColor(mark))
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(38)
      .backgroundColor(this.markBg(mark))
      .borderRadius(10)
      .border({ width: 1, color: this.markBorder(mark) })
      .onClick(() => {
        this.currentMark = mark;
      })
  }

  private markTextColor(mark: string): string {
    if (this.currentMark === mark) {
      return C_WHITE;
    }
    if (mark === MARK_MASTERED) {
      return C_PRIMARY;
    }
    if (mark === MARK_FUZZY) {
      return C_AMBER;
    }
    return C_DANGER;
  }

  private markBg(mark: string): string {
    if (this.currentMark === mark) {
      if (mark === MARK_MASTERED) {
        return C_PRIMARY;
      }
      if (mark === MARK_FUZZY) {
        return C_AMBER;
      }
      return C_DANGER;
    }
    if (mark === MARK_MASTERED) {
      return C_PRIMARY_SOFT;
    }
    if (mark === MARK_FUZZY) {
      return C_AMBER_SOFT;
    }
    return C_DANGER_SOFT;
  }

  private markBorder(mark: string): string {
    if (mark === MARK_MASTERED) {
      return C_PRIMARY;
    }
    if (mark === MARK_FUZZY) {
      return C_AMBER;
    }
    return C_DANGER;
  }

  @Builder
  ResultView() {
    Column({ space: 10 }) {
      Text('测评结果')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      Row() {
        Column({ space: 4 }) {
          Text(this.rateText())
            .fontSize(38)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_PRIMARY)
          Text('正确率')
            .fontSize(12)
            .fontColor(C_SUB)
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Column({ space: 5 }) {
          Text(`共 ${this.records.length} 题`)
            .fontSize(13)
            .fontColor(C_INK)
          Text(`答对 ${this.correctCount()} 题 · 答错 ${this.wrongCount()} 题`)
            .fontSize(12)
            .fontColor(C_SUB)
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')

      if (this.cloudSyncText.length > 0) {
        Text(this.cloudSyncText)
          .fontSize(11)
          .fontColor(this.cloudSyncText === '已同步到云端' ? C_PRIMARY : C_AMBER)
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })

    Row({ space: 10 }) {
      this.MarkStatCard('掌握', this.markCount(MARK_MASTERED), C_PRIMARY, C_PRIMARY_SOFT)
      this.MarkStatCard('模糊', this.markCount(MARK_FUZZY), C_AMBER, C_AMBER_SOFT)
      this.MarkStatCard('忘记', this.markCount(MARK_FORGOT), C_DANGER, C_DANGER_SOFT)
    }
    .width('100%')

    Column({ space: 6 }) {
      Text('已加入生词本情况')
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      Text(`本次自动加入生词本 ${this.addedNewCount() + this.existedCount()} 词：新加入 ${this.addedNewCount()} 词 · 原本已在生词本 ${this.existedCount()} 词`
        + (this.addFailedCount() > 0 ? ` · 加入失败 ${this.addFailedCount()} 词` : ''))
        .fontSize(12)
        .lineHeight(18)
        .fontColor(this.addFailedCount() > 0 ? C_DANGER : C_SUB)
        .width('100%')
      Text('规则：答错或标记为「忘记」的单词自动加入生词本，已在生词本中的不重复加入。')
        .fontSize(11)
        .lineHeight(17)
        .fontColor(C_HINT)
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(14)
    .border({ width: 1, color: C_LINE })

    Column({ space: 8 }) {
      Text(`答错单词列表（${this.wrongCount()}）`)
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      if (this.wrongRecords().length === 0) {
        Text('本批没有答错的单词，继续保持！')
          .fontSize(12)
          .fontColor(C_SUB)
          .width('100%')
      } else {
        ForEach(this.wrongRecords(), (r: QuizRecord, idx: number) => {
          Column({ space: 4 }) {
            Row({ space: 8 }) {
              Text(r.question.word.spelling)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_INK)
              Text('🔊')
                .fontSize(14)
                .onClick(() => {
                  Pronouncer.speak(r.question.word.spelling, 'en-US');
                })
              Text(this.markLabel(r.mark))
                .fontSize(10)
                .fontColor(C_DANGER)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .backgroundColor(C_DANGER_SOFT)
                .borderRadius(6)
              Blank()
              Text(this.vocabBadgeText(r))
                .fontSize(10)
                .fontColor(this.vocabBadgeColor(r))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .backgroundColor(this.vocabBadgeBg(r))
                .borderRadius(6)
            }
            .width('100%')

            Text(r.question.word.meaningZh)
              .fontSize(12)
              .fontColor(C_SUB)
              .width('100%')
            Text(`你的选择：${this.selectedAnswerText(r)}`)
              .fontSize(11)
              .fontColor(C_DANGER)
              .width('100%')
          }
          .width('100%')
          .padding(11)
          .backgroundColor('#FBF8F1')
          .borderRadius(12)
        }, (r: QuizRecord, idx: number) => `wrong_${idx}_${r.question.word.id}`)
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(14)
    .border({ width: 1, color: C_LINE })

    if (this.forgotCorrectRecords().length > 0) {
      Column({ space: 8 }) {
        Text(`标记「忘记」但答对的单词（${this.forgotCorrectRecords().length}）`)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
          .width('100%')
        ForEach(this.forgotCorrectRecords(), (r: QuizRecord, idx: number) => {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(r.question.word.spelling)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
              Text(r.question.word.meaningZh)
                .fontSize(11)
                .fontColor(C_SUB)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(this.vocabBadgeText(r))
              .fontSize(10)
              .fontColor(this.vocabBadgeColor(r))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .backgroundColor(this.vocabBadgeBg(r))
              .borderRadius(6)
          }
          .width('100%')
          .padding(10)
          .backgroundColor('#FBF8F1')
          .borderRadius(10)
        }, (r: QuizRecord, idx: number) => `forgot_${idx}_${r.question.word.id}`)
      }
      .width('100%')
      .padding(14)
      .backgroundColor(C_CARD)
      .borderRadius(14)
      .border({ width: 1, color: C_LINE })
    }

    Row({ space: 10 }) {
      Button('再测一批')
        .layoutWeight(1)
        .height(44)
        .fontSize(14)
        .fontColor(C_PRIMARY)
        .backgroundColor(C_PRIMARY_SOFT)
        .borderRadius(12)
        .onClick(() => {
          this.retryQuiz();
        })
      Button('返回今日')
        .layoutWeight(1)
        .height(44)
        .fontSize(14)
        .fontColor(Color.White)
        .backgroundColor(C_PRIMARY)
        .borderRadius(12)
        .onClick(() => {
          router.back();
        })
    }
    .width('100%')
  }

  @Builder
  RecentView() {
    Column({ space: 8 }) {
      Row() {
        Text('最近测评记录')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Blank()
        Text(ApiClient.isLoggedIn() ? '已登录 · 自动同步云端' : '未登录 · 仅保存本机')
          .fontSize(10)
          .fontColor(C_HINT)
      }
      .width('100%')

      ForEach(this.recentSessions, (s: QuizSessionRow) => {
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(this.recentTime(s.finishedAt))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_INK)
            Blank()
            Text(s.synced ? '已同步' : '待同步')
              .fontSize(10)
              .fontColor(s.synced ? C_PRIMARY : C_AMBER)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .backgroundColor(s.synced ? C_PRIMARY_SOFT : C_AMBER_SOFT)
              .borderRadius(6)
          }
          .width('100%')

          Text(`${s.questionCount} 题 · 正确率 ${Math.round(s.correctRate)}% · 掌握 ${s.masteredCount} · 模糊 ${s.fuzzyCount} · 忘记 ${s.forgotCount}`)
            .fontSize(11)
            .fontColor(C_SUB)
            .width('100%')
          Text(`自动加入生词本 ${s.addedNewCount + s.existedCount} 词（新加入 ${s.addedNewCount} · 已在 ${s.existedCount}）`)
            .fontSize(10)
            .fontColor(C_HINT)
            .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor('#FBF8F1')
        .borderRadius(10)
      }, (s: QuizSessionRow) => `${s.clientUuid}_${s.synced}`)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
  }

  @Builder
  MarkStatCard(label: string, count: number, color: string, bg: string) {
    Column({ space: 4 }) {
      Text(`${count}`)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(color)
      Text(label)
        .fontSize(12)
        .fontColor(C_SUB)
    }
    .layoutWeight(1)
    .padding({ top: 14, bottom: 14 })
    .backgroundColor(bg)
    .borderRadius(14)
    .border({ width: 1, color })
  }
}
