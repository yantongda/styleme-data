// [API 12+] 测试 Ability 的承载页面（DevEco 标准模板）
//
// 测试本身不依赖界面，这里只提供一个空白页作为 TestAbility 的窗口内容，
// 便于 DevEco 正常拉起并展示测试进度。
@Entry
@Component
struct Index {
  @State message: string = 'StyleMe ohosTest';

  build() {
    Column() {
      Text(this.message)
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }
}
