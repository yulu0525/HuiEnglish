import { router, promptAction } from '@kit.ArkUI';
import { ApiClient, MeetingPerson, MeetingPersonRequest } from '../core/http/ApiClient';
import { MeetingFormats } from '../core/meeting/MeetingFormats';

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

const PERSON_COLORS: string[] = ['#1F6F5C', '#B9722A', '#3A6EA5', '#7A5AA6', '#9B3B2E', '#2F7F7A', '#A67C2E', '#5B6B7A'];

/**
 * 会议人员库：维护参与会议的成员（姓名、别名、备注、标识色），查看其已保存的声学特征样本数与关联会议数；
 * 人员样本来自会议详情中人工指定姓名（或自动识别）时保存的说话人特征，后续会议据此自动匹配并给出待确认候选。
 */
@Entry
@Component
struct MeetingPersonsPage {
  @State loading: boolean = true;
  @State error: string = '';
  @State persons: MeetingPerson[] = [];
  @State formOpen: boolean = false;
  @State editingId: number = 0;
  @State formName: string = '';
  @State formAlias: string = '';
  @State formNotes: string = '';
  @State formColor: string = PERSON_COLORS[0];
  @State saving: boolean = false;
  @State confirmDeleteId: number = 0;
  @State deleting: boolean = false;

  aboutToAppear(): void {
    this.load();
  }

  onPageShow(): void {
    this.load();
  }

  private async load(): Promise<void> {
    if (!ApiClient.isLoggedIn()) {
      this.loading = false;
      this.error = '请先登录后管理会议人员库';
      return;
    }
    this.error = '';
    try {
      this.persons = await ApiClient.listMeetingPersons();
    } catch (e) {
      const err: Error = e as Error;
      this.error = err.message.length > 0 ? err.message : '加载人员库失败，请稍后重试';
    } finally {
      this.loading = false;
    }
  }

  private errorText(e: Object): string {
    const err: Error = e as Error;
    if (err !== null && err !== undefined && err.message !== undefined && err.message.length > 0) {
      return err.message;
    }
    return '操作失败，请稍后重试';
  }

  private openCreate(): void {
    this.confirmDeleteId = 0;
    this.editingId = 0;
    this.formName = '';
    this.formAlias = '';
    this.formNotes = '';
    this.formColor = PERSON_COLORS[this.persons.length % PERSON_COLORS.length];
    this.formOpen = true;
  }

  private openEdit(person: MeetingPerson): void {
    this.confirmDeleteId = 0;
    this.editingId = person.id;
    this.formName = person.name;
    this.formAlias = person.alias;
    this.formNotes = person.notes;
    this.formColor = person.color.length > 0 ? person.color : PERSON_COLORS[0];
    this.formOpen = true;
  }

  private async savePerson(): Promise<void> {
    if (this.saving) {
      return;
    }
    const name: string = this.formName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: '请填写人员姓名' });
      return;
    }
    this.saving = true;
    try {
      const req: MeetingPersonRequest = {
        name: name,
        alias: this.formAlias.trim(),
        notes: this.formNotes.trim(),
        color: this.formColor
      };
      if (this.editingId > 0) {
        await ApiClient.updateMeetingPerson(this.editingId, req);
        promptAction.showToast({ message: '人员资料已更新' });
      } else {
        await ApiClient.createMeetingPerson(req);
        promptAction.showToast({ message: `已添加人员「${name}」` });
      }
      this.formOpen = false;
      this.editingId = 0;
      await this.load();
    } catch (e) {
      promptAction.showToast({ message: this.errorText(e as Object) });
    } finally {
      this.saving = false;
    }
  }

  private async deletePerson(person: MeetingPerson): Promise<void> {
    if (this.deleting) {
      return;
    }
    this.deleting = true;
    try {
      await ApiClient.deleteMeetingPerson(person.id);
      this.confirmDeleteId = 0;
      promptAction.showToast({ message: `已删除人员「${person.name}」` });
      await this.load();
    } catch (e) {
      promptAction.showToast({ message: this.errorText(e as Object) });
    } finally {
      this.deleting = false;
    }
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
          Text('会议人员库')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Blank()
          Text(this.formOpen ? '收起' : '＋ 新建人员')
            .fontSize(13)
            .fontColor(C_PRIMARY)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(12)
            .onClick(() => {
              if (this.formOpen) {
                this.formOpen = false;
                this.editingId = 0;
              } else {
                this.openCreate();
              }
            })
        }
        .width('100%')
        .padding({ top: 10 })

        Column({ space: 6 }) {
          Text('人员库与说话人识别')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_INK)
          Text('在会议详情中为说话人指定姓名（或确认候选）后，系统会保存该说话人在会议中的声学特征样本，并归入这里的人员。后续会议录音时，系统会先用声学特征匹配人员库给出候选姓名与相似度：相似度高时自动关联（仍需人工核对），存在疑惑时列为「待确认」由你确认或改选，不会仅依赖音色直接下结论。')
            .fontSize(12)
            .fontColor(C_SUB)
            .lineHeight(19)
          Text('人员可维护姓名、别名与备注；删除人员会解除其与会议说话人的关联并移除其声学特征样本，但不会删除会议原文与总结。')
            .fontSize(11)
            .fontColor(C_HINT)
            .lineHeight(18)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(14)
        .backgroundColor(C_AMBER_SOFT)
        .borderRadius(16)

        if (!ApiClient.isLoggedIn()) {
          Column({ space: 6 }) {
            Text('请先登录')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
            Text('登录后才能管理会议人员库与声学特征样本。')
              .fontSize(12)
              .fontColor(C_SUB)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(14)
          .backgroundColor(C_CARD)
          .borderRadius(16)
          .border({ width: 1, color: C_LINE })
        } else {
          if (this.formOpen) {
            this.PersonForm()
          }
          if (this.error.length > 0) {
            Column({ space: 6 }) {
              Text(this.error)
                .fontSize(12)
                .fontColor(C_DANGER)
                .lineHeight(18)
                .width('100%')
              Text('重试')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_PRIMARY)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(8)
                .onClick(() => {
                  this.load();
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(12)
            .backgroundColor(C_DANGER_SOFT)
            .borderRadius(12)
          }

          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text('人员列表')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_INK)
              Text(`${this.persons.length} 人`)
                .fontSize(12)
                .fontColor(C_SUB)
            }
            .width('100%')
            Text(this.loading ? '加载中…' : '刷新')
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(10)
              .onClick(() => {
                this.load();
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          if (!this.loading && this.persons.length === 0 && this.error.length === 0) {
            Column({ space: 6 }) {
              Text('还没有人员')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_INK)
              Text('可以在会议详情里为说话人标注姓名时直接新建人员，也可以点击右上角「＋ 新建人员」提前录入参会同事。')
                .fontSize(12)
                .fontColor(C_SUB)
                .lineHeight(19)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })
          }

          ForEach(this.persons, (person: MeetingPerson) => {
            Column({ space: 8 }) {
              Column({ space: 6 }) {
                Row({ space: 8 }) {
                  Circle({ width: 12, height: 12 })
                    .fill(person.color.length > 0 ? person.color : C_SUB)
                  Text(person.name)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(C_INK)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .width('100%')
                if (person.alias.length > 0) {
                  Text(`别名：${person.alias}`)
                    .fontSize(11)
                    .fontColor(C_PRIMARY)
                    .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    .backgroundColor(C_PRIMARY_SOFT)
                    .borderRadius(10)
                }
                Row({ space: 8 }) {
                  Text('编辑')
                    .fontSize(12)
                    .fontColor(C_PRIMARY)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .backgroundColor(C_PRIMARY_SOFT)
                    .borderRadius(10)
                    .onClick(() => {
                      this.openEdit(person);
                    })
                  Text('删除')
                    .fontSize(12)
                    .fontColor(C_DANGER)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .backgroundColor(C_DANGER_SOFT)
                    .borderRadius(10)
                    .onClick(() => {
                      this.confirmDeleteId = person.id;
                    })
                }
                .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)

              Text(`已保存声学特征样本 ${person.sampleCount} 个 · 关联会议 ${person.meetingCount} 场`)
                .fontSize(12)
                .fontColor(C_SUB)
                .width('100%')
              if (person.notes.length > 0) {
                Text(`备注：${person.notes}`)
                  .fontSize(12)
                  .fontColor(C_SUB)
                  .lineHeight(18)
                  .width('100%')
              }
              if (person.updatedAt !== undefined && person.updatedAt !== null && person.updatedAt.length > 0) {
                Text(`更新于 ${MeetingFormats.shortTime(person.updatedAt)}`)
                  .fontSize(11)
                  .fontColor(C_HINT)
                  .width('100%')
              }
              if (this.confirmDeleteId === person.id) {
                Column({ space: 8 }) {
                  Text(`确认删除「${person.name}」？其 ${person.sampleCount} 个声学特征样本会被移除，关联的会议说话人将解除关联，会议原文与总结保留。`)
                    .fontSize(11)
                    .fontColor(C_DANGER)
                    .lineHeight(17)
                    .width('100%')
                  Row({ space: 8 }) {
                    Button('取消')
                      .height(32)
                      .fontSize(12)
                      .fontColor(C_SUB)
                      .backgroundColor('#F1ECE1')
                      .borderRadius(10)
                      .onClick(() => {
                        this.confirmDeleteId = 0;
                      })
                    Button(this.deleting ? '删除中…' : '确认删除')
                      .height(32)
                      .fontSize(12)
                      .fontColor('#FFFFFF')
                      .backgroundColor(C_DANGER)
                      .borderRadius(10)
                      .enabled(!this.deleting)
                      .onClick(() => {
                        this.deletePerson(person);
                      })
                  }
                  .width('100%')
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .padding(10)
                .backgroundColor(C_DANGER_SOFT)
                .borderRadius(10)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_LINE })
          }, (person: MeetingPerson) => `p_${person.id}_${person.name}_${person.alias}_${person.notes}_${person.color}_${person.sampleCount}_${person.meetingCount}_${person.updatedAt}_${this.confirmDeleteId === person.id}`)
        }
        Text('')
          .height(14)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .scrollBar(BarState.Off)
  }

  @Builder
  PersonForm() {
    Column({ space: 10 }) {
      Text(this.editingId > 0 ? '编辑人员资料' : '新建人员')
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_INK)
        .width('100%')
      TextInput({ text: this.formName, placeholder: '姓名（必填，如：张伟）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .backgroundColor(C_INPUT)
        .borderRadius(10)
        .maxLength(80)
        .onChange((value: string) => {
          this.formName = value;
        })
      TextInput({ text: this.formAlias, placeholder: '别名（可选，如：老张）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .backgroundColor(C_INPUT)
        .borderRadius(10)
        .maxLength(120)
        .onChange((value: string) => {
          this.formAlias = value;
        })
      TextInput({ text: this.formNotes, placeholder: '备注（可选，如：产品经理 / 负责发布节奏）' })
        .height(40)
        .fontSize(13)
        .fontColor(C_INK)
        .backgroundColor(C_INPUT)
        .borderRadius(10)
        .maxLength(500)
        .onChange((value: string) => {
          this.formNotes = value;
        })
      Text('标识色（用于会议发言原文与说话人标记）')
        .fontSize(11)
        .fontColor(C_HINT)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(PERSON_COLORS, (color: string) => {
          Stack({ alignContent: Alignment.Center }) {
            Circle({ width: 26, height: 26 })
              .fill(color)
            if (this.formColor === color) {
              Circle({ width: 34, height: 34 })
                .fillOpacity(0)
                .stroke(color)
                .strokeWidth(2)
            }
          }
          .width(34)
          .height(34)
          .margin({ right: 6, bottom: 6 })
          .onClick(() => {
            this.formColor = color;
          })
        }, (color: string) => color)
      }
      .width('100%')

      Row({ space: 8 }) {
        Button(this.saving ? '保存中…' : (this.editingId > 0 ? '保存修改' : '添加人员'))
          .layoutWeight(1)
          .height(40)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor(C_PRIMARY)
          .borderRadius(12)
          .enabled(!this.saving)
          .onClick(() => {
            this.savePerson();
          })
        Button('取消')
          .height(40)
          .fontSize(13)
          .fontColor(C_SUB)
          .backgroundColor('#F1ECE1')
          .borderRadius(12)
          .onClick(() => {
            this.formOpen = false;
            this.editingId = 0;
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
  }
}

