// [API 12+] 安全存储封装（对应原 Flutter flutter_secure_storage）
// 基于 AssetStoreKit：敏感项（如数据库密钥）存入系统安全槽位，
// 仅本应用可读，不上传不联网。
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'StyleMeAsset';

export class AssetStorage {
  // 保存/更新一个密钥
  static async put(key: string, value: string): Promise<void> {
    const map: asset.AssetMap = {
      [asset.Tag.SECRET_NAME]: key,
      [asset.Tag.SECRET_VALUE]: value,
      [asset.Tag.ACCESSIBILITY]: asset.Accessibility.DEVICE_FIRST_USE,
    };
    try {
      await asset.add(map);
      hilog.info(0x0000, TAG, 'asset add ok: %{public}s', key);
    } catch (err) {
      const e = err as BusinessError;
      if (e.code === 18000004) { // 已存在，先删后加（幂等更新）
        await AssetStorage.remove(key);
        await asset.add(map);
      } else {
        hilog.error(0x0000, TAG, 'asset add failed: %{public}d %{public}s', e.code, e.message);
        throw err;
      }
    }
  }

  // 读取密钥；不存在返回 null
  static async get(key: string): Promise<string | null> {
    const query: asset.AssetMap = {
      [asset.Tag.SECRET_NAME]: key,
      [asset.Tag.ACCESSIBILITY]: asset.Accessibility.DEVICE_FIRST_USE,
    };
    try {
      const results: Array<asset.AssetMap> = await asset.query(query);
      if (results.length === 0) {
        return null;
      }
      const value = results[0][asset.Tag.SECRET_VALUE];
      return String(value);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'asset query failed: %{public}d %{public}s', e.code, e.message);
      return null;
    }
  }

  static async remove(key: string): Promise<void> {
    const query: asset.AssetMap = {
      [asset.Tag.SECRET_NAME]: key,
    };
    try {
      await asset.remove(query);
    } catch (err) {
      const e = err as BusinessError;
      hilog.warn(0x0000, TAG, 'asset remove failed: %{public}d %{public}s', e.code, e.message);
    }
  }
}

// 常用密钥名（与原 flutter_secure_storage key 保持一致）
export class AssetKeys {
  static readonly DB_PASSWORD: string = 'styleme_db_password';
  static readonly PASSWORD_SALT: string = 'styleme_pwd_salt';
}
