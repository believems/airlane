using System.Security.Cryptography;

namespace AirLane.Services.WebShare;

/// <summary>
/// Web 分享口令生成器（WebSharePinDialog 重新生成与启用时自动生成共用）：
/// 无歧义字母表（无 0/O/1/I/l，无 URL 保留字符），4-16 位。
/// </summary>
internal static class WebSharePinGenerator
{
    internal const string Alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";

    public static string Generate(int length) =>
        RandomNumberGenerator.GetString(Alphabet, Math.Clamp(length, 4, 16));
}
