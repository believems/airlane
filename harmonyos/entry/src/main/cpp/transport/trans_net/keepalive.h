#ifndef AIRLANETRANS_TRANS_NET_KEEPALIVE_H
#define AIRLANETRANS_TRANS_NET_KEEPALIVE_H

#include "net_syscall.h"
#include "trans_core/limits.h"

namespace airlanetrans {

/**
 * TCP keepalive 参数应用（idle 60s/interval 10s/count 3——死端检测兜底，
 * limits.h 单源钉值）。应用层 15s 停摆判定覆盖「对端活而不发」形态，
 * keepalive 覆盖「对端全死」形态，两者互补。
 */
inline int ApplyKeepalive(NetSyscall& sys, int fd) {
  return sys.SetKeepalive(fd, kKeepaliveIdleSecs, kKeepaliveIntervalSecs, kKeepaliveCount);
}

} // namespace airlanetrans

#endif // AIRLANETRANS_TRANS_NET_KEEPALIVE_H
