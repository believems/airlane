/**
 * 服务卡片数据持久面（preferences 'airlane_form_card' JSON 持久，跨进程可读）：
 * 主进程（AppHost）关键事件写+卡片进程（FormAbility）读。load 同步读（卡片
 * onAddForm 同步回绑定数据）；损坏回退零值形态（坏 JSON/null/非对象→在线数 0/
 * 最近摘要空串/速发三设备空）。prefs=null 内存态（host 兜底，load 返回当前内存
 * 值）。formCardDataOf 引擎快照投影纯函数（store 域 host 可测，AppHost 消费）：
 * 在线计数=peers.online 数、速发=收藏置顶在线前 3 截断（别名经 resolvedAlias）、
 * recent=history 最新两条「fileName·别名·终态」摘要（终态标签经注入解析器随应用
 * 偏好语言，缺省原始终态码——数据面零硬编码文案）。
 */
import { preferences } from '@kit.ArkData';
import { AppSnapshot, PeerView, resolvedAlias } from '../runtime/Snapshot';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';

export const FORM_CARD_STORE_NAME = 'airlane_form_card';
const FORM_CARD_KEY = 'airlane_form_card_data';
/** 速发目标上限（2×4 三列在线设备钮，A 稿 S14）。 */
const QUICK_SEND_LIMIT = 3;
/** 最近传输摘要条数（2×2 消费首条，2×4 消费两条，A 稿 S14）。 */
const RECENT_LIMIT = 2;

/** 卡片速发目标设备项（别名+指纹——速发钮回链 compose 目标键）。 */
export interface DeviceQuick {
  alias: string;
  fingerprint: string;
}

/**
 * 卡片数据载荷（2×2 消费 onlineCount/recent1；2×4 全量——键表经 formBindingData
 * LocalStorageProp 同名注入）。device1/2/3 空别名=无该速发目标（卡片省略钮）。
 */
export interface FormCardData {
  onlineCount: number;
  recent1: string;
  recent2: string;
  device1: DeviceQuick;
  device2: DeviceQuick;
  device3: DeviceQuick;
}

function emptyDevice(): DeviceQuick {
  const device: DeviceQuick = { alias: '', fingerprint: '' };
  return device;
}

/** 零值形态（无在线设备/无历史/无速发目标——卡片空态呈现源）。 */
export function zeroFormCardData(): FormCardData {
  const data: FormCardData = {
    onlineCount: 0,
    recent1: '',
    recent2: '',
    device1: emptyDevice(),
    device2: emptyDevice(),
    device3: emptyDevice()
  };
  return data;
}

/** 速发设备项解析：非对象回落空设备；alias/fingerprint 非字符串回落 ''。 */
function deviceOf(record: Record<string, Object>, key: string): DeviceQuick {
  const raw: Object | undefined = record[key];
  if (raw === null || raw === undefined || typeof raw !== 'object') {
    return emptyDevice();
  }
  const obj: Record<string, Object> = raw as Record<string, Object>;
  const aliasRaw: Object | undefined = obj['alias'];
  const fingerprintRaw: Object | undefined = obj['fingerprint'];
  const device: DeviceQuick = {
    alias: typeof aliasRaw === 'string' ? aliasRaw as string : '',
    fingerprint: typeof fingerprintRaw === 'string' ? fingerprintRaw as string : ''
  };
  return device;
}

/** 损坏恢复解析：null/坏 JSON/非对象→零值；合法字段逐项覆盖（非法值回落零值）。 */
export function parseFormCardData(json: string | null): FormCardData {
  const zero: FormCardData = zeroFormCardData();
  if (json === null) {
    return zero;
  }
  let parsed: Object;
  try {
    parsed = JSON.parse(json) as Object;
  } catch (err) {
    return zero;
  }
  if (parsed === null || typeof parsed !== 'object') {
    return zero;
  }
  const record: Record<string, Object> = parsed as Record<string, Object>;
  const onlineRaw: Object | undefined = record['onlineCount'];
  const recent1Raw: Object | undefined = record['recent1'];
  const recent2Raw: Object | undefined = record['recent2'];
  const data: FormCardData = {
    onlineCount: typeof onlineRaw === 'number' ? onlineRaw as number : 0,
    recent1: typeof recent1Raw === 'string' ? recent1Raw as string : '',
    recent2: typeof recent2Raw === 'string' ? recent2Raw as string : '',
    device1: deviceOf(record, 'device1'),
    device2: deviceOf(record, 'device2'),
    device3: deviceOf(record, 'device3')
  };
  return data;
}

/**
 * 引擎快照→卡片数据投影（纯组装，host 可测）：在线计数=online 数；速发=收藏
 * 置顶在线前 3 截断（在线收藏→在线其余，稳定序，别名经 resolvedAlias 备注名
 * 优先）；recent=history 收发混合按 finishedAtMs 降序最新两条「fileName·别名·
 * 终态」摘要。terminalLabelOf 终态标签解析器（AppHost 注入随应用偏好语言；
 * 缺省原始终态码——纯函数零设备 API 零硬编码文案）。
 */
export function formCardDataOf(snapshot: AppSnapshot,
  terminalLabelOf?: (state: string) => string): FormCardData {
  const labelOf: (state: string) => string = terminalLabelOf ?? ((state: string): string => state);
  let onlineCount: number = 0;
  const onlineFavorite: PeerView[] = [];
  const onlineRest: PeerView[] = [];
  for (const peer of snapshot.peers) {
    if (!peer.online) {
      continue;
    }
    onlineCount += 1;
    if (peer.favorite) {
      onlineFavorite.push(peer);
    } else {
      onlineRest.push(peer);
    }
  }
  const quick: PeerView[] = onlineFavorite.concat(onlineRest).slice(0, QUICK_SEND_LIMIT);
  const devices: DeviceQuick[] = [];
  for (const peer of quick) {
    const device: DeviceQuick = { alias: resolvedAlias(peer), fingerprint: peer.fingerprint };
    devices.push(device);
  }
  while (devices.length < QUICK_SEND_LIMIT) {
    devices.push(emptyDevice());
  }
  const sorted: HistoryEntryRecord[] = snapshot.history.slice();
  sorted.sort((a: HistoryEntryRecord, b: HistoryEntryRecord): number => b.finishedAtMs - a.finishedAtMs);
  const recent: string[] = [];
  for (const record of sorted.slice(0, RECENT_LIMIT)) {
    recent.push(`${record.fileName} · ${record.peerAlias} · ${labelOf(record.terminalState)}`);
  }
  const data: FormCardData = {
    onlineCount: onlineCount,
    recent1: recent.length > 0 ? recent[0] : '',
    recent2: recent.length > 1 ? recent[1] : '',
    device1: devices[0],
    device2: devices[1],
    device3: devices[2]
  };
  return data;
}

/**
 * 卡片数据持久壳：load 同步（getSync——卡片 onAddForm 同步回绑定数据）；save
 * 异步 put+flush（主进程关键事件写，跨进程卡片进程下次 open 读新值）。prefs=null
 * 内存态（host 兜底）。
 */
export class FormCardStore {
  private prefs: preferences.Preferences | null;
  private memoryValue: FormCardData = zeroFormCardData();

  constructor(prefs: preferences.Preferences | null) {
    this.prefs = prefs;
  }

  load(): FormCardData {
    const prefs: preferences.Preferences | null = this.prefs;
    if (prefs === null) {
      return this.memoryValue;
    }
    const raw: preferences.ValueType = prefs.getSync(FORM_CARD_KEY, '');
    return parseFormCardData(typeof raw === 'string' ? raw as string : null);
  }

  async save(data: FormCardData): Promise<void> {
    this.memoryValue = data;
    const prefs: preferences.Preferences | null = this.prefs;
    if (prefs === null) {
      return;
    }
    await prefs.put(FORM_CARD_KEY, JSON.stringify(data));
    await prefs.flush();
  }
}
