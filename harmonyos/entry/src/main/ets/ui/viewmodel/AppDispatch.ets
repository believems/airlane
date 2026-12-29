/**
 * EngineRuntime dispatch 动作面消费别名（B 稿 §5 MVI：UI 事件→dispatch→引擎
 * 编排→事件驱动快照 refresh）。同步动作面同步返回或 void；addManualPeer/
 * rescan 为异步网络动作单独归类（网络 IO 不混入同步面；rescan=主动重扫
 * announce burst＋收尾 settled 抬序，S01 三刷新入口同源消费）。屏与
 * ViewModel 只认本消费别名，装配侧直接传引擎实例（ArkTS 名义类型：别名即
 * 引擎类型）。
 */
import { EngineRuntime } from '../../runtime/EngineRuntime';

export type AppDispatch = EngineRuntime;
