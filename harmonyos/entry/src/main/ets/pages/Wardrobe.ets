// [API 12+] 衣橱列表：分类筛选 + 语音搜索 + LazyForEach + 点击进详情
// 对应原 Flutter wardrobe_screen.dart（加入语音搜索能力）。
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { DbHelper } from '../db/DbHelper';
import { WardrobeItem } from '../model/WardrobeItem';
import { WardrobeCategories } from '../common/Constants';
import { VoiceService } from '../service/VoiceService';
import { PermissionService } from '../service/PermissionService';

// LazyForEach 数据源
class WardrobeDataSource implements IDataSource {
  private items: WardrobeItem[] = [];
  private listeners: DataChangeListener[] = [];

  update(list: WardrobeItem[]): void {
    this.items = list;
    for (const listener of this.listeners) {
      listener.onDataReloaded();
    }
  }

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): WardrobeItem {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.push(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }
}

@Component
export struct WardrobePage {
  @State allItems: WardrobeItem[] = [];
  @State currentCategory: string = WardrobeCategories.ALL;
  @State keyword: string = '';
  @State listening: boolean = false;
  private dataSource: WardrobeDataSource = new WardrobeDataSource();
  @Consume('pathStack') pathStack: NavPathStack;
  private context: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.loadItems();
  }

  aboutToDisappear(): void {
    if (this.listening) {
      VoiceService.releaseAsr();
    }
  }

  async loadItems(): Promise<void> {
    if (this.context === null) {
      return;
    }
    const list = await DbHelper.getInstance().queryActiveItems(this.context);
    this.allItems = list;
    this.applyFilter();
  }

  applyFilter(): void {
    let filtered: WardrobeItem[] = this.allItems;
    if (this.currentCategory !== WardrobeCategories.ALL) {
      filtered = filtered.filter((it: WardrobeItem) => it.category === this.currentCategory);
    }
    const kw = this.keyword.trim();
    if (kw.length > 0) {
      filtered = filtered.filter((it: WardrobeItem) =>
        it.name.includes(kw) || it.color.includes(kw) || it.category.includes(kw));
    }
    this.dataSource.update(filtered);
  }

  // 语音搜索：按住识别，结果填入关键字
  async startVoiceSearch(): Promise<void> {
    if (this.context === null) {
      return;
    }
    const granted = await PermissionService.requestMicrophone(this.context);
    if (!granted) {
      promptAction.showToast({ message: '需要麦克风权限' });
      return;
    }
    this.listening = true;
    promptAction.showToast({ message: '请说出要搜索的单品…' });
    const ok = await VoiceService.startListening((text: string) => {
      this.keyword = text.trim();
      this.applyFilter();
    }, () => {
      this.listening = false;
    });
    if (!ok) {
      this.listening = false;
      promptAction.showToast({ message: '语音识别启动失败' });
    }
  }

  async stopVoiceSearch(): Promise<void> {
    if (this.listening) {
      await VoiceService.stopListening(() => {
        this.listening = false;
      });
    }
  }

  @Builder
  categoryChip(code: string, label: string) {
    Text(label)
      .fontSize(13)
      .fontColor(this.currentCategory === code ? '#FFFFFF' : '#4B5563')
      .padding({ left: 14, right: 14, top: 6, bottom: 6 })
      .backgroundColor(this.currentCategory === code ? '#6C5CE7' : '#F3F4F6')
      .borderRadius(16)
      .onClick(() => {
        this.currentCategory = code;
        this.applyFilter();
      })
  }

  @Builder
  itemCard(item: WardrobeItem) {
    Row({ space: 12 }) {
      Stack() {
        Rect().width(56).height(56).radius(8).fill('#EDE9FE')
        Text(this.firstChar(item.name))
          .fontSize(20)
          .fontColor('#6C5CE7')
      }
      .width(56)
      .height(56)

      Column({ space: 4 }) {
        Text(item.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1A1A2E')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.itemMeta(item))
          .fontSize(12)
          .fontColor('#6B7280')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(12)
    .backgroundColor('#FFFFFF')
    .borderRadius(12)
    .margin({ bottom: 8 })
    .onClick(() => {
      this.pathStack.pushPathByName('ItemDetail', { id: item.id });
    })
  }

  firstChar(name: string): string {
    if (name.length === 0) {
      return '衣';
    }
    return name.substring(0, 1);
  }

  itemMeta(item: WardrobeItem): string {
    const parts: string[] = [];
    if (item.color.length > 0) {
      parts.push(item.color);
    }
    if (item.subcategory.length > 0) {
      parts.push(item.subcategory);
    }
    if (parts.length === 0) {
      return '未填写详情';
    }
    return parts.join(' · ');
  }

  build() {
    Column({ space: 10 }) {
      Text('我的衣橱')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor('#1A1A2E')
        .alignSelf(ItemAlign.Start)
        .margin({ top: 8 })

      // 搜索 + 语音
      Row({ space: 8 }) {
        Search({ value: this.keyword, placeholder: '搜索单品名称/颜色' })
          .layoutWeight(1)
          .height(40)
          .backgroundColor('#FFFFFF')
          .borderRadius(8)
          .onChange((value: string) => {
            this.keyword = value;
            this.applyFilter();
          })
          .onSubmit(() => {
            this.applyFilter();
          })

        Button(this.listening ? '松开' : '🎤')
          .type(ButtonType.Capsule)
          .width(64)
          .height(40)
          .fontSize(15)
          .backgroundColor(this.listening ? '#DC2626' : '#6C5CE7')
          .fontColor('#FFFFFF')
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Down && !this.listening) {
              this.startVoiceSearch();
            } else if (event.type === TouchType.Up && this.listening) {
              this.stopVoiceSearch();
            }
          })
      }
      .width('100%')

      // 分类筛选
      Scroll() {
        Row({ space: 8 }) {
          this.categoryChip(WardrobeCategories.ALL, WardrobeCategories.LABELS[WardrobeCategories.ALL])
          this.categoryChip(WardrobeCategories.TOP, WardrobeCategories.LABELS[WardrobeCategories.TOP])
          this.categoryChip(WardrobeCategories.BOTTOM, WardrobeCategories.LABELS[WardrobeCategories.BOTTOM])
          this.categoryChip(WardrobeCategories.OUTER, WardrobeCategories.LABELS[WardrobeCategories.OUTER])
          this.categoryChip(WardrobeCategories.DRESS, WardrobeCategories.LABELS[WardrobeCategories.DRESS])
          this.categoryChip(WardrobeCategories.SHOES, WardrobeCategories.LABELS[WardrobeCategories.SHOES])
          this.categoryChip(WardrobeCategories.ACCESSORY, WardrobeCategories.LABELS[WardrobeCategories.ACCESSORY])
        }
        .scrollable(ScrollDirection.Horizontal)
      }
      .scrollable(ScrollDirection.Horizontal)
      .width('100%')

      // 列表
      if (this.dataSource.totalCount() === 0) {
        Column({ space: 8 }) {
          Text('没有符合条件的单品')
            .fontSize(15)
            .fontColor('#6B7280')
          Text('点击右上角 + 录入，或说「白色T恤」试试语音搜索')
            .fontSize(12)
            .fontColor('#9CA3AF')
        }
        .width('100%')
        .margin({ top: 60 })
      } else {
        List({ space: 8 }) {
          LazyForEach(this.dataSource, (item: WardrobeItem) => {
            ListItem() {
              this.itemCard(item)
            }
          }, (item: WardrobeItem) => item.id)
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .backgroundColor('#F7F7FB')
    .overlay(alignment: Alignment.TopEnd) {
      Button('+')
        .type(ButtonType.Circle)
        .width(44)
        .height(44)
        .backgroundColor('#6C5CE7')
        .fontSize(22)
        .fontColor('#FFFFFF')
        .margin({ top: 8, right: 16 })
        .onClick(() => {
          this.pathStack.pushPathByName('AddItem', {});
        })
    }
  }
}

export default WardrobePage
