// [API 12+] 位置指引：家具照片 + 分区标注（对应原 Flutter zone_annotation_screen.dart）
// 简化版流程：选家具照片 → 保存 storage_furniture → 点击照片记录分区（归一化坐标 0..1）→ 存 storage_zone。
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { DbHelper } from '../db/DbHelper';
import { StorageFurniture, StorageZone } from '../model/StorageModels';
import { MediaPickerService } from '../service/MediaPickerService';

@Component
export struct ZoneAnnotationPage {
  @State furnitureList: StorageFurniture[] = [];
  @State currentFurniture: StorageFurniture | null = null;
  @State zones: StorageZone[] = [];
  @State imageWidth: number = 0;
  @State imageHeight: number = 0;
  @Consume('pathStack') pathStack: NavPathStack;
  private context: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.loadFurniture();
  }

  async loadFurniture(): Promise<void> {
    if (this.context === null) {
      return;
    }
    this.furnitureList = await DbHelper.getInstance().queryFurniture(this.context);
    if (this.furnitureList.length > 0) {
      this.selectFurniture(this.furnitureList[0]);
    }
  }

  async selectFurniture(f: StorageFurniture): Promise<void> {
    this.currentFurniture = f;
    if (this.context !== null) {
      this.zones = await DbHelper.getInstance().queryZonesByFurniture(this.context, f.id);
    }
  }

  // 从相册选家具照片并新增
  async addFurniture(): Promise<void> {
    if (this.context === null) {
      return;
    }
    const ts = Date.now();
    const path = await MediaPickerService.pickAndSave(this.context, `furniture_${ts}.jpg`);
    if (path.length === 0) {
      return;
    }
    const now = new Date();
    const f = new StorageFurniture();
    f.id = `${ts}`;
    f.name = `家具 ${this.furnitureList.length + 1}`;
    f.type = 'wardrobe';
    f.photoPath = path;
    f.createdAt = now.toISOString();
    f.updatedAt = now.toISOString();
    await DbHelper.getInstance().insertFurniture(this.context, f);
    await this.loadFurniture();
  }

  // 点击照片：以点击点为中心生成分区
  async addZoneAt(x: number, y: number): Promise<void> {
    if (this.context === null || this.currentFurniture === null) {
      return;
    }
    if (this.imageWidth <= 0 || this.imageHeight <= 0) {
      return;
    }
    const nx = Math.min(Math.max(x / this.imageWidth, 0), 1);
    const ny = Math.min(Math.max(y / this.imageHeight, 0), 1);
    const ts = Date.now();
    const now = new Date();
    const z = new StorageZone();
    z.id = `${ts}`;
    z.furnitureId = this.currentFurniture.id;
    z.zoneName = `分区 ${this.zones.length + 1}`;
    z.zoneType = 'shelf';
    z.x1 = Math.max(nx - 0.05, 0);
    z.y1 = Math.max(ny - 0.05, 0);
    z.x2 = Math.min(nx + 0.05, 1);
    z.y2 = Math.min(ny + 0.05, 1);
    z.sortOrder = this.zones.length;
    z.createdAt = now.toISOString();
    z.updatedAt = now.toISOString();
    await DbHelper.getInstance().insertZone(this.context, z);
    this.zones = await DbHelper.getInstance().queryZonesByFurniture(this.context, this.currentFurniture.id);
    promptAction.showToast({ message: `已标注：${z.zoneName}` });
  }

  @Builder
  zoneTag(z: StorageZone) {
    // 以归一化坐标渲染小标记（叠加在照片上方）
    Stack() {
      Text(z.zoneName)
        .fontSize(10)
        .fontColor('#FFFFFF')
        .padding({ left: 4, right: 4, top: 2, bottom: 2 })
        .backgroundColor('#6C5CE7')
        .borderRadius(4)
    }
    .position({
      x: (z.x1 + z.x2) / 2 * this.imageWidth,
      y: (z.y1 + z.y2) / 2 * this.imageHeight,
    })
  }

  build() {
    NavDestination() {
      Column({ space: 10 }) {
        // 家具切换
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.furnitureList, (f: StorageFurniture) => {
              Text(f.name)
                .fontSize(12)
                .fontColor(this.currentFurniture !== null && this.currentFurniture.id === f.id ? '#FFFFFF' : '#4B5563')
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .backgroundColor(this.currentFurniture !== null && this.currentFurniture.id === f.id ? '#6C5CE7' : '#F3F4F6')
                .borderRadius(12)
                .onClick(() => {
                  this.selectFurniture(f);
                })
            }, (f: StorageFurniture) => f.id)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .width('100%')

        // 照片 + 分区标注
        if (this.currentFurniture === null) {
          Column({ space: 8 }) {
            Text('还没有家具照片')
              .fontSize(14)
              .fontColor('#6B7280')
            Text('点击下方按钮从相册选择衣柜/鞋柜照片')
              .fontSize(12)
              .fontColor('#9CA3AF')
          }
          .width('100%')
          .margin({ top: 60 })
        } else {
          Stack({ alignContent: Alignment.TopStart }) {
            Image(MediaPickerService.toFileUri(this.currentFurniture.photoPath))
              .width('100%')
              .objectFit(ImageFit.Contain)
              .onAreaChange((_oldValue: Area, newValue: Area) => {
                this.imageWidth = newValue.width;
                this.imageHeight = newValue.height;
              })
              .onClick((event: ClickEvent) => {
                this.addZoneAt(event.localX, event.localY);
              })

            ForEach(this.zones, (z: StorageZone) => {
              this.zoneTag(z)
            }, (z: StorageZone) => z.id)
          }
          .width('100%')
          .height(360)
          .backgroundColor('#FFFFFF')
          .borderRadius(12)
          .clip(true)
        }

        Button('从相册选择家具照片')
          .type(ButtonType.Capsule)
          .width('100%')
          .height(44)
          .fontSize(15)
          .backgroundColor('#6C5CE7')
          .margin({ top: 8 })
          .onClick(() => {
            this.addFurniture();
          })

        Blank()
      }
      .width('100%')
      .height('100%')
      .padding(16)
      .backgroundColor('#F7F7FB')
    }
    .title('位置标注')
    .backgroundColor('#F7F7FB')
  }
}

export default ZoneAnnotationPage
