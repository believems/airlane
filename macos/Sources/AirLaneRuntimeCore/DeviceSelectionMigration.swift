import Foundation

/// 菜单设备多选集合键迁移纯函数（启动读取口径）：v4 数组（当前键形态
/// ——归一化指纹/复合键）是事实源，非空即原样返回；v4 缺失或为空时回
/// 退 v3 数组（复合键旧形态，形态升级交启动迁移器按当前设备完成）；v3
/// 亦无时回退 v2 单选键（`selected_device_group_key_v2`）包单元素集合
/// ——`"broadcast"` 原样入集合（广播键是合法成员，不作特判）；三者皆
/// 无返回空数组。回写 v4 与清旧键的动作留给调用方（app 层启动迁移）。
public enum DeviceSelectionMigration {
    public static func migratedKeys(
        v4Value: [String]?,
        v3Value: [String]?,
        legacyValue: String?
    ) -> [String] {
        if let v4Value, !v4Value.isEmpty {
            return v4Value
        }
        if let v3Value, !v3Value.isEmpty {
            return v3Value
        }
        if let legacyValue {
            return [legacyValue]
        }
        return []
    }
}
