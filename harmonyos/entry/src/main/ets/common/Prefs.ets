// [API 12+] 轻量本地存储（对应原 Flutter shared_preferences）
// 存放非敏感设置项：性能模式、语音开关、电商开关、开发模型路径等。
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export class Prefs {
  private static store_: preferences.Preferences | null = null;

  static async init(context: common.Context): Promise<void> {
    if (Prefs.store_ === null) {
      Prefs.store_ = await preferences.getPreferences(context, 'styleme_prefs');
    }
  }

  static async getString(key: string, def: string): Promise<string> {
    if (Prefs.store_ === null) {
      return def;
    }
    const v = await Prefs.store_.get(key, def);
    return String(v);
  }

  static async putString(key: string, value: string): Promise<void> {
    if (Prefs.store_ === null) {
      return;
    }
    await Prefs.store_.put(key, value);
    await Prefs.store_.flush();
  }

  static async getBool(key: string, def: boolean): Promise<boolean> {
    if (Prefs.store_ === null) {
      return def;
    }
    const v = await Prefs.store_.get(key, def);
    return v === true;
  }

  static async putBool(key: string, value: boolean): Promise<void> {
    if (Prefs.store_ === null) {
      return;
    }
    await Prefs.store_.put(key, value);
    await Prefs.store_.flush();
  }

  static async getNumber(key: string, def: number): Promise<number> {
    if (Prefs.store_ === null) {
      return def;
    }
    const v = await Prefs.store_.get(key, def);
    return Number(v);
  }

  static async putNumber(key: string, value: number): Promise<void> {
    if (Prefs.store_ === null) {
      return;
    }
    await Prefs.store_.put(key, value);
    await Prefs.store_.flush();
  }

  static async remove(key: string): Promise<void> {
    if (Prefs.store_ === null) {
      return;
    }
    await Prefs.store_.delete(key);
    await Prefs.store_.flush();
  }
}

// 常用 key（与原 Flutter SharedPreferences key 保持一致）
export class PrefKeys {
  static readonly DEV_MODEL_PATH: string = 'dev_model_path';
  static readonly PERFORMANCE_MODE: string = 'performance_mode';
  static readonly VOICE_GUIDE_ENABLED: string = 'voice_guide_enabled';
  static readonly RECOMMEND_SPEECH_ENABLED: string = 'recommend_speech_enabled';
  static readonly ECOMMERCE_ENABLED: string = 'ecommerce_enabled';
}
