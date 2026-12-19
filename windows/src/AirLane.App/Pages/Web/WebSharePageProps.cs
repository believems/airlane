using LocalSendDotNet;

namespace AirLane.Pages.Web;

sealed record WebSharePageProps(
    LocalSendNode? Node,
    AppRuntimeState Runtime,
    AppSettings Settings,
    WebShareMode Mode,
    // Web 分享口令持久化入口（null=不可持久化，页面会话态照常）：启用时自动
    // 生成落盘、显式关闭清字段（存量迁移与关闭语义的写入通道）。
    Action<string?>? UpdateWebSharePin = null);
