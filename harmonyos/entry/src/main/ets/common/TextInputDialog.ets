// [API 12+] 通用文本输入对话框（CustomDialog）
// 用于设置页「开发模型路径」、单品详情「放入临时位置」等输入场景。
import { promptAction } from '@kit.ArkUI';

@CustomDialog
export struct TextInputDialog {
  controller?: CustomDialogController;
  @Prop title: string = '';
  @Prop placeholder: string = '';
  @Prop initialText: string = '';
  onConfirm?: (text: string) => void;
  @State inputText: string = '';

  aboutToAppear(): void {
    this.inputText = this.initialText;
  }

  confirm(): void {
    const value: string = this.inputText.trim();
    if (value.length === 0) {
      promptAction.showToast({ message: '请输入内容' });
      return;
    }
    if (this.onConfirm !== undefined) {
      this.onConfirm(value);
    }
    if (this.controller !== undefined) {
      this.controller.close();
    }
  }

  cancel(): void {
    if (this.controller !== undefined) {
      this.controller.close();
    }
  }

  build() {
    Column({ space: 12 }) {
      Text(this.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor('#1A1A2E')

      TextInput({ placeholder: this.placeholder, text: this.inputText })
        .width('100%')
        .height(42)
        .fontSize(14)
        .backgroundColor('#F3F4F6')
        .borderRadius(8)
        .onChange((value: string) => {
          this.inputText = value;
        })

      Row({ space: 12 }) {
        Button('取消')
          .type(ButtonType.Capsule)
          .layoutWeight(1)
          .height(38)
          .fontSize(14)
          .backgroundColor('#F3F4F6')
          .fontColor('#4B5563')
          .onClick(() => {
            this.cancel();
          })
        Button('确定')
          .type(ButtonType.Capsule)
          .layoutWeight(1)
          .height(38)
          .fontSize(14)
          .backgroundColor('#6C5CE7')
          .fontColor('#FFFFFF')
          .onClick(() => {
            this.confirm();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(20)
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
  }
}
