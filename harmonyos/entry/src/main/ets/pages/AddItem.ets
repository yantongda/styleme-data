// [API 12+] 新增单品页（Navigation destination）
// 名称 + 分类 + 颜色 + 季节 + 图片（相册选图 / 相机拍摄）。
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { uuid } from '@kit.ArkTS';
import { DbHelper } from '../db/DbHelper';
import { WardrobeItem } from '../model/WardrobeItem';
import { MediaPickerService } from '../service/MediaPickerService';

@Component
export struct AddItemPage {
  @State itemName: string = '';
  @State category: string = 'top';
  @State colorName: string = '';
  @State season: string = 'all';
  @State imagePath: string = '';
  @Consume('pathStack') pathStack: NavPathStack;
  private context: common.UIAbilityContext | null = null;

  private categories: string[] = ['top', 'bottom', 'outer', 'dress', 'shoes', 'accessory', 'other'];
  private seasons: string[] = ['spring', 'summer', 'autumn', 'winter', 'all'];

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    // 相机拍照返回的路径（CameraCapture 写入 AppStorage）
    const camPath: string = AppStorage.get<string>('camera_result_path') ?? '';
    if (camPath.length > 0) {
      this.imagePath = camPath;
      AppStorage.setOrCreate('camera_result_path', '');
    }
  }

  async pickFromAlbum(): Promise<void> {
    if (this.context === null) {
      return;
    }
    const ts = Date.now();
    const path = await MediaPickerService.pickAndSave(this.context, `item_${ts}.jpg`);
    if (path.length > 0) {
      this.imagePath = path;
    }
  }

  openCamera(): void {
    this.pathStack.pushPathByName('CameraCapture', {});
  }

  async saveItem(): Promise<void> {
    if (this.context === null) {
      return;
    }
    if (this.itemName.trim().length === 0) {
      promptAction.showToast({ message: '请填写单品名称' });
      return;
    }
    const now = new Date();
    const item = new WardrobeItem();
    item.id = uuid.generateUUID();
    item.name = this.itemName.trim();
    item.category = this.category;
    item.color = this.colorName.trim();
    item.season = this.season;
    item.imagePath = this.imagePath;
    item.thumbPath = this.imagePath;
    item.createdAt = now.toISOString();
    item.updatedAt = now.toISOString();
    await DbHelper.getInstance().insertWardrobeItem(this.context, item);
    promptAction.showToast({ message: '已保存' });
    this.pathStack.pop();
  }

  @Builder
  chip(code: string, selected: boolean, onPick: () => void) {
    Text(code)
      .fontSize(13)
      .fontColor(selected ? '#FFFFFF' : '#4B5563')
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .backgroundColor(selected ? '#6C5CE7' : '#F3F4F6')
      .borderRadius(14)
      .onClick(onPick)
  }

  build() {
    NavDestination() {
      Column({ space: 14 }) {
        // 图片选择区
        Stack() {
          if (this.imagePath.length > 0) {
            Image(MediaPickerService.toFileUri(this.imagePath))
              .width('100%')
              .height(140)
              .objectFit(ImageFit.Cover)
              .borderRadius(12)
          } else {
            Column({ space: 6 }) {
              Text('+').fontSize(36).fontColor('#C4B5FD')
              Text('添加单品照片').fontSize(13).fontColor('#9CA3AF')
            }
            .width('100%')
            .height(140)
            .justifyContent(FlexAlign.Center)
            .backgroundColor('#F5F3FF')
            .borderRadius(12)
          }
        }
        .width('100%')
        .height(140)

        Row({ space: 10 }) {
          Button('相册选图')
            .type(ButtonType.Capsule)
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .backgroundColor('#EDE9FE')
            .fontColor('#6C5CE7')
            .onClick(() => {
              this.pickFromAlbum();
            })
          Button('相机拍摄')
            .type(ButtonType.Capsule)
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .backgroundColor('#6C5CE7')
            .fontColor('#FFFFFF')
            .onClick(() => {
              this.openCamera();
            })
        }
        .width('100%')

        TextInput({ placeholder: '单品名称（如 白色T恤）', text: this.itemName })
          .width('100%')
          .height(46)
          .fontSize(15)
          .onChange((value: string) => {
            this.itemName = value;
          })

        Column({ space: 6 }) {
          Text('分类').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1A1A2E')
            .alignSelf(ItemAlign.Start)
          Row({ space: 8 }) {
            ForEach(this.categories, (code: string) => {
              this.chip(code, this.category === code, () => {
                this.category = code;
              })
            }, (code: string) => code)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        TextInput({ placeholder: '颜色（如 白色）', text: this.colorName })
          .width('100%')
          .height(46)
          .fontSize(15)
          .onChange((value: string) => {
            this.colorName = value;
          })

        Column({ space: 6 }) {
          Text('季节').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1A1A2E')
            .alignSelf(ItemAlign.Start)
          Row({ space: 8 }) {
            ForEach(this.seasons, (code: string) => {
              this.chip(code, this.season === code, () => {
                this.season = code;
              })
            }, (code: string) => code)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Button('保存单品')
          .type(ButtonType.Capsule)
          .width('100%')
          .height(46)
          .fontSize(16)
          .backgroundColor('#6C5CE7')
          .margin({ top: 8 })
          .onClick(() => {
            this.saveItem();
          })

        Blank()
      }
      .width('100%')
      .height('100%')
      .padding(16)
      .backgroundColor('#F7F7FB')
    }
    .title('新增单品')
    .backgroundColor('#F7F7FB')
  }
}

export default AddItemPage
