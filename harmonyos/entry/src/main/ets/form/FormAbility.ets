/**
 * 服务卡片提供方（Form Kit，PocFormAbility 转正）：onAddForm 读 FormCardStore
 * 持久面回绑定数据并登记 formId；onUpdateForm（系统定时触发，30 分钟被动基频）
 * 读新值经 formProvider.updateForm 推送；onRemoveForm 销记。数据全部来自引擎
 * 快照持久面（FormCardStore，主进程 AppHost 关键事件写）——零演示种子。
 * 登记簿为进程内静态态：同进程时 AppHost 经 formIdList/pushToAll 主动推送；
 * 跨进程时登记簿空表退化 30 分钟基频+onAddForm 读持久面新值（P4 定档）。
 */
import FormExtensionAbility from '@ohos.app.form.FormExtensionAbility';
import { formBindingData, formProvider } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FormCardStore, FormCardData, zeroFormCardData, FORM_CARD_STORE_NAME } from '../store/FormCardStore';

const FORM_IDENTITY_KEY = 'ohos.extra.param.key.form_identity';
const LOG_DOMAIN = 0x0000;
const LOG_TAG = 'AirLaneForm';

export default class FormAbility extends FormExtensionAbility {
  private static formIds: Set<string> = new Set();

  /** 读卡片持久面（跨进程 preferences 同步读；异常回退零值形态不炸卡片）。 */
  private loadCardData(): FormCardData {
    try {
      const prefs: preferences.Preferences =
        preferences.getPreferencesSync(this.context, { name: FORM_CARD_STORE_NAME });
      const store: FormCardStore = new FormCardStore(prefs);
      return store.load();
    } catch (err) {
      hilog.error(LOG_DOMAIN, LOG_TAG, '卡片数据读取失败: %{public}s', (err as Error).message);
      return zeroFormCardData();
    }
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    let formId: string = '';
    const params: Record<string, Object> | undefined = want.parameters;
    if (params !== undefined) {
      const raw: Object | undefined = params[FORM_IDENTITY_KEY];
      if (raw !== undefined) {
        formId = String(raw);
      }
    }
    if (formId !== '') {
      FormAbility.formIds.add(formId);
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'onAddForm formId=%{public}s 登记=%{public}d',
      formId, FormAbility.formIds.size);
    return formBindingData.createFormBindingData(this.loadCardData());
  }

  onUpdateForm(formId: string): void {
    formProvider.updateForm(formId, formBindingData.createFormBindingData(this.loadCardData()))
      .then((): void => {
        hilog.info(LOG_DOMAIN, LOG_TAG, 'updateForm 推送成功 formId=%{public}s', formId);
      })
      .catch((err: Error): void => {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'updateForm 推送失败: %{public}s', err.message);
      });
  }

  onCastToNormalForm(formId: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'onCastToNormalForm formId=%{public}s', formId);
  }

  onRemoveForm(formId: string): void {
    FormAbility.formIds.delete(formId);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'onRemoveForm formId=%{public}s 登记=%{public}d',
      formId, FormAbility.formIds.size);
  }

  /** 同进程登记簿读面（AppHost 主进程推送消费；跨进程空表→退化基频）。 */
  static formIdList(): string[] {
    return Array.from(FormAbility.formIds);
  }

  /** 向全部已登记卡片推数据（同进程 formProvider.updateForm；返回推送张数）。 */
  static async pushToAll(data: FormCardData): Promise<number> {
    const ids: string[] = FormAbility.formIdList();
    let pushed: number = 0;
    for (const formId of ids) {
      await formProvider.updateForm(formId, formBindingData.createFormBindingData(data));
      pushed += 1;
    }
    return pushed;
  }
}
