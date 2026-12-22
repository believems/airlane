import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { AppHost } from '../ui/AppHost';

const DOMAIN = 0x0000;
const TAG = 'AirLane';

/**
 * 产品入口：onWindowStageCreate 组装 AppHost（identity 装载+EngineRuntime.start
 * 后台执行不阻塞 loadContent 首帧）+Index 挂载；onNewWant 回链分发（通知/实况窗/
 * 卡片点击/系统分享回链 want.parameters→AppHost 导航意图 S05/S06/S02/S04 compose
 * 预置，冷启动回链经 pendingWant 待装配就绪后补消费——冷热两路同入 NavIntent
 * 单源）；onForeground/onBackground 前后台桥供 NotifyGateway 前台/后台通知形态
 * 判定与覆盖层恢复。
 */
export default class EntryAbility extends UIAbility {
  private host: AppHost | null = null;
  private pendingWant: Want | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // 冷启动回链（通知/实况窗拉起）：装配就绪后补消费
    this.pendingWant = want;
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    const host: AppHost | null = this.host;
    if (host !== null) {
      host.handleWantRoute(want.parameters);
    } else {
      this.pendingWant = want;
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    const host: AppHost = new AppHost(this.context);
    this.host = host;
    AppHost.mount(host);
    host.bootstrap().then((): void => {
      const want: Want | null = this.pendingWant;
      if (want !== null) {
        this.pendingWant = null;
        host.handleWantRoute(want.parameters);
      }
    }).catch((err: Error): void => {
      hilog.error(DOMAIN, TAG, '引擎装配异常: %{public}s', err.message);
    });
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content.');
    });
  }

  onWindowStageDestroy(): void {
    const host: AppHost | null = this.host;
    if (host !== null) {
      host.dispose();
    }
  }

  onForeground(): void {
    const host: AppHost | null = this.host;
    if (host !== null) {
      host.setForeground(true);
    }
  }

  onBackground(): void {
    const host: AppHost | null = this.host;
    if (host !== null) {
      host.setForeground(false);
    }
  }
}
