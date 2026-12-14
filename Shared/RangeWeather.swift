import Foundation

/// How far out of range, 0 in range up to 1: frost below the low limit
/// (full 30 below), heat above the high limit (full 80 above).
enum RangeWeather {
    static func frost(_ mgdl: Double, low: Double) -> Double {
        mgdl < low ? min(0.3 + (low - mgdl) / 30 * 0.7, 1) : 0
    }
    static func heat(_ mgdl: Double, high: Double) -> Double {
        mgdl > high ? min(0.3 + (mgdl - high) / 80 * 0.7, 1) : 0
    }
}
