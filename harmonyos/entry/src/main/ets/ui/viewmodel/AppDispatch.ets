/**
 * EngineRuntime dispatch 动作面消费别名（B 稿 §5 MVI：UI 事件→dispatch→引擎
 * 编排→事件驱动快照 refresh）。同步动作面同步返回或 void；addManualPeer 为
 * 异步网络动作单独归类（网络 IO 不混入同步面）。屏与 ViewModel 只认本消费
 * 别名，装配侧直接传引擎实例（ArkTS 名义类型：别名即引擎类型）。
 */
import { EngineRuntime } from '../../runtime/EngineRuntime';

export type AppDispatch = EngineRuntime;
