const POC_LOG_LIMIT = 200;

/**
 * PoC 自检台日志环（内存态）：tag 分域、时间戳前缀、单监听者直推 UI。
 */
export class PocLog {
  private static lines: string[] = [];
  private static listener: ((line: string) => void) | null = null;

  static append(tag: string, message: string): void {
    const now = new Date();
    const stamp = `${now.getHours().toString().padStart(2, '0')}:` +
      `${now.getMinutes().toString().padStart(2, '0')}:` +
      `${now.getSeconds().toString().padStart(2, '0')}`;
    const line = `[${stamp}][${tag}] ${message}`;
    PocLog.lines.push(line);
    if (PocLog.lines.length > POC_LOG_LIMIT) {
      PocLog.lines.splice(0, PocLog.lines.length - POC_LOG_LIMIT);
    }
    const listener = PocLog.listener;
    if (listener !== null) {
      listener(line);
    }
  }

  static snapshot(): string[] {
    return PocLog.lines.slice();
  }

  static setListener(listener: ((line: string) => void) | null): void {
    PocLog.listener = listener;
  }
}
