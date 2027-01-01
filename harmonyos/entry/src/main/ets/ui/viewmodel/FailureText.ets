/**
 * S07 失败原因→界面文案键映射单源（host 可验）：内部原因码转用户可读文案的
 * 唯一映射面。settle_error（接收收尾落盘链异常——文件名过长/目录不可写/空间
 * 不足等写盘失败的收口码）→落盘失败提示键；其余原因返 ''＝调用方原样呈现
 * （透传诊断文本与已本地化超时文案不二次映射，诊断不丢失）——内部原因码
 * 完整保留于日志与历史详情。
 */

/**
 * 失败原因→文案键名：settle_error→done_fail_settle_error；其余返 ''（原样
 * 呈现）。
 */
export function failureTextKey(reason: string): string {
  if (reason === 'settle_error') {
    return 'done_fail_settle_error';
  }
  return '';
}
