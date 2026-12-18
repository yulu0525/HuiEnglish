import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AiStreamError, LoginResult, MeResult, UserView } from '../model/Types';

interface ApiEnvelope<T> {
  code: number;
  message: string;
  data: T;
  traceId: string;
}

interface SmsSendRequest {
  phone: string;
  scene: string;
}

interface SmsLoginRequest {
  phone: string;
  smsCode: string;
  deviceName: string;
}

interface PasswordLoginRequest {
  phone: string;
  password: string;
  deviceName: string;
}

interface RegisterRequest {
  phone: string;
  password: string;
  smsCode: string;
}

interface ResetPasswordRequest {
  phone: string;
  smsCode: string;
  newPassword: string;
}

interface HuaweiLoginRequest {
  authorizationCode: string;
  deviceName: string;
}

interface LogoutRequest {
  refreshToken: string;
}

/** 非 SSE 响应（如额度不足、未配置模型）返回的 JSON 错误体 */
interface ApiErrorBody {
  code?: number;
  message?: string;
}

/** 网络请求异常的 BusinessError 最小结构 */
interface HttpErrLike {
  code?: number;
  message?: string;
}

interface EmptyRequest {
}

export interface ReportSummary {
  period: string;
  periodKey: string;
  startDate: string;
  endDate: string;
  payload: ReportPayload;
}

export interface ReportHighlight {
  type: string;
  title: string;
  detail: string;
}

export interface ReportPayload {
  newWordCount: number;
  reviewWordCount: number;
  correctWordCount: number;
  correctRate: number;
  durationSeconds: number;
  activeDayCount: number;
  checkInDayCount: number;
  streakDays: number;
  totalWordCount: number;
  masteredWordCount: number;
  suggestions: string[];
  /** 本地同步的点击查词次数（已同步到云端日报） */
  wordClickCount?: number;
  /** 云端 AI 学习统计（服务端按周期聚合） */
  aiArticleCount?: number;
  aiExampleCount?: number;
  aiExampleBatchCount?: number;
  aiTranslateCount?: number;
  aiAssocCount?: number;
  aiSceneCount?: number;
  aiCallCount?: number;
  aiTokenCount?: number;
  /** 一期：阅读技巧条数 / AI 造句批改次数 / 达标次数 */
  tipReadCount?: number;
  practiceCount?: number;
  practiceCorrectCount?: number;
  highlights?: ReportHighlight[];
}

export interface AiArticleRequest {
  scene: string;
  topic: string;
  prompt: string;
  cefrLevel: string;
  wordCount: number;
  words: string[];
}

export interface ArticleSummary {
  id: number;
  title: string;
  topic: string;
  cefrLevel: string;
  wordCount: number;
  estimatedMinutes: number;
  articleSource: string;
  modelName: string;
  pinned: boolean;
  hidden: boolean;
  hasTranslation: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface ArticleDetail {
  id: number;
  title: string;
  topic: string;
  cefrLevel: string;
  wordCount: number;
  estimatedMinutes: number;
  paragraphs: string[];
  translationParagraphs: string[];
  articleSource: string;
  modelName: string;
  pinned: boolean;
  hidden: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface ArticleUpdateRequest {
  pinned?: boolean;
  hidden?: boolean;
  title?: string;
}

export interface TranslateResult {
  articleId: number;
  translationParagraphs: string[];
  cached: boolean;
  promptTokens: number;
  completionTokens: number;
}

export interface WordAssocItem {
  word: string;
  gloss: string;
}

export interface WordAssocApiResult {
  word: string;
  similar: WordAssocItem[];
  related: WordAssocItem[];
  category: WordAssocItem[];
  scene: WordAssocItem[];
  cached: boolean;
}

export interface WordExampleItem {
  en: string;
  zh: string;
  scene: string;
}

export interface WordExamplesApiResult {
  word: string;
  examples: WordExampleItem[];
  cached: boolean;
}

/** 场景词汇：场景条目（AI 生成或内置兜底） */
export interface SceneItem {
  key: string;
  nameEn: string;
  nameZh: string;
  icon: string;
  desc: string;
}

export interface SceneCatalogResult {
  scenes: SceneItem[];
  cached: boolean;
}

export interface SceneWordItem {
  word: string;
  gloss: string;
  example: string;
  exampleZh: string;
}

export interface SceneGroup {
  title: string;
  hint: string;
  words: SceneWordItem[];
}

export interface SceneWordsResult {
  key: string;
  nameEn: string;
  nameZh: string;
  icon: string;
  desc: string;
  groups: SceneGroup[];
  cached: boolean;
}

/** 英语使用技巧：一句话原则 + 正误对比 + 例句 + 30 秒微练习 */
export interface TipExample {
  en: string;
  zh: string;
}

export interface TipDrill {
  question: string;
  options: string[];
  answerIndex: number;
  explain: string;
}

export interface TipItem {
  id: number;
  domain: string;
  domainLabel: string;
  level: string;
  title: string;
  principle: string;
  wrong: string;
  right: string;
  explanation: string;
  examples: TipExample[];
  drill: TipDrill | null;
  sceneKey: string;
  read: boolean;
  mastered: boolean;
}

export interface TipListResult {
  items: TipItem[];
  nextCursor: number | null;
  hasMore: boolean;
}

export interface TipDailyResult {
  date: string;
  item: TipItem;
}

export interface TipReadResult {
  tipId: number;
  firstRead: boolean;
  readCount: number;
  mastered: boolean;
}

export interface TipDrillResult {
  tipId: number;
  correct: boolean;
  answerIndex: number;
  explain: string;
  mastered: boolean;
}

interface TipDrillRequest {
  selectedIndex: number;
}

/** AI 造句批改 */
export interface PracticeEvaluateRequest {
  word: string;
  gloss: string;
  sceneKey: string;
  sentence: string;
}

export interface PracticeIssue {
  type: string;
  span: string;
  suggestion: string;
  note: string;
}

export interface PracticeEvaluateResult {
  recordId: number | null;
  usedWord: boolean;
  intentOk: boolean;
  score: number;
  passed: boolean;
  betterVersion: string;
  comment: string;
  issues: PracticeIssue[];
}

/** 同步：服务端变更项（table 为 hx_vocab / hx_review_log / hx_daily_stat 等） */
export interface SyncChangeItem {
  table: string;
  data: Object;
}

export interface SyncPullResult {
  cursor: string;
  hasMore: boolean;
  changes: SyncChangeItem[];
}

export interface SyncPushItem {
  table: string;
  op: string;
  data: Object;
}

export interface SyncPushRequest {
  changes: SyncPushItem[];
}

export interface SyncPushResult {
  index: number;
  table: string;
  status: string;
  serverUpdatedAt?: number;
  message?: string;
}

export interface SyncPushResponse {
  results: SyncPushResult[];
}

/**
 * 后端接口客户端。baseUrl 在调试时改为电脑局域网 IP（真机）或模拟器宿主机地址。
 * 所有业务接口返回 { code, message, data, traceId }，code == 0 为成功。
 */
export class ApiClient {
  static baseUrl: string = 'http://english.huixinet.com:8601'; //http://192.168.1.95:8080';
  private static accessToken: string = '';
  private static refreshToken: string = '';
  private static userId: number = 0;
  private static nickname: string = '';
  private static phoneMasked: string = '';
  private static prefs: preferences.Preferences | null = null;

  static setBaseUrl(url: string): void {
    ApiClient.baseUrl = url;
  }

  /**
   * 应用启动时恢复上次登录态（本地 preferences 只保存令牌与展示用昵称/脱敏手机号）。
   */
  static async init(context: common.Context): Promise<void> {
    try {
      ApiClient.prefs = await preferences.getPreferences(context, 'huienglish_auth');
      const tokenVal: preferences.ValueType = await ApiClient.prefs.get('accessToken', '');
      const refreshVal: preferences.ValueType = await ApiClient.prefs.get('refreshToken', '');
      const uidVal: preferences.ValueType = await ApiClient.prefs.get('userId', 0);
      const nickVal: preferences.ValueType = await ApiClient.prefs.get('nickname', '');
      const phoneVal: preferences.ValueType = await ApiClient.prefs.get('phone', '');
      const access: string = typeof tokenVal === 'string' ? tokenVal : '';
      const uid: number = typeof uidVal === 'number' ? uidVal : 0;
      if (access.length > 0 && uid > 0) {
        ApiClient.accessToken = access;
        ApiClient.refreshToken = typeof refreshVal === 'string' ? refreshVal : '';
        ApiClient.userId = uid;
        ApiClient.nickname = typeof nickVal === 'string' ? nickVal : '';
        ApiClient.phoneMasked = typeof phoneVal === 'string' ? phoneVal : '';
      }
    } catch (e) {
      console.error(`ApiClient.init restore failed: ${JSON.stringify(e)}`);
    }
  }

  private static asString(value: string | null | undefined): string {
    return typeof value === 'string' ? value : '';
  }

  private static persist(): void {
    const prefs: preferences.Preferences | null = ApiClient.prefs;
    if (prefs === null) {
      return;
    }
    try {
      prefs.put('accessToken', ApiClient.asString(ApiClient.accessToken));
      prefs.put('refreshToken', ApiClient.asString(ApiClient.refreshToken));
      prefs.put('userId', typeof ApiClient.userId === 'number' ? ApiClient.userId : 0);
      prefs.put('nickname', ApiClient.asString(ApiClient.nickname));
      prefs.put('phone', ApiClient.asString(ApiClient.phoneMasked));
      prefs.flush().catch((err: Error) => {
        console.warn(`persist auth failed: ${JSON.stringify(err)}`);
      });
    } catch (e) {
      console.warn(`persist auth put failed: ${JSON.stringify(e)}`);
    }
  }

  static setTokens(accessToken: string, refreshToken: string, userId: number): void {
    ApiClient.accessToken = accessToken;
    ApiClient.refreshToken = refreshToken;
    ApiClient.userId = userId;
    ApiClient.persist();
  }

  private static applyLogin(result: LoginResult): LoginResult {
    const user: UserView = result.user;
    ApiClient.accessToken = ApiClient.asString(result.accessToken);
    ApiClient.refreshToken = ApiClient.asString(result.refreshToken);
    ApiClient.userId = typeof user.id === 'number' ? user.id : 0;
    // 华为账号登录的新用户可能尚未绑定手机号，服务端返回 phone=null；统一归一化为字符串，避免 preferences 写入非 ValueType 抛 401
    ApiClient.nickname = ApiClient.asString(user.nickname);
    ApiClient.phoneMasked = ApiClient.asString(user.phone);
    ApiClient.persist();
    return result;
  }

  static clearTokens(): void {
    ApiClient.accessToken = '';
    ApiClient.refreshToken = '';
    ApiClient.userId = 0;
    ApiClient.nickname = '';
    ApiClient.phoneMasked = '';
    ApiClient.persist();
  }

  static isLoggedIn(): boolean {
    return ApiClient.accessToken.length > 0;
  }

  static currentUserId(): number {
    return ApiClient.userId;
  }

  static userLabel(): string {
    if (ApiClient.nickname.length === 0) {
      return ApiClient.phoneMasked;
    }
    if (ApiClient.phoneMasked.length === 0) {
      return ApiClient.nickname;
    }
    return `${ApiClient.nickname}（${ApiClient.phoneMasked}）`;
  }

  static userNickname(): string {
    return ApiClient.nickname.length > 0 ? ApiClient.nickname : '学习者';
  }

  private static authHeader(): Record<string, string> {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    if (ApiClient.accessToken.length > 0) {
      headers['Authorization'] = `Bearer ${ApiClient.accessToken}`;
    }
    return headers;
  }

  private static async request<T>(method: http.RequestMethod, path: string, body: Object | null): Promise<T> {
    const request = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: method,
        header: ApiClient.authHeader(),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 10000,
        readTimeout: 60000
      };
      if (body !== null) {
        options.extraData = JSON.stringify(body);
      }
      const response = await request.request(ApiClient.baseUrl + path, options);
      const text: string = response.result as string;
      const envelope: ApiEnvelope<T> = JSON.parse(text) as ApiEnvelope<T>;
      if (envelope.code !== 0) {
        throw new Error(envelope.message);
      }
      return envelope.data;
    } finally {
      request.destroy();
    }
  }

  static async sendSms(phone: string, scene: string): Promise<number> {
    interface SmsResult {
      expiresInSeconds: number;
      resendAfterSeconds: number;
      captchaRequired: boolean;
    }
    const body: SmsSendRequest = { phone: phone, scene: scene };
    const data: SmsResult = await ApiClient.request<SmsResult>(http.RequestMethod.POST, '/api/v1/auth/sms/send', body);
    return data.resendAfterSeconds;
  }

  static async loginBySms(phone: string, code: string): Promise<LoginResult> {
    const body: SmsLoginRequest = { phone: phone, smsCode: code, deviceName: 'HarmonyOS' };
    const result: LoginResult = await ApiClient.request<LoginResult>(http.RequestMethod.POST,
      '/api/v1/auth/login/sms', body);
    return ApiClient.applyLogin(result);
  }

  static async loginByPassword(phone: string, password: string): Promise<LoginResult> {
    const body: PasswordLoginRequest = { phone: phone, password: password, deviceName: 'HarmonyOS' };
    const result: LoginResult = await ApiClient.request<LoginResult>(http.RequestMethod.POST,
      '/api/v1/auth/login/password', body);
    return ApiClient.applyLogin(result);
  }

  static async register(phone: string, password: string, code: string): Promise<LoginResult> {
    const body: RegisterRequest = { phone: phone, password: password, smsCode: code };
    const result: LoginResult = await ApiClient.request<LoginResult>(http.RequestMethod.POST,
      '/api/v1/auth/register', body);
    return ApiClient.applyLogin(result);
  }

  static async resetPassword(phone: string, code: string, newPassword: string): Promise<void> {
    const body: ResetPasswordRequest = { phone: phone, smsCode: code, newPassword: newPassword };
    await ApiClient.request<Object>(http.RequestMethod.POST, '/api/v1/auth/password/reset', body);
  }

  static async loginByHuawei(authorizationCode: string): Promise<LoginResult> {
    const body: HuaweiLoginRequest = { authorizationCode: authorizationCode, deviceName: 'HarmonyOS' };
    const result: LoginResult = await ApiClient.request<LoginResult>(http.RequestMethod.POST,
      '/api/v1/auth/login/huawei', body);
    return ApiClient.applyLogin(result);
  }

  static async me(): Promise<MeResult> {
    return ApiClient.request<MeResult>(http.RequestMethod.GET, '/api/v1/user/me', null);
  }

  static async logout(): Promise<void> {
    try {
      const body: LogoutRequest = { refreshToken: ApiClient.refreshToken };
      await ApiClient.request<Object>(http.RequestMethod.POST, '/api/v1/auth/logout', body);
    } catch (e) {
      console.warn(`logout ignored: ${JSON.stringify(e)}`);
    }
    ApiClient.clearTokens();
  }

  static async reportSummary(period: string, date: string): Promise<ReportSummary> {
    return ApiClient.request<ReportSummary>(http.RequestMethod.GET,
      `/api/v1/reports/summary?period=${period}&date=${date}`, null);
  }

  static async speechToken(): Promise<string> {
    interface SpeechToken {
      appKey: string;
      accessToken: string;
      expireAt: string;
      remainingToday: number;
    }
    const body: EmptyRequest = {};
    const token: SpeechToken = await ApiClient.request<SpeechToken>(http.RequestMethod.POST,
      '/api/v1/speech/token', body);
    return token.accessToken;
  }

  static async listArticles(includeHidden: boolean): Promise<ArticleSummary[]> {
    return ApiClient.request<ArticleSummary[]>(http.RequestMethod.GET,
      `/api/v1/articles?includeHidden=${includeHidden ? 'true' : 'false'}`, null);
  }

  static async getArticle(id: number): Promise<ArticleDetail> {
    return ApiClient.request<ArticleDetail>(http.RequestMethod.GET, `/api/v1/articles/${id}`, null);
  }

  static async updateArticle(id: number, req: ArticleUpdateRequest): Promise<ArticleSummary> {
    return ApiClient.request<ArticleSummary>(http.RequestMethod.PATCH, `/api/v1/articles/${id}`, req);
  }

  static async deleteArticle(id: number): Promise<void> {
    await ApiClient.request<Object>(http.RequestMethod.DELETE, `/api/v1/articles/${id}`, null);
  }

  static async translateArticle(id: number): Promise<TranslateResult> {
    const body: EmptyRequest = {};
    return ApiClient.request<TranslateResult>(http.RequestMethod.POST, `/api/v1/articles/${id}/translate`, body);
  }

  /** 单词四层联想：形近词 / 关联词 / 同类词 / 场景词（后端 AI 生成并按词缓存） */
  static async getWordAssoc(word: string): Promise<WordAssocApiResult> {
    const encoded: string = encodeURIComponent(word.trim().toLowerCase());
    return ApiClient.request<WordAssocApiResult>(http.RequestMethod.GET, `/api/v1/words/assoc?word=${encoded}`, null);
  }

  /** 单词多条 AI 例句：不同词义/搭配/场景 + 中文翻译（后端按词缓存，refresh=true 重新生成） */
  static async getWordExamples(word: string, count: number, refresh: boolean): Promise<WordExamplesApiResult> {
    const encoded: string = encodeURIComponent(word.trim().toLowerCase());
    const flag: string = refresh ? '&refresh=true' : '';
    return ApiClient.request<WordExamplesApiResult>(http.RequestMethod.GET,
      `/api/v1/words/examples?word=${encoded}&count=${count}${flag}`, null);
  }

  /** 场景清单：AI 生成并按全局缓存（refresh=true 重新生成覆盖） */
  static async getSceneCatalog(refresh: boolean): Promise<SceneCatalogResult> {
    const flag: string = refresh ? '?refresh=true' : '';
    return ApiClient.request<SceneCatalogResult>(http.RequestMethod.GET, `/api/v1/scenes${flag}`, null);
  }

  /** 某个场景的分组单词：AI 生成并按场景缓存（refresh=true 重新生成覆盖） */
  static async getSceneWords(key: string, refresh: boolean): Promise<SceneWordsResult> {
    const encoded: string = encodeURIComponent(key.trim().toLowerCase());
    const flag: string = refresh ? '?refresh=true' : '';
    return ApiClient.request<SceneWordsResult>(http.RequestMethod.GET,
      `/api/v1/scenes/${encoded}/words${flag}`, null);
  }

  /** 英语使用技巧列表：按分类 / 水平筛选，cursor 为上一页最后一条 id */
  static async getTips(domain: string, level: string, cursor: number, limit: number): Promise<TipListResult> {
    let query: string = `?limit=${limit}`;
    if (domain.length > 0) {
      query += `&domain=${encodeURIComponent(domain)}`;
    }
    if (level.length > 0) {
      query += `&level=${encodeURIComponent(level)}`;
    }
    if (cursor > 0) {
      query += `&cursor=${cursor}`;
    }
    return ApiClient.request<TipListResult>(http.RequestMethod.GET, `/api/v1/tips${query}`, null);
  }

  /** 每日技巧：全站按日期轮换一条 */
  static async getDailyTip(): Promise<TipDailyResult> {
    return ApiClient.request<TipDailyResult>(http.RequestMethod.GET, '/api/v1/tips/daily', null);
  }

  /** 标记技巧已读：firstRead=true 表示首次阅读，客户端据此累计日报 tipReadCount */
  static async markTipRead(id: number): Promise<TipReadResult> {
    const body: EmptyRequest = {};
    return ApiClient.request<TipReadResult>(http.RequestMethod.POST, `/api/v1/tips/${id}/read`, body);
  }

  /** 提交 30 秒微练习答案 */
  static async submitTipDrill(id: number, selectedIndex: number): Promise<TipDrillResult> {
    const body: TipDrillRequest = { selectedIndex: selectedIndex };
    return ApiClient.request<TipDrillResult>(http.RequestMethod.POST, `/api/v1/tips/${id}/drill`, body);
  }

  /** AI 造句批改：非流式返回结构化评分、问题清单与更地道版本 */
  static async evaluatePractice(req: PracticeEvaluateRequest): Promise<PracticeEvaluateResult> {
    return ApiClient.request<PracticeEvaluateResult>(http.RequestMethod.POST, '/api/v1/practice/evaluate', req);
  }

  /** 增量拉取云端学习数据（生词 / 复习流水 / 日报），按游标分页 */
  static async syncPull(cursor: string, limit: number): Promise<SyncPullResult> {
    const encoded: string = encodeURIComponent(cursor);
    return ApiClient.request<SyncPullResult>(http.RequestMethod.GET,
      `/api/v1/sync/pull?cursor=${encoded}&limit=${limit}`, null);
  }

  /** 批量推送本地变更到云端（单次 ≤200 条） */
  static async syncPush(changes: SyncPushItem[]): Promise<SyncPushResponse> {
    const body: SyncPushRequest = { changes: changes };
    return ApiClient.request<SyncPushResponse>(http.RequestMethod.POST, '/api/v1/sync/push', body);
  }

  /**
   * AI 流式生成（SSE）：服务端事件 delta / done / error，按行解析 data 字段。
   */
  static async streamAi(req: AiArticleRequest, onDelta: (text: string) => void,
    onDone: (model: string, chars: number, articleId: number) => void,
    onError: (code: number, message: string) => void): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      onError(10030, '请先登录后再使用 AI 生成');
      return;
    }
    const request = http.createHttp();
    let buffer: string = '';
    let currentEvent: string = '';
    let finished: boolean = false;
    let responseStatus: number = 0;
    let rawBody: string = '';
    let settle: (value: void) => void = (): void => {};
    const completed: Promise<void> = new Promise<void>((resolve: (value: void) => void) => {
      settle = resolve;
    });

    const handleLine = (line: string): void => {
      const trimmed: string = line.trim();
      if (trimmed.length === 0) {
        return;
      }
      if (trimmed.startsWith('event:')) {
        currentEvent = trimmed.substring(6).trim();
        return;
      }
      if (!trimmed.startsWith('data:')) {
        return;
      }
      const payload: string = trimmed.substring(5).trim();
      try {
        if (currentEvent === 'delta') {
          const delta: Record<string, string> = JSON.parse(payload) as Record<string, string>;
          const text: string | undefined = delta['text'];
          if (text !== undefined) {
            onDelta(text);
          }
        } else if (currentEvent === 'done') {
          const done: Record<string, string | number> = JSON.parse(payload) as Record<string, string | number>;
          const model: string = done['model'] !== undefined ? String(done['model']) : '';
          const chars: number = done['chars'] !== undefined ? Number(done['chars']) : 0;
          const articleId: number = done['articleId'] !== undefined && done['articleId'] !== null
            ? Number(done['articleId']) : 0;
          if (!finished) {
            finished = true;
            onDone(model, chars, articleId);
            settle();
          }
        } else if (currentEvent === 'error') {
          const err: AiStreamError = JSON.parse(payload) as AiStreamError;
          if (!finished) {
            finished = true;
            onError(err.code, err.message);
            settle();
          }
        }
      } catch (e) {
        console.warn(`sse parse failed: ${payload}`);
      }
    };

    const finalize = (networkError: string): void => {
      if (!finished && buffer.trim().length > 0) {
        const pending: string = buffer;
        buffer = '';
        for (const pendingLine of pending.split('\n')) {
          handleLine(pendingLine);
        }
      }
      if (finished) {
        settle();
        return;
      }
      let code: number = networkError.length > 0 ? 40024 : 50000;
      let message: string = networkError.length > 0
        ? `AI 服务暂时不可用：${networkError}`
        : (responseStatus >= 400 ? `AI 服务返回异常（HTTP ${responseStatus}）` : '连接已结束，未收到完成标记');
      const body: string = rawBody.trim();
      if (body.startsWith('{')) {
        try {
          const errBody: ApiErrorBody = JSON.parse(body) as ApiErrorBody;
          if (errBody.code !== undefined) {
            code = Number(errBody.code);
          }
          if (errBody.message !== undefined && String(errBody.message).length > 0) {
            message = String(errBody.message);
          }
        } catch (parseErr) {
          console.warn(`streamAi error body parse failed: ${body.substring(0, 200)}`);
        }
      }
      finished = true;
      onError(code, message);
      settle();
    };

    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
    request.on('dataReceive', (chunk: ArrayBuffer) => {
      const text: string = decoder.decodeToString(new Uint8Array(chunk));
      rawBody += text;
      buffer += text;
      const lines: string[] = buffer.split('\n');
      const rest: string | undefined = lines.pop();
      buffer = rest === undefined ? '' : rest;
      for (const line of lines) {
        handleLine(line);
      }
    });
    request.on('dataEnd', () => {
      finalize('');
    });
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: ApiClient.authHeader(),
        extraData: JSON.stringify(req),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 10000,
        readTimeout: 120000
      };
      // SSE 必须走 requestInStream；普通 request() 在服务端正常关闭分块流时会误报 2300018 Transferred a partial file
      responseStatus = await request.requestInStream(ApiClient.baseUrl + '/api/v1/ai/stream', options);
      if (!finished) {
        await completed;
      }
    } catch (e) {
      if (!finished) {
        const err: HttpErrLike = e as HttpErrLike;
        const errCode: string = err.code !== undefined ? String(err.code) : '';
        const errMsg: string = err.message !== undefined ? String(err.message) : JSON.stringify(e);
        finalize(`${errCode.length > 0 ? '网络异常 ' + errCode + ' ' : ''}${errMsg}`);
      }
    } finally {
      request.destroy();
    }
  }
}
