import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AiStreamError, LoginResult, MeResult, UserView } from '../model/Types';
import { ArticleElements } from '../article/ArticleScenes';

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

interface ChangePasswordRequest {
  phone: string;
  nickname: string;
  oldPassword: string;
  newPassword: string;
}

/** 上次成功登录的账号与密码（仅保存在本机 preferences，用于登录页回填） */
export interface LastLoginCredentials {
  phone: string;
  password: string;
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

interface MeetingTitleBody {
  title: string;
}

interface MeetingSpeakerMergeBody {
  fromSpeakerId: number;
  toSpeakerId: number;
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
  /** 复习正确率，服务端已换算为百分数（0-100） */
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
  /** 文章写作场景 key（daily/campus/travel/work/tech/culture/health/story/opinion/exam） */
  articleScene?: string;
  /** 已选关键词线索（最多 8 个） */
  keywords?: string[];
  /** 时间、地点、人物、事件等补充要素 */
  elements?: ArticleElements;
  /** 本地增强提示词（可编辑草稿，作为附加要求） */
  enhancedPrompt?: string;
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

/** 单词测评云端记录：逐题上报 / 云端返回 */
export interface QuizItemPayload {
  seq: number;
  wordId: number;
  mode: string;
  stem: string;
  selectedLabel: string;
  correct: boolean;
  mark: string;
  addedNew: boolean;
  existedInVocab: boolean;
  addFailed: boolean;
  answeredAt: number;
}

export interface QuizSessionPayload {
  clientUuid: string;
  batchSize: number;
  startedAt: number;
  finishedAt: number;
  items: QuizItemPayload[];
}

export interface QuizSessionView {
  id: number;
  clientUuid: string;
  batchSize: number;
  questionCount: number;
  correctCount: number;
  correctRate: number;
  masteredCount: number;
  fuzzyCount: number;
  forgotCount: number;
  addedNewCount: number;
  existedCount: number;
  addFailedCount: number;
  startedAt: number;
  finishedAt: number;
  createdAt: number;
  items: QuizItemPayload[];
}

/** AI 语音工作台：结构化分析、项目、主题与记录 */
export interface WorkspaceActionItem {
  action: string;
  priority: string;
  dueHint: string;
  rationale: string;
}

export interface WorkspaceAnalysis {
  mode: string;
  summary: string;
  keyPoints: string[];
  highlights: string[];
  enhancement: string;
  inferences: string[];
  conclusion: string;
  actionPlan: WorkspaceActionItem[];
  aiGenerated: boolean;
}

export interface WorkspaceProject {
  id: number;
  name: string;
  description: string;
  color: string;
  status: string;
  topicCount: number;
  noteCount: number;
  createdAt?: string;
  updatedAt?: string;
}

export interface WorkspaceTopic {
  id: number;
  name: string;
  description: string;
  projectId: number | null;
  projectName?: string | null;
  noteCount: number;
  analysis?: WorkspaceAnalysis | null;
  analyzedAt?: string | null;
  createdAt?: string;
  updatedAt?: string;
}

export interface WorkspaceNote {
  id: number;
  noteType: string;
  title: string;
  content: string;
  source: string;
  fileName?: string;
  projectId: number | null;
  topicId: number | null;
  projectName?: string | null;
  topicName?: string | null;
  analysis?: WorkspaceAnalysis | null;
  analyzedAt?: string | null;
  createdAt?: string;
  updatedAt?: string;
}

export interface WorkspaceOverview {
  projects: WorkspaceProject[];
  topics: WorkspaceTopic[];
  notes: WorkspaceNote[];
}

export interface WorkspaceTopicDetail {
  topic: WorkspaceTopic;
  notes: WorkspaceNote[];
}

export interface WorkspaceAppendResult {
  note: WorkspaceNote;
  topic: WorkspaceTopic;
}

export interface WorkspaceAnalyzeResult {
  analysis: WorkspaceAnalysis;
  note?: WorkspaceNote | null;
  topic?: WorkspaceTopic | null;
}

export interface WorkspaceProjectRequest {
  name: string;
  description: string;
  color: string;
}

export interface WorkspaceTopicRequest {
  name: string;
  description: string;
  projectId: number | null;
}

export interface WorkspaceNoteRequest {
  content: string;
  noteType: string;
  projectId: number | null;
  topicId: number | null;
  title?: string;
  source: string;
  fileName?: string;
  analyze: boolean;
}

export interface WorkspaceAppendRequest {
  content: string;
  title?: string;
  source: string;
  analyze: boolean;
}

export interface WorkspaceAnalyzeRequest {
  mode: string;
}

export interface WorkspaceFileAnalyzeRequest {
  fileName: string;
  contentBase64: string;
  projectId: number | null;
  topicId: number | null;
  noteType: string;
  mode: string;
}

export interface WorkspaceExportFile {
  data: ArrayBuffer;
  format: string;
}

// ------------------------------------------------------------------ 会议录音与转写总结

export interface MeetingPerson {
  id: number;
  name: string;
  alias: string;
  notes: string;
  color: string;
  sampleCount: number;
  meetingCount: number;
  createdAt?: string;
  updatedAt?: string;
}

export interface MeetingPersonRequest {
  name?: string;
  alias?: string;
  notes?: string;
  color?: string;
}

export interface MeetingView {
  id: number;
  title: string;
  source: string;
  status: string;
  fileName: string;
  fileSize: number;
  contentType: string;
  durationMs: number;
  storageProvider: string;
  bucket: string;
  objectKey: string;
  asrProvider: string;
  expectedSpeakers: number;
  speakerCount: number;
  segmentCount: number;
  transcriptVersion: number;
  errorMessage: string;
  summaryStatus: string;
  summaryError: string;
  summarizedAt?: string | null;
  transcribedAt?: string | null;
  createdAt?: string;
  updatedAt?: string;
}

export interface MeetingListItem {
  id: number;
  title: string;
  source: string;
  status: string;
  fileName: string;
  fileSize: number;
  durationMs: number;
  speakerCount: number;
  segmentCount: number;
  pendingSpeakerCount: number;
  summaryStatus: string;
  errorMessage: string;
  createdAt?: string;
  transcribedAt?: string | null;
  updatedAt?: string;
}

export interface MeetingCandidate {
  personId: number;
  name: string;
  alias: string;
  score: number;
}

export interface MeetingSpeaker {
  id: number;
  speakerKey: string;
  autoLabel: string;
  displayName: string;
  personId: number | null;
  personAlias: string;
  personNotes: string;
  personColor: string;
  recognitionStatus: string;
  confidence: number;
  candidatePersonId: number | null;
  candidateName: string;
  candidateAlias: string;
  candidateScore: number;
  candidates: MeetingCandidate[];
  featureStatus: string;
  featureReason: string;
  featureDurationMs: number;
  segmentCount: number;
}

export interface MeetingSegment {
  id: number;
  speakerId: number;
  speakerName: string;
  speakerAlias: string;
  speakerColor: string;
  recognitionStatus: string;
  seq: number;
  beginMs: number;
  endMs: number;
  beginLabel: string;
  endLabel: string;
  text: string;
  note: string;
  textEdited: boolean;
}

export interface MeetingSpeakerGroup {
  speakerId: number;
  speakerName: string;
  speakerAlias: string;
  speakerColor: string;
  recognitionStatus: string;
  pending: boolean;
  segmentCount: number;
  totalDurationMs: number;
  segments: MeetingSegment[];
}

export interface MeetingActionItem {
  action: string;
  owner: string;
  dueHint: string;
  priority: string;
  rationale: string;
}

export interface MeetingSpeakerViewpoint {
  speakerName: string;
  standpoint: string;
  keyPoints: string[];
}

export interface MeetingSummary {
  summary: string;
  keyPoints: string[];
  decisions: string[];
  actionItems: MeetingActionItem[];
  speakerViewpoints: MeetingSpeakerViewpoint[];
  openQuestions: string[];
  risks: string[];
  aiGenerated: boolean;
  note: string;
  generatedAt?: string | null;
}

export interface MeetingDetail {
  meeting: MeetingView;
  speakers: MeetingSpeaker[];
  segments: MeetingSegment[];
  speakerGroups: MeetingSpeakerGroup[];
  summary: MeetingSummary | null;
  pendingSpeakerCount: number;
  persons: MeetingPerson[];
  audioUrl: string;
  audioUrlExpiresInSeconds: number;
}

export interface MeetingSpeakerAssignRequest {
  personId?: number;
  displayName?: string;
  newPersonName?: string;
  alias?: string;
  notes?: string;
  rejectCandidate?: boolean;
}

export interface MeetingSegmentUpdateRequest {
  text?: string;
  note?: string;
  speakerId?: number;
}

export interface MeetingAudioUrlResult {
  url: string;
  expiresInSeconds: number;
  fileName: string;
}

export interface MeetingExportFile {
  data: ArrayBuffer;
  format: string;
}

/**
 * 后端接口客户端。baseUrl 在调试时改为电脑局域网 IP（真机）或模拟器宿主机地址。
 * 所有业务接口返回 { code, message, data, traceId }，code == 0 为成功。
 */
export class ApiClient {
  static baseUrl: string = 'http://english.huixinet.com:8601'; //http://192.168.1.95:8080';
  private static accessToken: string = '';
  private static refreshToken: string = '';
  /** 并发请求同时遇到访问令牌过期时的刷新单飞任务，避免重复消费一次性 refreshToken 触发会话吊销 */
  private static refreshing: Promise<boolean> | null = null;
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

  /** 访问令牌失效相关错误码：10030 无效 / 10031 过期（服务端返回 HTTP 401） */
  private static isAuthExpiredCode(code: number): boolean {
    return code === 10030 || code === 10031;
  }

  /** 刷新令牌彻底失效：需清理本地登录态并引导重新登录；网络异常不清理，留待下次重试 */
  private static isRefreshInvalidCode(code: number): boolean {
    return code === 10025 || code === 10030 || code === 10031 || code === 10032 || code === 10033;
  }

  /**
   * 用 refreshToken 换新的一对令牌。
   * usedToken 为发起原请求时使用的 accessToken：若已被其他请求刷新，直接返回 true 重试原请求。
   */
  private static async tryRefreshAccessToken(usedToken: string): Promise<boolean> {
    if (ApiClient.accessToken.length > 0 && ApiClient.accessToken !== usedToken) {
      return true;
    }
    if (ApiClient.refreshToken.length === 0) {
      return false;
    }
    if (ApiClient.refreshing !== null) {
      return await ApiClient.refreshing;
    }
    const task: Promise<boolean> = ApiClient.doRefreshAccessToken();
    ApiClient.refreshing = task;
    try {
      return await task;
    } finally {
      ApiClient.refreshing = null;
    }
  }

  private static async doRefreshAccessToken(): Promise<boolean> {
    const refreshToken: string = ApiClient.refreshToken;
    const request = http.createHttp();
    let envelope: ApiEnvelope<LoginResult> | null = null;
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: { 'Content-Type': 'application/json' },
        extraData: JSON.stringify({ refreshToken: refreshToken }),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 10000,
        readTimeout: 20000
      };
      const response = await request.request(ApiClient.baseUrl + '/api/v1/auth/token/refresh', options);
      const text: string = response.result as string;
      envelope = JSON.parse(text) as ApiEnvelope<LoginResult>;
    } catch (e) {
      // 网络异常或响应无法解析：保留 refreshToken，下次请求继续尝试
      console.warn(`refresh access token failed: ${JSON.stringify(e)}`);
      envelope = null;
    } finally {
      request.destroy();
    }
    if (envelope === null) {
      return false;
    }
    const env: ApiEnvelope<LoginResult> = envelope;
    if (env.code === 0 && env.data !== undefined && env.data !== null) {
      const data: LoginResult = env.data;
      const access: string = ApiClient.asString(data.accessToken);
      const nextRefresh: string = ApiClient.asString(data.refreshToken);
      if (access.length === 0) {
        return false;
      }
      ApiClient.accessToken = access;
      if (nextRefresh.length > 0) {
        ApiClient.refreshToken = nextRefresh;
      }
      const user: UserView | undefined = data.user;
      if (user !== undefined && user !== null) {
        if (typeof user.id === 'number' && user.id > 0) {
          ApiClient.userId = user.id;
        }
        ApiClient.nickname = ApiClient.asString(user.nickname);
        ApiClient.phoneMasked = ApiClient.asString(user.phone);
      }
      ApiClient.persist();
      return true;
    }
    if (ApiClient.isRefreshInvalidCode(env.code)) {
      // 会话被真正吊销（修改密码/退出/刷新令牌过期）：清理本地登录态
      ApiClient.clearTokens();
    }
    return false;
  }

  private static async request<T>(method: http.RequestMethod, path: string, body: Object | null,
    allowRefresh: boolean = true): Promise<T> {
    const usedToken: string = ApiClient.accessToken;
    const request = http.createHttp();
    let envelope: ApiEnvelope<T> | null = null;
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
      envelope = JSON.parse(text) as ApiEnvelope<T>;
    } finally {
      request.destroy();
    }
    if (envelope === null) {
      throw new Error('网络请求失败，请稍后重试');
    }
    const env: ApiEnvelope<T> = envelope;
    if (env.code !== 0) {
      // 访问令牌过期：自动用 refreshToken 换新令牌并重试一次原请求，用户无感知
      if (allowRefresh && ApiClient.isAuthExpiredCode(env.code) && usedToken.length > 0) {
        const refreshed: boolean = await ApiClient.tryRefreshAccessToken(usedToken);
        if (refreshed) {
          return ApiClient.request<T>(method, path, body, false);
        }
      }
      throw new Error(env.message);
    }
    return env.data;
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
    const applied: LoginResult = ApiClient.applyLogin(result);
    await ApiClient.saveLastLoginCredentials(phone, password);
    return applied;
  }

  static async register(phone: string, password: string, code: string): Promise<LoginResult> {
    const body: RegisterRequest = { phone: phone, password: password, smsCode: code };
    const result: LoginResult = await ApiClient.request<LoginResult>(http.RequestMethod.POST,
      '/api/v1/auth/register', body);
    const applied: LoginResult = ApiClient.applyLogin(result);
    await ApiClient.saveLastLoginCredentials(phone, password);
    return applied;
  }

  static async resetPassword(phone: string, code: string, newPassword: string): Promise<void> {
    const body: ResetPasswordRequest = { phone: phone, smsCode: code, newPassword: newPassword };
    await ApiClient.request<Object>(http.RequestMethod.POST, '/api/v1/auth/password/reset', body);
  }

  /** 手机号 + 昵称修改密码；无密码账号 oldPassword 传空串 */
  static async changePasswordByNickname(phone: string, nickname: string, oldPassword: string,
    newPassword: string): Promise<void> {
    const body: ChangePasswordRequest = {
      phone: phone,
      nickname: nickname,
      oldPassword: oldPassword,
      newPassword: newPassword
    };
    await ApiClient.request<Object>(http.RequestMethod.POST, '/api/v1/auth/password/change', body);
  }

  /** 读取上次登录的账号与密码（未记录时返回空串） */
  static async lastLoginCredentials(): Promise<LastLoginCredentials> {
    const result: LastLoginCredentials = { phone: '', password: '' };
    const prefs: preferences.Preferences | null = ApiClient.prefs;
    if (prefs === null) {
      return result;
    }
    try {
      const phoneVal: preferences.ValueType = await prefs.get('lastPhone', '');
      const pwdVal: preferences.ValueType = await prefs.get('lastPassword', '');
      result.phone = typeof phoneVal === 'string' ? phoneVal : '';
      result.password = typeof pwdVal === 'string' ? pwdVal : '';
    } catch (e) {
      console.warn(`read last login failed: ${JSON.stringify(e)}`);
    }
    return result;
  }

  /** 记录上次登录的账号与密码（退出登录不清除，便于下次回填） */
  static async saveLastLoginCredentials(phone: string, password: string): Promise<void> {
    const prefs: preferences.Preferences | null = ApiClient.prefs;
    if (prefs === null) {
      return;
    }
    try {
      prefs.put('lastPhone', ApiClient.asString(phone));
      prefs.put('lastPassword', ApiClient.asString(password));
      await prefs.flush();
    } catch (e) {
      console.warn(`save last login failed: ${JSON.stringify(e)}`);
    }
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

  // ------------------------------------------------------------ AI 语音工作台

  /** 工作台概览：项目 / 主题 / 最近记录 */
  static async workspaceOverview(): Promise<WorkspaceOverview> {
    return ApiClient.request<WorkspaceOverview>(http.RequestMethod.GET, '/api/v1/ai-workspace/overview', null);
  }

  static async createWorkspaceProject(req: WorkspaceProjectRequest): Promise<WorkspaceProject> {
    return ApiClient.request<WorkspaceProject>(http.RequestMethod.POST, '/api/v1/ai-workspace/projects', req);
  }

  static async deleteWorkspaceProject(id: number): Promise<void> {
    await ApiClient.request<Object>(http.RequestMethod.DELETE, `/api/v1/ai-workspace/projects/${id}`, null);
  }

  static async createWorkspaceTopic(req: WorkspaceTopicRequest): Promise<WorkspaceTopic> {
    return ApiClient.request<WorkspaceTopic>(http.RequestMethod.POST, '/api/v1/ai-workspace/topics', req);
  }

  static async getWorkspaceTopic(id: number): Promise<WorkspaceTopicDetail> {
    return ApiClient.request<WorkspaceTopicDetail>(http.RequestMethod.GET, `/api/v1/ai-workspace/topics/${id}`, null);
  }

  static async deleteWorkspaceTopic(id: number): Promise<void> {
    await ApiClient.request<Object>(http.RequestMethod.DELETE, `/api/v1/ai-workspace/topics/${id}`, null);
  }

  static async appendWorkspaceTopic(topicId: number, req: WorkspaceAppendRequest): Promise<WorkspaceAppendResult> {
    return ApiClient.request<WorkspaceAppendResult>(http.RequestMethod.POST,
      `/api/v1/ai-workspace/topics/${topicId}/append`, req);
  }

  static async analyzeWorkspaceTopic(topicId: number, mode: string): Promise<WorkspaceAnalyzeResult> {
    const body: WorkspaceAnalyzeRequest = { mode: mode };
    return ApiClient.request<WorkspaceAnalyzeResult>(http.RequestMethod.POST,
      `/api/v1/ai-workspace/topics/${topicId}/analyze`, body);
  }

  static async createWorkspaceNote(req: WorkspaceNoteRequest): Promise<WorkspaceNote> {
    return ApiClient.request<WorkspaceNote>(http.RequestMethod.POST, '/api/v1/ai-workspace/notes', req);
  }

  static async getWorkspaceNote(id: number): Promise<WorkspaceNote> {
    return ApiClient.request<WorkspaceNote>(http.RequestMethod.GET, `/api/v1/ai-workspace/notes/${id}`, null);
  }

  static async deleteWorkspaceNote(id: number): Promise<void> {
    await ApiClient.request<Object>(http.RequestMethod.DELETE, `/api/v1/ai-workspace/notes/${id}`, null);
  }

  static async analyzeWorkspaceNote(noteId: number, mode: string): Promise<WorkspaceAnalyzeResult> {
    const body: WorkspaceAnalyzeRequest = { mode: mode };
    return ApiClient.request<WorkspaceAnalyzeResult>(http.RequestMethod.POST,
      `/api/v1/ai-workspace/notes/${noteId}/analyze`, body);
  }

  /** 上传文件 base64 文本：服务端提取 docx/xlsx/pptx/pdf/txt 等文本并自动做 AI 分析 */
  static async analyzeWorkspaceFile(req: WorkspaceFileAnalyzeRequest): Promise<WorkspaceNote> {
    return ApiClient.request<WorkspaceNote>(http.RequestMethod.POST, '/api/v1/ai-workspace/files/analyze', req);
  }

  /** 导出 Markdown / Word / Excel 二进制内容 */
  static async exportWorkspace(scope: string, id: number, format: string): Promise<WorkspaceExportFile> {
    const path: string = `/api/v1/ai-workspace/export?scope=${encodeURIComponent(scope)}&id=${id}`
      + `&format=${encodeURIComponent(format)}`;
    const data: ArrayBuffer = await ApiClient.requestBinary(path);
    return { data: data, format: format };
  }

  // ------------------------------------------------------------------ 会议录音与转写总结

  /** 会议列表（最新在前） */
  static async listMeetings(): Promise<MeetingListItem[]> {
    return ApiClient.request<MeetingListItem[]>(http.RequestMethod.GET, '/api/v1/meetings', null);
  }

  /** 会议详情（转写原文、说话人、待确认候选、总结、人员库与音频临时地址） */
  static async getMeeting(id: number): Promise<MeetingDetail> {
    return ApiClient.request<MeetingDetail>(http.RequestMethod.GET, `/api/v1/meetings/${id}`, null);
  }

  /** 上传会议音频原始字节：服务端保存到阿里云 OSS 后异步转写与总结，返回转写中的会议详情 */
  static async uploadMeeting(fileName: string, title: string, source: string, expectedSpeakers: number,
    contentType: string, data: ArrayBuffer, allowRefresh: boolean = true): Promise<MeetingDetail> {
    const query: string = `?fileName=${encodeURIComponent(fileName)}&title=${encodeURIComponent(title)}`
      + `&source=${encodeURIComponent(source)}&expectedSpeakers=${expectedSpeakers}`;
    const usedToken: string = ApiClient.accessToken;
    const request = http.createHttp();
    let envelope: ApiEnvelope<MeetingDetail> | null = null;
    let status: number = 0;
    try {
      const headers: Record<string, string> = {
        'Content-Type': contentType.length > 0 ? contentType : 'application/octet-stream'
      };
      if (usedToken.length > 0) {
        headers['Authorization'] = `Bearer ${usedToken}`;
      }
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: data,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 300000
      };
      const response = await request.request(ApiClient.baseUrl + '/api/v1/meetings' + query, options);
      status = response.responseCode;
      const text: string = response.result as string;
      try {
        envelope = JSON.parse(text) as ApiEnvelope<MeetingDetail>;
      } catch (e) {
        envelope = null;
      }
    } finally {
      request.destroy();
    }
    if (envelope === null) {
      throw new Error(`上传失败（HTTP ${status}），请检查网络后重试`);
    }
    const env: ApiEnvelope<MeetingDetail> = envelope;
    if (env.code !== 0) {
      if (allowRefresh && ApiClient.isAuthExpiredCode(env.code) && usedToken.length > 0) {
        const refreshed: boolean = await ApiClient.tryRefreshAccessToken(usedToken);
        if (refreshed) {
          return ApiClient.uploadMeeting(fileName, title, source, expectedSpeakers, contentType, data, false);
        }
      }
      throw new Error(env.message);
    }
    return env.data;
  }

  /** 重命名会议 */
  static async renameMeeting(id: number, title: string): Promise<MeetingDetail> {
    const body: MeetingTitleBody = { title: title };
    return ApiClient.request<MeetingDetail>(http.RequestMethod.PATCH, `/api/v1/meetings/${id}`, body);
  }

  /** 删除会议（同时清理音频对象与特征样本） */
  static async deleteMeeting(id: number): Promise<void> {
    await ApiClient.request<Object>(http.RequestMethod.DELETE, `/api/v1/meetings/${id}`, null);
  }

  /** 重新转写与总结（清空旧转写结果并递增转写版本） */
  static async retryMeeting(id: number): Promise<MeetingDetail> {
    const body: EmptyRequest = {};
    return ApiClient.request<MeetingDetail>(http.RequestMethod.POST, `/api/v1/meetings/${id}/retry`, body);
  }

  /** 基于当前（可人工校正后的）发言原文重新生成 AI 总结 */
  static async summarizeMeeting(id: number): Promise<MeetingDetail> {
    const body: EmptyRequest = {};
    return ApiClient.request<MeetingDetail>(http.RequestMethod.POST, `/api/v1/meetings/${id}/summarize`, body);
  }

  /** 获取会议音频临时访问地址 */
  static async meetingAudioUrl(id: number): Promise<MeetingAudioUrlResult> {
    return ApiClient.request<MeetingAudioUrlResult>(http.RequestMethod.GET,
      `/api/v1/meetings/${id}/audio-url`, null);
  }

  /** 人工标注 / 更正说话人：指定已有人员、新建人员、更新别名备注，或忽略候选 */
  static async assignMeetingSpeaker(meetingId: number, speakerId: number,
    req: MeetingSpeakerAssignRequest): Promise<MeetingDetail> {
    return ApiClient.request<MeetingDetail>(http.RequestMethod.PATCH,
      `/api/v1/meetings/${meetingId}/speakers/${speakerId}`, req);
  }

  /** 合并同一人的两个说话人（from 的片段并入 to，并迁移/清理特征样本） */
  static async mergeMeetingSpeakers(meetingId: number, fromSpeakerId: number,
    toSpeakerId: number): Promise<MeetingDetail> {
    const body: MeetingSpeakerMergeBody = { fromSpeakerId: fromSpeakerId, toSpeakerId: toSpeakerId };
    return ApiClient.request<MeetingDetail>(http.RequestMethod.POST,
      `/api/v1/meetings/${meetingId}/speakers/merge`, body);
  }

  /** 修改发言片段：校正原文、补充备注、移动到其他说话人 */
  static async updateMeetingSegment(meetingId: number, segmentId: number,
    req: MeetingSegmentUpdateRequest): Promise<MeetingDetail> {
    return ApiClient.request<MeetingDetail>(http.RequestMethod.PATCH,
      `/api/v1/meetings/${meetingId}/segments/${segmentId}`, req);
  }

  /** 导出会议纪要（md / docx / xlsx 二进制） */
  static async exportMeeting(id: number, format: string): Promise<MeetingExportFile> {
    const path: string = `/api/v1/meetings/${id}/export?format=${encodeURIComponent(format)}`;
    const data: ArrayBuffer = await ApiClient.requestBinary(path);
    return { data: data, format: format };
  }

  /** 人员库列表 */
  static async listMeetingPersons(): Promise<MeetingPerson[]> {
    return ApiClient.request<MeetingPerson[]>(http.RequestMethod.GET, '/api/v1/meeting-persons', null);
  }

  /** 新建人员（保存姓名、别名、备注与颜色） */
  static async createMeetingPerson(req: MeetingPersonRequest): Promise<MeetingPerson> {
    return ApiClient.request<MeetingPerson>(http.RequestMethod.POST, '/api/v1/meeting-persons', req);
  }

  /** 更新人员资料 */
  static async updateMeetingPerson(id: number, req: MeetingPersonRequest): Promise<MeetingPerson> {
    return ApiClient.request<MeetingPerson>(http.RequestMethod.PATCH, `/api/v1/meeting-persons/${id}`, req);
  }

  /** 删除人员（解除其与会议说话人的关联，并移除其声学特征样本） */
  static async deleteMeetingPerson(id: number): Promise<void> {
    await ApiClient.request<Object>(http.RequestMethod.DELETE, `/api/v1/meeting-persons/${id}`, null);
  }

  private static async requestBinary(path: string, allowRefresh: boolean = true): Promise<ArrayBuffer> {
    const usedToken: string = ApiClient.accessToken;
    const request = http.createHttp();
    let ok: boolean = false;
    let status: number = 0;
    let errorMessage: string = '';
    let result: ArrayBuffer | null = null;
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: ApiClient.authHeader(),
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 10000,
        readTimeout: 120000
      };
      const response = await request.request(ApiClient.baseUrl + path, options);
      status = response.responseCode;
      if (status === 200) {
        ok = true;
        result = response.result as ArrayBuffer;
      } else {
        errorMessage = `导出失败（HTTP ${status}）`;
        const body: string | Object | ArrayBuffer = response.result;
        if (typeof body === 'string') {
          try {
            const errBody: ApiErrorBody = JSON.parse(body) as ApiErrorBody;
            if (errBody.message !== undefined && errBody.message.length > 0) {
              errorMessage = body.length > 0 ? String(errBody.message) : errorMessage;
            }
          } catch (e) {
            console.warn(`requestBinary error body parse failed: ${body.substring(0, 120)}`);
          }
        }
      }
    } finally {
      request.destroy();
    }
    if (ok && result !== null) {
      return result;
    }
    if (allowRefresh && status === 401 && usedToken.length > 0) {
      const refreshed: boolean = await ApiClient.tryRefreshAccessToken(usedToken);
      if (refreshed) {
        return ApiClient.requestBinary(path, false);
      }
      errorMessage = '登录状态已失效，请重新登录';
    }
    throw new Error(errorMessage.length > 0 ? errorMessage : `导出失败（HTTP ${status}）`);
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

  /** 上传一批单词测评记录（服务端按 clientUuid 幂等，重复上传返回已保存记录） */
  static async saveQuizSession(session: QuizSessionPayload): Promise<QuizSessionView> {
    return ApiClient.request<QuizSessionView>(http.RequestMethod.POST, '/api/v1/quiz/sessions', session);
  }

  /** 拉取最近单词测评记录（含逐词明细） */
  static async listQuizSessions(limit: number): Promise<QuizSessionView[]> {
    return ApiClient.request<QuizSessionView[]>(http.RequestMethod.GET,
      `/api/v1/quiz/sessions?limit=${limit}`, null);
  }

  /**
   * AI 流式生成（SSE）：服务端事件 delta / done / error，按行解析 data 字段。
   */
  static async streamAi(req: AiArticleRequest, onDelta: (text: string) => void,
    onDone: (model: string, chars: number, articleId: number) => void,
    onError: (code: number, message: string) => void, allowRefresh: boolean = true): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      onError(10030, '请先登录后再使用 AI 生成');
      return;
    }
    const usedToken: string = ApiClient.accessToken;
    const request = http.createHttp();
    let buffer: string = '';
    let currentEvent: string = '';
    let finished: boolean = false;
    let responseStatus: number = 0;
    let rawBody: string = '';
    let authExpired: boolean = false;
    let authErrorCode: number = 10030;
    let authErrorMessage: string = '登录状态已失效，请重新登录';
    let settle: (value: void) => void = (): void => {};
    const completed: Promise<void> = new Promise<void>((resolve: (value: void) => void) => {
      settle = resolve;
    });

    const emitError = (code: number, message: string): void => {
      finished = true;
      if (allowRefresh && ApiClient.isAuthExpiredCode(code) && usedToken.length > 0) {
        authExpired = true;
        authErrorCode = code;
        authErrorMessage = message;
      } else {
        onError(code, message);
      }
      settle();
    };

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
            emitError(err.code, err.message);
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
      emitError(code, message);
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
    if (authExpired) {
      const refreshed: boolean = await ApiClient.tryRefreshAccessToken(usedToken);
      if (refreshed) {
        await ApiClient.streamAi(req, onDelta, onDone, onError, false);
        return;
      }
      onError(authErrorCode, authErrorMessage);
    }
  }
}
