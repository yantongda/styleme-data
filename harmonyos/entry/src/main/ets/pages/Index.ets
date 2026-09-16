// [API 12+] 主容器：底部导航（首页/衣橱/设置）+ Navigation 路由栈
// 对应原 Flutter 的 IndexPage + go_router 路由。子页面通过 pathStack 跳转。
import { common } from '@kit.AbilityKit';
import { DbHelper } from '../db/DbHelper';
import { Prefs } from '../common/Prefs';
import HomePage from './Home';
import WardrobePage from './Wardrobe';
import SettingsPage from './Settings';
import ItemDetailPage from './ItemDetail';
import AddItemPage from './AddItem';
import CameraCapturePage from './CameraCapture';
import ZoneAnnotationPage from './ZoneAnnotation';

@Entry
@Component
struct Index {
  @Provide('pathStack') pathStack: NavPathStack = new NavPathStack();
  @State currentTab: number = 0;
  @State privacyAccepted: boolean = false;
  private context: common.UIAbilityContext | null = null;

  // 注册 Navigation 目标页面
  @Builder
  pageMap(name: string, param: object) {
    if (name === 'ItemDetail') {
      ItemDetailPage({ itemId: this.getParamString(param, 'id') })
    } else if (name === 'AddItem') {
      AddItemPage({})
    } else if (name === 'CameraCapture') {
      CameraCapturePage({})
    } else if (name === 'ZoneAnnotation') {
      ZoneAnnotationPage({})
    }
  }

  getParamString(param: object, key: string): string {
    const record = param as Record<string, Object>;
    return String(record[key] ?? '');
  }

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (this.context !== null) {
      Prefs.init(this.context);
      DbHelper.getInstance().getStore(this.context);
      this.checkPrivacy();
    }
  }

  // 首次启动隐私政策确认（与 Android 版一致）
  async checkPrivacy(): Promise<void> {
    const accepted = await Prefs.getBool('privacy_accepted', false);
    this.privacyAccepted = accepted;
    if (!accepted) {
      AlertDialog.show({
        title: '隐私协议',
        message: '欢迎使用 StyleMe 穿搭助手！\n\n' +
          '本应用为纯本地应用：所有数据仅存储在本机，无账号、无上传。\n' +
          '相机/麦克风/相册权限仅用于衣橱照片与语音交互，可随时在系统设置中关闭。\n\n' +
          '点击「同意」表示你已阅读并同意《隐私政策》（见设置页）。',
        primaryButton: {
          value: '同意',
          action: () => {
            this.acceptPrivacy();
          }
        },
        secondaryButton: {
          value: '不同意',
          action: () => {
            this.privacyAccepted = false;
          }
        },
        autoCancel: false,
      });
    }
  }

  async acceptPrivacy(): Promise<void> {
    this.privacyAccepted = true;
    await Prefs.putBool('privacy_accepted', true);
  }

  @Builder
  tabBarItem(icon: Resource, label: string, index: number) {
    Column() {
      Image(icon)
        .width(24)
        .height(24)
        .fillColor(this.currentTab === index ? '#6C5CE7' : '#9CA3AF')
      Text(label)
        .fontSize(11)
        .fontColor(this.currentTab === index ? '#6C5CE7' : '#9CA3AF')
        .margin({ top: 2 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Navigation(this.pathStack) {
      Tabs({ barPosition: BarPosition.End, index: this.currentTab }) {
        TabContent() {
          HomePage({})
        }
        .tabBar(this.tabBarItem($r('app.media.icon'), '首页', 0))

        TabContent() {
          WardrobePage({})
        }
        .tabBar(this.tabBarItem($r('app.media.icon'), '衣橱', 1))

        TabContent() {
          SettingsPage({})
        }
        .tabBar(this.tabBarItem($r('app.media.icon'), '设置', 2))
      }
      .onChange((index: number) => {
        this.currentTab = index;
      })
      .width('100%')
      .height('100%')
    }
    .navDestination(this.pageMap)
    .hideTitleBar(true)
    .width('100%')
    .height('100%')
  }
}
