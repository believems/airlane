import Foundation

/// 菜单设备多选集合 v3 键迁移纯函数：v3 数组（`selected_device_group_
/// keys_v3`）是事实源，非空即原样返回；v3 缺失或为空时回退旧 v2 单选键
/// （`selected_device_group_key_v2`）包单元素集合——`"broadcast"` 原样入
/// 集合（广播键是合法成员，不作特判）；两者皆无返回空数组。回写 v3 与
/// 清 v2 键的动作留给调用方（app 层启动迁移）。
public enum DeviceSelectionMigration {
    public static func migratedKeys(v3Value: [String]?, legacyValue: String?) -> [String] {
        if let v3Value, !v3Value.isEmpty {
            return v3Value
        }
        if let legacyValue {
            return [legacyValue]
        }
        return []
    }
}
