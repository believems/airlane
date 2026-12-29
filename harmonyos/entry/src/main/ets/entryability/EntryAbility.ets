import { AbilityConstant, UIAbility, Want, Configuration } from '@kit.AbilityKit';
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
 * 判定与覆盖层恢复。系统深浅装配面：onWindowStageCreate 构造后直读
 * config.colorMode 注入（首帧 system 档深浅正确）；onConfigurationUpdate
 * 零过滤转发（触发源多元——语言/字号等同样回调，目的端幂等赋值覆盖无关触发）。
 * 沉浸式首帧装配：setWindowLayoutFullScreen(true)+系统栏透明底+主窗口句柄
 * 注入 AppHost（系统栏文字色单 owner 归装配侧，本处只做首帧装配）。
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
    // 系统深浅原值直传（DARK 判定统一在 AppHost.onSystemColorModeUpdate 内；
    // 持久档尚未加载，首帧按 system 档跟随系统深浅）
    host.onSystemColorModeUpdate(this.context.config.colorMode);
    host.bootstrap().then((): void => {
      const want: Want | null = this.pendingWant;
      if (want !== null) {
        this.pendingWant = null;
        host.handleWantRoute(want.parameters);
      }
    }).catch((err: Error): void => {
      hilog.error(DOMAIN, TAG, '引擎装配异常: %{public}s', err.message);
    });
    // 沉浸式首帧装配：布局铺全屏（内容延伸至状态栏/导航指示条底下，白边
    // 根因消除）+系统栏透明底；文字色决策归 AppHost 单 owner（bindMainWindow
    // 注入窗口句柄，effectiveColorMode 变化经装配侧驱动，本处不持色彩决策）
    windowStage.getMainWindow().then((win: window.Window): void => {
      win.setWindowLayoutFullScreen(true).catch((err: Error): void => {
        hilog.error(DOMAIN, TAG, '沉浸式布局设置失败: %{public}s', err.message);
      });
      const transparent: window.SystemBarProperties = {
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000'
      };
      win.setWindowSystemBarProperties(transparent).catch((err: Error): void => {
        hilog.error(DOMAIN, TAG, '系统栏透明底设置失败: %{public}s', err.message);
      });
      host.bindMainWindow(win);
    }).catch((err: Error): void => {
      hilog.error(DOMAIN, TAG, '主窗口获取失败: %{public}s', err.message);
    });
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content.');
    });
  }

  /** 配置变更零过滤转发（深浅/语言/字号等触发源多元如实直传——值不变幂等覆盖）。 */
  onConfigurationUpdate(newConfig: Configuration): void {
    const host: AppHost | null = this.host;
    if (host !== null) {
      host.onSystemColorModeUpdate(newConfig.colorMode);
    }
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
