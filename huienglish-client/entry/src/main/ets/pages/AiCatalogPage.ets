import { router, promptAction } from '@kit.ArkUI';
import { ApiClient, WorkspaceOverview, WorkspaceProject, WorkspaceTopic } from '../core/http/ApiClient';
import { WorkspaceFiles } from '../core/workspace/WorkspaceFiles';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_INPUT: string = '#F7F4EC';
const C_HINT: string = '#9AA7A2';
const C_DANGER: string = '#9B3B2E';
const C_DANGER_SOFT: string = '#F6E4E0';

/**
 * 项目与主题管理：新建项目、新建主题（归属所选项目），查看主题列表与统计，
 * 点开主题进入主题页持续追加与分析。
 */
@Entry
@Component
struct AiCatalogPage {
  @State loggedIn: boolean = false;
  @State loading: boolean = false;
  @State error: string = '';
  @State projects: WorkspaceProject[] = [];
  @State topics: WorkspaceTopic[] = [];
  @State selectedProjectId: number = 0;

  @State showProjectForm: boolean = false;
  @State projectName: string = '';
  @State projectDesc: string = '';
  @State showTopicForm: boolean = false;
  @State topicName: string = '';
  @State topicDesc: string = '';

  aboutToAppear(): void {
    this.reload();
  }

  onPageShow(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    const logged: boolean = ApiClient.isLoggedIn();
    this.loggedIn = logged;
    if (!logged) {
      this.projects = [];
      this.topics = [];
      this.error = '';
      return;
    }
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.error = '';
    try {
      const data: WorkspaceOverview = await ApiClient.workspaceOverview();
      this.projects = data.projects !== undefined && data.projects !== null ? data.projects : [];
      this.topics = data.topics !== undefined && data.topics !== null ? data.topics : [];
      if (this.selectedProjectId !== 0 && !this.containsProject(this.selectedProjectId)) {
        this.selectedProjectId = 0;
      }
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '加载项目与主题失败';
    } finally {
      this.loading = false;
    }
  }

  private containsProject(id: number): boolean {
    for (const p of this.projects) {
      if (p.id === id) {
        return true;
      }
    }
    return false;
  }

  private ensureLoggedIn(): boolean {
    if (ApiClient.isLoggedIn()) {
      this.loggedIn = true;
      return true;
    }
    promptAction.showToast({ message: '请先登录后再管理项目与主题' });
    return false;
  }

  private currentProjectLabel(): string {
    for (const p of this.projects) {
      if (p.id === this.selectedProjectId) {
        return p.name;
      }
    }
    return '未关联项目';
  }

  private displayTopics(): WorkspaceTopic[] {
    if (this.selectedProjectId === 0) {
      return this.topics;
    }
    const list: WorkspaceTopic[] = [];
    for (const t of this.topics) {
      if (t.projectId === this.selectedProjectId || t.projectId === null || t.projectId === undefined) {
        list.push(t);
      }
    }
    return list;
  }

  private pickProject(id: number): void {
    this.selectedProjectId = this.selectedProjectId === id ? 0 : id;
  }

  private openTopic(id: number): void {
    router.pushUrl({ url: 'pages/AiTopicPage', params: { topicId: id } });
  }

  private async createProject(): Promise<void> {
    if (!this.ensureLoggedIn()) {
      return;
    }
    const name: string = this.projectName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: '请输入项目名称' });
      return;
    }
    try {
      const project: WorkspaceProject = await ApiClient.createWorkspaceProject({
        name: name,
        description: this.projectDesc.trim(),
        color: '#1F6F5C'
      });
      this.projectName = '';
      this.projectDesc = '';
      this.showProjectForm = false;
      this.selectedProjectId = project.id;
      await this.reload();
      promptAction.showToast({ message: '项目已创建' });
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '创建项目失败' });
    }
  }

  private async createTopic(): Promise<void> {
    if (!this.ensureLoggedIn()) {
      return;
    }
    const name: string = this.topicName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: '请输入主题名称' });
      return;
    }
    try {
      await ApiClient.createWorkspaceTopic({
        name: name,
        description: this.topicDesc.trim(),
        projectId: this.selectedProjectId > 0 ? this.selectedProjectId : null
      });
      this.topicName = '';
      this.topicDesc = '';
      this.showTopicForm = false;
      await this.reload();
      promptAction.showToast({ message: '主题已创建，可点开持续追加内容' });
    } catch (e) {
      const err: Error = e as Error;
      promptAction.showToast({ message: err.message.length > 0 ? err.message : '创建主题失败' });
    }
  }

  @Builder
  ProjectForm() {
    Column({ space: 8 }) {
      TextInput({ text: this.projectName, placeholder: '项目名称（如：官网改版 / 毕业设计）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(10)
        .onChange((value: string) => {
          this.projectName = value;
        })
      TextInput({ text: this.projectDesc, placeholder: '项目说明（可选）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(10)
        .onChange((value: string) => {
          this.projectDesc = value;
        })
      Row({ space: 8 }) {
        Button('取消')
          .layoutWeight(1)
          .height(36)
          .fontSize(13)
          .fontColor(C_SUB)
          .backgroundColor('#F1ECE1')
          .borderRadius(10)
          .onClick(() => {
            this.showProjectForm = false;
          })
        Button('保存项目')
          .layoutWeight(1)
          .height(36)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor(C_PRIMARY)
          .borderRadius(10)
          .onClick(() => {
            this.createProject();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .backgroundColor('#FBF8F1')
    .borderRadius(12)
  }

  @Builder
  TopicForm() {
    Column({ space: 8 }) {
      Text(`归属项目：${this.currentProjectLabel()}`)
        .fontSize(11)
        .fontColor(C_SUB)
        .width('100%')
      TextInput({ text: this.topicName, placeholder: '主题名称（如：周报素材 / 旅行计划 / 发布准备）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(10)
        .onChange((value: string) => {
          this.topicName = value;
        })
      TextInput({ text: this.topicDesc, placeholder: '主题说明 / 背景（可选）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(10)
        .onChange((value: string) => {
          this.topicDesc = value;
        })
      Row({ space: 8 }) {
        Button('取消')
          .layoutWeight(1)
          .height(36)
          .fontSize(13)
          .fontColor(C_SUB)
          .backgroundColor('#F1ECE1')
          .borderRadius(10)
          .onClick(() => {
            this.showTopicForm = false;
          })
        Button('保存主题')
          .layoutWeight(1)
          .height(36)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor(C_AMBER)
          .borderRadius(10)
          .onClick(() => {
            this.createTopic();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .backgroundColor('#FBF8F1')
    .borderRadius(12)
  }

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
          Text('项目与主题')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          if (this.loggedIn) {
            Text(this.loading ? '刷新中' : '刷新')
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(12)
              .onClick(() => {
                this.reload();
              })
          }
        }
        .width('100%')

        if (!this.loggedIn) {
          Column({ space: 8 }) {
            Text('登录后可新建项目与主题，把语音记录、长文本归入项目或主题持续追加分析。')
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(18)
              .width('100%')
            Button('去登录 / 注册')
              .height(38)
              .fontSize(13)
              .fontColor(Color.White)
              .backgroundColor(C_PRIMARY)
              .borderRadius(12)
              .onClick(() => {
                router.pushUrl({ url: 'pages/LoginPage' });
              })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(C_AMBER_SOFT)
          .borderRadius(16)
          .alignItems(HorizontalAlign.Start)
        } else if (this.error.length > 0) {
          Row({ space: 8 }) {
            Text(this.error)
              .fontSize(12)
              .fontColor(C_DANGER)
              .layoutWeight(1)
            Text('重试')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 4, top: 4, bottom: 4 })
              .onClick(() => {
                this.reload();
              })
          }
          .width('100%')
          .padding(12)
          .backgroundColor(C_DANGER_SOFT)
          .borderRadius(12)
        }

        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('项目')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Blank()
            Text('+ 项目')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(12)
              .onClick(() => {
                this.showProjectForm = !this.showProjectForm;
              })
            Text('+ 主题')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_AMBER)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(C_AMBER_SOFT)
              .borderRadius(12)
              .onClick(() => {
                this.showTopicForm = !this.showTopicForm;
              })
          }
          .width('100%')

          if (this.showProjectForm) {
            this.ProjectForm()
          }

          if (this.projects.length === 0) {
            Text('还没有项目。点击右上角「+ 项目」新建，用来归拢项目想法、事项和资料。')
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(18)
              .width('100%')
          } else {
            Text('点选项目可筛选主题；新建主题时归属到所选项目。')
              .fontSize(11)
              .fontColor(C_HINT)
              .width('100%')
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.projects, (project: WorkspaceProject) => {
                Column({ space: 4 }) {
                  Row({ space: 5 }) {
                    Circle({ width: 8, height: 8 })
                      .fill(project.color.length > 0 ? project.color : C_PRIMARY)
                    Text(project.name)
                      .fontSize(12)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(C_INK)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                  }
                  .width('100%')

                  Text(project.description.length > 0 ? project.description : '暂无项目说明')
                    .fontSize(10)
                    .fontColor(C_SUB)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .lineHeight(15)
                    .width('100%')
                  Text(`${project.topicCount} 主题 · ${project.noteCount} 记录`)
                    .fontSize(10)
                    .fontColor(C_PRIMARY)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
                .width('31.5%')
                .alignItems(HorizontalAlign.Start)
                .padding(8)
                .backgroundColor(this.selectedProjectId === project.id ? C_PRIMARY_SOFT : '#FBF8F1')
                .borderRadius(12)
                .border({
                  width: this.selectedProjectId === project.id ? 1.5 : 1,
                  color: this.selectedProjectId === project.id ? C_PRIMARY : C_LINE
                })
                .margin({ right: 4, bottom: 8 })
                .onClick(() => {
                  this.pickProject(project.id);
                })
              }, (project: WorkspaceProject) => `${project.id}_${project.updatedAt}_${this.selectedProjectId}`)
            }
            .width('100%')
          }

          if (this.showTopicForm) {
            this.TopicForm()
          }

          Divider().color(C_LINE)

          Row() {
            Text('主题（点开可持续追加与分析）')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Blank()
            if (this.selectedProjectId > 0) {
              Text(`当前项目：${this.currentProjectLabel()}`)
                .fontSize(10)
                .fontColor(C_PRIMARY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 130 })
            }
          }
          .width('100%')

          if (this.displayTopics().length === 0) {
            Text(this.topics.length === 0
              ? '还没有主题。新建主题后，可围绕它持续追加语音 / 文字内容，AI 会关联上下文继续分析。'
              : '当前项目下暂无主题，可点击右上角「+ 主题」新建。')
              .fontSize(12)
              .fontColor(C_SUB)
              .lineHeight(18)
              .width('100%')
          } else {
            ForEach(this.displayTopics(), (topic: WorkspaceTopic) => {
              Column({ space: 5 }) {
                Row({ space: 8 }) {
                  Text(topic.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(C_INK)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Text(`${topic.noteCount} 条`)
                    .fontSize(11)
                    .fontColor(C_PRIMARY)
                    .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                    .backgroundColor(C_PRIMARY_SOFT)
                    .borderRadius(8)
                  Text('›')
                    .fontSize(18)
                    .fontColor(C_SUB)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (topic.description.length > 0) {
                  Text(topic.description)
                    .fontSize(12)
                    .fontColor(C_SUB)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .lineHeight(17)
                    .width('100%')
                }
                Row({ space: 8 }) {
                  if (topic.projectName !== null && topic.projectName !== undefined && topic.projectName.length > 0) {
                    Text(`项目：${topic.projectName}`)
                      .fontSize(10)
                      .fontColor(C_SUB)
                  }
                  if (topic.analysis !== null && topic.analysis !== undefined && topic.analysis.summary.length > 0) {
                    Text('已分析')
                      .fontSize(10)
                      .fontColor(C_PRIMARY)
                  } else {
                    Text('待分析')
                      .fontSize(10)
                      .fontColor(C_AMBER)
                  }
                  Text(WorkspaceFiles.shortTime(topic.updatedAt))
                    .fontSize(10)
                    .fontColor(C_HINT)
                }
                .width('100%')
              }
              .width('100%')
              .padding(11)
              .backgroundColor('#FBF8F1')
              .borderRadius(12)
              .onClick(() => {
                this.openTopic(topic.id);
              })
            }, (topic: WorkspaceTopic) => `${topic.id}_${topic.updatedAt}_${topic.noteCount}_${topic.analyzedAt}`)
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(18)
        .border({ width: 1, color: C_LINE })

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
}
