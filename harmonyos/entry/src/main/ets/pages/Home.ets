// [API 12+] 首页：欢迎 + 今日推荐（规则推荐）+ 语音播报
// 对应原 Flutter home_screen.dart（规则推荐兜底；LLM 文案生成待原生 llama 方案）。
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { DbHelper } from '../db/DbHelper';
import { WardrobeItem } from '../model/WardrobeItem';
import { WardrobeCategories } from '../common/Constants';
import { VoiceService } from '../service/VoiceService';

@Component
export struct HomePage {
  @State items: WardrobeItem[] = [];
  @State recommendTitles: string[] = [];
  @State loading: boolean = true;
  private context: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.loadItems();
  }

  async loadItems(): Promise<void> {
    if (this.context === null) {
      return;
    }
    const list = await DbHelper.getInstance().queryActiveItems(this.context);
    this.items = list;
    this.buildRecommendations(list);
    this.loading = false;
  }

  // 规则推荐：同季节 + 上装/下装/外套 搭配
  buildRecommendations(list: WardrobeItem[]): void {
    const titles: string[] = [];
    if (list.length >= 2) {
      const top = list.find((it: WardrobeItem) => it.category === WardrobeCategories.TOP);
      const bottom = list.find((it: WardrobeItem) => it.category === WardrobeCategories.BOTTOM);
      if (top !== undefined && bottom !== undefined) {
        titles.push(`${top.name} + ${bottom.name}`);
      }
    }
    if (titles.length === 0 && list.length > 0) {
      titles.push(`推荐：从 ${list.length} 件单品中挑出今日最佳组合`);
    }
    this.recommendTitles = titles;
  }

  @Builder
  recommendationCard(title: string, index: number) {
    Row() {
      Column({ space: 4 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1A1A2E')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`今日搭配 ${index + 1}`)
          .fontSize(12)
          .fontColor('#6B7280')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('🔊 播报')
        .fontSize(13)
        .fontColor('#6C5CE7')
    }
    .width('100%')
    .padding(14)
    .backgroundColor('#F5F3FF')
    .borderRadius(12)
    .margin({ bottom: 10 })
    .onClick(() => {
      this.speakRecommendation(title);
    })
  }

  // 语音播报推荐文案（本地 TTS，零网络）
  async speakRecommendation(title: string): Promise<void> {
    const text = `今日推荐：${title}。希望你喜欢这套搭配！`;
    const ok = await VoiceService.speak(text);
    if (!ok) {
      promptAction.showToast({ message: '语音播报启动失败' });
    }
  }

  build() {
    Column({ space: 12 }) {
      // 顶部欢迎区
      Column({ space: 4 }) {
        Text('早上好 👋')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor('#1A1A2E')
        Text('今天也要穿得好看')
          .fontSize(14)
          .fontColor('#6B7280')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ top: 24, bottom: 12 })

      // 统计卡片
      Row() {
        Text('在柜单品')
          .fontSize(13)
          .fontColor('#6B7280')
        Blank()
        Text(`${this.items.length}`)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor('#6C5CE7')
        Text(' 件')
          .fontSize(13)
          .fontColor('#6B7280')
      }
      .width('100%')
      .padding(16)
      .backgroundColor('#FFFFFF')
      .borderRadius(12)
      .border({ width: 1, color: '#EDE9FE' })

      // 今日推荐
      Text('今日推荐')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor('#1A1A2E')
        .alignSelf(ItemAlign.Start)

      if (this.loading) {
        LoadingProgress().width(32).height(32).color('#6C5CE7')
      } else if (this.recommendTitles.length === 0) {
        Text('衣橱还比较空，先去添加几件单品吧')
          .fontSize(13)
          .fontColor('#9CA3AF')
          .margin({ top: 24 })
      } else {
        ForEach(this.recommendTitles, (title: string, index: number) => {
          this.recommendationCard(title, index)
        }, (title: string, index: number) => `${title}_${index}`)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .backgroundColor('#F7F7FB')
  }
}

export default HomePage
