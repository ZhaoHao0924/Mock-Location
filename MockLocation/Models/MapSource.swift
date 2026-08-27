import Foundation

enum MapSource: CaseIterable, Hashable, Identifiable {
    case amap
    case baidu
    case apple

    var id: Self { self }

    /// Full provider name, used in diagnostics and error messages.
    var title: String {
        switch self {
        case .amap:
            return "高德地图"
        case .baidu:
            return "百度地图"
        case .apple:
            return "苹果地图"
        }
    }

    /// Two-character label for the segmented picker, where three full names
    /// would not fit on a narrow phone.
    var shortTitle: String {
        switch self {
        case .amap:
            return "高德"
        case .baidu:
            return "百度"
        case .apple:
            return "苹果"
        }
    }
}

/// The base-map mode, shared by all three providers.
///
/// Only 苹果地图 has a native hybrid type. Neither `MAMapType` nor `BMKMapType`
/// defines one: 高德 offers standard/satellite (plus night/navi/bus variants) and
/// 百度 offers none/standard/satellite. On both, 混合 is therefore satellite
/// imagery with the base map's label layer left on, and 卫星 is the same imagery
/// with it switched off — `MAMapView.isShowsLabels` and `BMKMapView.showMapPoi`
/// respectively. Each provider view maps this enum onto its own SDK.
enum MapDisplayStyle: CaseIterable, Hashable, Identifiable {
    case standard
    case satellite
    case hybrid

    var id: Self { self }

    var title: String {
        switch self {
        case .standard:
            return "标准"
        case .satellite:
            return "卫星"
        case .hybrid:
            return "混合"
        }
    }

    /// Whether the base map's own labels (road names, POI text) are drawn.
    var showsLabels: Bool {
        switch self {
        case .standard, .hybrid:
            return true
        case .satellite:
            return false
        }
    }
}
