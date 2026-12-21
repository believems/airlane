import FormExtensionAbility from '@ohos.app.form.FormExtensionAbility';
import { formBindingData, formProvider } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { PocLog } from '../PocLog';

const POC_FORM_IDENTITY_KEY = 'ohos.extra.param.key.form_identity';

/**
 * 卡片绑定数据（2x2/2x4 共用键表，LocalStorageProp 同名注入）：
 * 在线设备数 + 最近两条传输摘要 + 速发三设备名。PoC 静态演示数据。
 */
export interface PocFormData {
  onlineCount: number;
  recent1: string;
  recent2: string;
  device1: string;
  device2: string;
  device3: string;
}

export function makePocFormDemoData(): PocFormData {
  const data: PocFormData = {
    onlineCount: 2,
    recent1: 'demo.txt → ARM Mac · 已完成',
    recent2: 'photo.jpg → 手机 LocalSend · 已完成',
    device1: 'ARM Mac',
    device2: 'Windows PC',
    device3: '手机'
  };
  return data;
}

/**
 * 服务卡片提供方（Form Kit）：onAddForm 回绑定数据并登记 formId，
 * onUpdateForm（定时/系统触发）经 formProvider.updateForm 推数据，
 * onRemoveForm 销记，onCastToNormalForm 卡片转正打点。
 * 登记簿为进程内静态态：自检台「推送服务卡片数据」按钮经 pushDemoDataToAll
 * 主动向全部已登记卡片推演示数据（卡片扩展与主 Ability 同进程时有效）。
 */
export default class PocFormAbility extends FormExtensionAbility {
  private static formIds: Set<string> = new Set();

  onAddForm(want: Want): formBindingData.FormBindingData {
    let formId: string = '';
    const params: Record<string, Object> | undefined = want.parameters;
    if (params !== undefined) {
      const raw: Object | undefined = params[POC_FORM_IDENTITY_KEY];
      if (raw !== undefined) {
        formId = String(raw);
      }
    }
    if (formId !== '') {
      PocFormAbility.formIds.add(formId);
    }
    PocLog.append('form', `onAddForm formId=${formId} 登记=${PocFormAbility.formIds.size}`);
    return formBindingData.createFormBindingData(makePocFormDemoData());
  }

  onUpdateForm(formId: string): void {
    PocLog.append('form', `onUpdateForm formId=${formId}`);
    formProvider.updateForm(formId, formBindingData.createFormBindingData(makePocFormDemoData()))
      .then(() => {
        PocLog.append('form', `updateForm 推送成功 formId=${formId}`);
      })
      .catch((err: Error) => {
        PocLog.append('form', `updateForm 推送失败: ${err.message}`);
      });
  }

  onCastToNormalForm(formId: string): void {
    PocLog.append('form', `onCastToNormalForm formId=${formId}（卡片转正常态）`);
  }

  onRemoveForm(formId: string): void {
    PocFormAbility.formIds.delete(formId);
    PocLog.append('form', `onRemoveForm formId=${formId} 登记=${PocFormAbility.formIds.size}`);
  }

  static async pushDemoDataToAll(): Promise<number> {
    const ids: string[] = Array.from(PocFormAbility.formIds);
    if (ids.length === 0) {
      PocLog.append('form', '无已登记卡片（先在桌面添加 AirLane 卡片；登记簿为进程内态）');
      return 0;
    }
    let pushed: number = 0;
    for (const formId of ids) {
      await formProvider.updateForm(formId, formBindingData.createFormBindingData(makePocFormDemoData()));
      pushed += 1;
      PocLog.append('form', `自检台推送 formId=${formId}`);
    }
    return pushed;
  }
}
