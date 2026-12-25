import Foundation

/// 诊断输出脱敏：任何 token / session / 账号标识在打印前先过一遍这里。
public enum Redaction {
    /// "sk-ant-abcdef123456" -> "sk-a••••56"
    public static func mask(_ value: String) -> String {
        guard value.count > 8 else { return "••••" }
        return "\(value.prefix(4))••••\(value.suffix(2))"
    }

    /// 对诊断字典批量脱敏
    public static func maskDictionary(_ dict: [String: String]) -> [String: String] {
        dict.mapValues { mask($0) }
    }
}
