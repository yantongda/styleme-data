// [API 12+] 单品详情页（Navigation destination）
// 对应原 Flutter item_detail_screen.dart。展示单品属性 + 穿着/洗涤统计 + 临时位置归位提醒。
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { DbHelper } from '../db/DbHelper';
import { WardrobeItem } from '../model/WardrobeItem';
import { FitLabels, PatternLabels, SeasonLabels } from '../common/Constants';
import { TextInputDialog } from '../common/TextInputDialog';
import { TempLocationService } from '../service/TempLocationService';

@Component
export struct ItemDetailPage {
  @Prop @Require @Watch('onIdChange') itemId: string = '';
  @State item: WardrobeItem | null = null;
  @Consume('pathStack') pathStack: NavPathStack;
  private context: common.UIAbilityContext | null = null;

  // 临时位置输入对话框（官方 CustomDialogController 模式）
  private tempDialogController: CustomDialogController = new CustomDialogController({
    builder: TextInputDialog({
      title: '放入临时位置',
      placeholder: '如：沙发、椅子上',
      onConfirm: (text: string) => {
        this.putToTemp(text);
      },
    }),
    alignment: DialogAlignment.Center,
    autoCancel: true,
  });

  onIdChange(): void {
    this.loadItem();
  }

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.loadItem();
  }

  async loadItem(): Promise<void> {
    if (this.context === null || this.itemId.length === 0) {
      return;
    }
    this.item = await DbHelper.getInstance().getWardrobeItem(this.context, this.itemId);
  }

  async markWorn(): Promise<void> {
    if (this.context === null || this.item === null) {
      return;
    }
    this.item.wearCount = this.item.wearCount + 1;
    const now = new Date();
    this.item.lastWornDate = `${now.getFullYear()}-${now.getMonth() + 1}-${now.getDate()}`;
    this.item.updatedAt = now.toISOString();
    await DbHelper.getInstance().updateWardrobeItem(this.context, this.item);
    promptAction.showToast({ message: '已记录一次穿着' });
  }

  async deleteItem(): Promise<void> {
    if (this.context === null || this.item === null) {
      return;
    }
    await DbHelper.getInstance().deleteWardrobeItem(this.context, this.item.id);
    this.pathStack.pop();
  }

  // 放入临时位置：记录 + 30 分钟后归位提醒
  async putToTemp(locationName: string): Promise<void> {
    if (this.context === null || this.item === null) {
      return;
    }
    const ok = await TempLocationService.putItemToTemp(this.context, this.item.id, locationName, 30 * 60);
    if (ok) {
      promptAction.showToast({ message: `已放入「${locationName}」，30 分钟后提醒归位` });
    } else {
      promptAction.showToast({ message: '请输入位置名称' });
    }
  }

  @Builder
  infoRow(label: string, value: string) {
    Row() {
      Text(label).fontSize(13).fontColor('#6B7280')
      Blank()
      Text(value).fontSize(13).fontColor('#1A1A2E').fontWeight(FontWeight.Medium)
    }
    .width('100%')
    .padding({ top: 6, bottom: 6 })
  }

  build() {
    NavDestination() {
      if (this.item === null) {
        Column() {
          LoadingProgress().width(32).height(32).color('#6C5CE7')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else {
        Column({ space: 12 }) {
          // 图片占位
          Stack() {
            Rect().width('100%').height(160).radius(12).fill('#EDE9FE')
            Text(this.item.name)
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor('#6C5CE7')
          }
          .width('100%')
          .height(160)

          // 属性卡
          Column() {
            this.infoRow('分类', this.item.category)
            if (this.item.subcategory.length > 0) {
              this.infoRow('细分', this.item.subcategory)
            }
            if (this.item.color.length > 0) {
              this.infoRow('颜色', this.item.color)
            }
            if (this.item.material.length > 0) {
              this.infoRow('材质', this.item.material)
            }
            if (this.item.fit.length > 0) {
              this.infoRow('版型', FitLabels.LABELS[this.item.fit] ?? this.item.fit)
            }
            if (this.item.pattern.length > 0) {
              this.infoRow('图案', PatternLabels.LABELS[this.item.pattern] ?? this.item.pattern)
            }
            if (this.item.season.length > 0) {
              this.infoRow('季节', SeasonLabels.LABELS[this.item.season] ?? this.item.season)
            }
            this.infoRow('穿着次数', `${this.item.wearCount}`)
            this.infoRow('洗涤次数', `${this.item.washCount}`)
          }
          .width('100%')
          .padding(14)
          .backgroundColor('#FFFFFF')
          .borderRadius(12)

          Row({ space: 12 }) {
            Button('记录穿着')
              .type(ButtonType.Capsule)
              .width('45%')
              .height(40)
              .fontSize(14)
              .backgroundColor('#6C5CE7')
              .onClick(() => {
                this.markWorn();
              })
            Button('删除单品')
              .type(ButtonType.Capsule)
              .width('45%')
              .height(40)
              .fontSize(14)
              .backgroundColor('#FEE2E2')
              .fontColor('#DC2626')
              .onClick(() => {
                this.deleteItem();
              })
          }
          .width('100%')

          Button('放入临时位置（归位提醒）')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(40)
            .fontSize(14)
            .backgroundColor('#EDE9FE')
            .fontColor('#6C5CE7')
            .onClick(() => {
              this.tempDialogController.open();
            })
        }
        .width('100%')
        .height('100%')
        .padding(16)
        .backgroundColor('#F7F7FB')
      }
    }
    .title('单品详情')
    .backgroundColor('#F7F7FB')
  }
}

export default ItemDetailPage
