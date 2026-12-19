import { WorkspaceProject, WorkspaceTopic } from '../core/http/ApiClient';

const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_HINT: string = '#9AA7A2';

/**
 * 关联项目 / 关联主题选择器（语音拾取页、长文本/文件分析页共用）。
 * 选中状态由父页面持有，通过回调通知；右上角「管理」进入项目与主题管理页。
 */
@Component
export struct WorkspaceAssociationPicker {
  @Prop projects: WorkspaceProject[] = [];
  @Prop topics: WorkspaceTopic[] = [];
  @Prop assocProjectId: number = 0;
  @Prop assocTopicId: number = 0;
  onPickProject: (id: number) => void = (id: number): void => {
  };
  onPickTopic: (id: number) => void = (id: number): void => {
  };
  onManage: () => void = (): void => {
  };

  private selectableTopics(): WorkspaceTopic[] {
    if (this.assocProjectId === 0) {
      return this.topics;
    }
    const list: WorkspaceTopic[] = [];
    for (const t of this.topics) {
      if (t.projectId === this.assocProjectId) {
        list.push(t);
      }
    }
    return list;
  }

  private displayTopics(): WorkspaceTopic[] {
    if (this.assocProjectId === 0) {
      return this.topics;
    }
    const list: WorkspaceTopic[] = [];
    for (const t of this.topics) {
      if (t.projectId === this.assocProjectId || t.projectId === null || t.projectId === undefined) {
        list.push(t);
      }
    }
    return list;
  }

  build() {
    Column({ space: 6 }) {
      Row() {
        Text('关联项目')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_SUB)
        Blank()
        Text('管理项目与主题 ›')
          .fontSize(11)
          .fontColor(C_PRIMARY)
          .padding({ left: 8, right: 2, top: 3, bottom: 3 })
          .onClick(() => {
            this.onManage();
          })
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        Row() {
          Text('不关联')
            .layoutWeight(1)
            .fontSize(12)
            .fontColor(this.assocProjectId === 0 ? '#FFFFFF' : C_PRIMARY)
            .maxLines(1)
            .textAlign(TextAlign.Center)
        }
        .width('31.5%')
        .height(34)
        .padding({ left: 6, right: 6 })
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.assocProjectId === 0 ? C_PRIMARY : C_PRIMARY_SOFT)
        .borderRadius(12)
        .margin({ right: 4, bottom: 8 })
        .onClick(() => {
          this.onPickProject(0);
        })
        ForEach(this.projects, (project: WorkspaceProject) => {
          Row() {
            Text(project.name)
              .layoutWeight(1)
              .fontSize(12)
              .fontColor(this.assocProjectId === project.id ? '#FFFFFF' : C_INK)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
          }
          .width('31.5%')
          .height(34)
          .padding({ left: 6, right: 6 })
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.assocProjectId === project.id ? C_PRIMARY : '#F1ECE1')
          .borderRadius(12)
          .margin({ right: 4, bottom: 8 })
          .onClick(() => {
            this.onPickProject(project.id);
          })
        }, (project: WorkspaceProject) => `${project.id}_${this.assocProjectId}`)
      }
      .width('100%')

      Row() {
        Text('关联主题')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_SUB)
        Blank()
        Text(this.displayTopics().length === 0 ? '还没有主题，可在「管理」中新建' : '记录会追加到所选主题')
          .fontSize(10)
          .fontColor(C_HINT)
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        Row() {
          Text('不关联')
            .layoutWeight(1)
            .fontSize(12)
            .fontColor(this.assocTopicId === 0 ? '#FFFFFF' : C_AMBER)
            .maxLines(1)
            .textAlign(TextAlign.Center)
        }
        .width('31.5%')
        .height(34)
        .padding({ left: 6, right: 6 })
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.assocTopicId === 0 ? C_AMBER : C_AMBER_SOFT)
        .borderRadius(12)
        .margin({ right: 4, bottom: 8 })
        .onClick(() => {
          this.onPickTopic(0);
        })
        ForEach(this.selectableTopics(), (topic: WorkspaceTopic) => {
          Row() {
            Text(topic.name)
              .layoutWeight(1)
              .fontSize(12)
              .fontColor(this.assocTopicId === topic.id ? '#FFFFFF' : C_AMBER)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
          }
          .width('31.5%')
          .height(34)
          .padding({ left: 6, right: 6 })
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.assocTopicId === topic.id ? C_AMBER : C_AMBER_SOFT)
          .borderRadius(12)
          .margin({ right: 4, bottom: 8 })
          .onClick(() => {
            this.onPickTopic(topic.id);
          })
        }, (topic: WorkspaceTopic) => `${topic.id}_${this.assocTopicId}`)
      }
      .width('100%')
    }
    .width('100%')
  }
}
