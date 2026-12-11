import Foundation

/// Single-constant brand configuration so finalizing the working title is a one-line change.
public enum AppBrand {
    public static let appName = "Vesper"
    public static let bundleIdentifier = "com.atelierastra.vesper"
    public static let clientVersion = "1.0.2"
    public static let tagline = "Self-hosted music & music videos"

    public static let defaultLanURL = "http://192.168.0.22:8096"
    public static let defaultTailscaleURL = "http://100.79.4.107:8096"
    public static let defaultStorageCapBytes: Int64 = 10 * 1024 * 1024 * 1024 // 10 GB
}
