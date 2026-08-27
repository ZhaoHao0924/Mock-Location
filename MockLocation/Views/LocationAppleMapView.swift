import CoreLocation
import MapKit
import SwiftUI
import UIKit

private extension MapDisplayStyle {
    /// The only provider of the three with a native hybrid type.
    var appleMapType: MKMapType {
        switch self {
        case .standard:
            return .standard
        case .satellite:
            return .satellite
        case .hybrid:
            return .hybrid
        }
    }
}

/// 苹果地图 renders through MapKit and needs no API Key.
///
/// Unlike 高德 and 百度, nothing here goes through `ChinaCoordinateConverter`.
/// MapKit's coordinate API is WGS-84 — the same datum `CLLocationManager`
/// reports and the repository stores — and MapKit applies the mainland-China
/// display shift internally to its own tiles. Converting on this boundary would
/// shift every pin a second time.
struct LocationAppleMapView: UIViewRepresentable {
    let style: MapDisplayStyle
    @Binding var coordinate: GeoCoordinate
    @Binding var title: String

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> MKMapView {
        // A non-empty initialization frame: the first `setRegion` on a
        // zero-sized map view resolves its span against no viewport.
        let mapView = MKMapView(frame: UIScreen.main.bounds)
        mapView.delegate = context.coordinator
        mapView.showsCompass = false
        mapView.showsScale = false
        context.coordinator.register(mapView)
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(mapView, centerOnSelection: false)
    }

    static func dismantleUIView(_ mapView: MKMapView, coordinator: Coordinator) {
        mapView.delegate = nil
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: LocationAppleMapView

        private static let mapSelectionTitle = "地图选点"
        private static let pinReuseIdentifier = "MockLocationApplePin"
        /// Matches the initial zoom of the other two providers closely enough
        /// that switching sources does not jump scale.
        private static let initialSpanMeters: CLLocationDistance = 1_000

        private var annotation: MKPointAnnotation?
        private var displayedCoordinate: GeoCoordinate?
        /// The coordinate this map itself just published. While it is pending,
        /// the SwiftUI round-trip must not recenter: tapping near an edge would
        /// otherwise yank the view out from under the finger that just tapped.
        private var mapOriginCoordinate: GeoCoordinate?
        private weak var registeredMapView: MKMapView?

        init(parent: LocationAppleMapView) {
            self.parent = parent
        }

        func register(_ mapView: MKMapView) {
            registeredMapView = mapView
            attachGestures(to: mapView)
            mapView.mapType = parent.style.appleMapType
            if parent.coordinate.isValid {
                mapView.setRegion(
                    MKCoordinateRegion(
                        center: parent.coordinate.clCoordinate,
                        latitudinalMeters: Self.initialSpanMeters,
                        longitudinalMeters: Self.initialSpanMeters
                    ),
                    animated: false
                )
            }
            update(mapView, centerOnSelection: true)
        }

        func update(_ mapView: MKMapView, centerOnSelection: Bool) {
            guard registeredMapView === mapView else { return }
            // Applied before the coordinate guard: a mode switch must land even
            // when the current selection is unusable.
            mapView.mapType = parent.style.appleMapType
            guard parent.coordinate.isValid else { return }

            let selectionChanged = displayedCoordinate != parent.coordinate
            // Selections made on the map keep the camera where the user left
            // it. Selections arriving from search, favorites, coordinate entry
            // or a share still recenter, because their target may be off screen.
            let cameFromMap = mapOriginCoordinate == parent.coordinate
            if cameFromMap {
                mapOriginCoordinate = nil
            }
            let marker = annotation ?? MKPointAnnotation()
            marker.coordinate = parent.coordinate.clCoordinate
            marker.title = parent.title

            if annotation == nil {
                annotation = marker
                mapView.addAnnotation(marker)
            }

            // Assigning the center rather than a region keeps the user's zoom,
            // and stays unanimated like the other two providers so a recenter
            // never fights an in-progress pan.
            if centerOnSelection || (selectionChanged && !cameFromMap) {
                mapView.centerCoordinate = parent.coordinate.clCoordinate
            }
            displayedCoordinate = parent.coordinate
        }

        /// Single delivery point for every selection made on the map itself.
        /// Marking `mapOriginCoordinate` is what stops `update` from
        /// recentering on the way back through SwiftUI.
        private func publishFromMap(_ coordinate: CLLocationCoordinate2D) {
            guard CLLocationCoordinate2DIsValid(coordinate) else { return }

            let published = GeoCoordinate(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
            mapOriginCoordinate = published
            parent.coordinate = published
            parent.title = Self.mapSelectionTitle
        }

        // MARK: - Selection gestures

        /// MapKit exposes no tap-location delegate callback the way 高德 and 百度
        /// do, so tap-to-select and press-to-select are recognizers on the map.
        private func attachGestures(to mapView: MKMapView) {
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.delegate = self
            mapView.addGestureRecognizer(tap)

            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            longPress.delegate = self
            mapView.addGestureRecognizer(longPress)
        }

        @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let mapView = registeredMapView else { return }
            publishFromMap(mapView.convert(recognizer.location(in: mapView), toCoordinateFrom: mapView))
        }

        @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            // `.began` only: a long press fires repeatedly while held.
            guard recognizer.state == .began, let mapView = registeredMapView else { return }
            publishFromMap(mapView.convert(recognizer.location(in: mapView), toCoordinateFrom: mapView))
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            // A touch that starts on the pin belongs to MapKit's own selection
            // and drag handling; claiming it here would make the pin undraggable.
            var candidate = touch.view
            while let view = candidate {
                if view is MKAnnotationView { return false }
                candidate = view.superview
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // MapKit's pan/zoom recognizers must keep working alongside these.
            true
        }

        // MARK: - Annotations

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is MKPointAnnotation else { return nil }

            let identifier = Self.pinReuseIdentifier
            let pin: MKMarkerAnnotationView
            if let reused = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                as? MKMarkerAnnotationView {
                pin = reused
            } else {
                pin = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            }
            pin.annotation = annotation
            pin.canShowCallout = false
            pin.isDraggable = true
            pin.markerTintColor = .systemRed
            return pin
        }

        func mapView(
            _ mapView: MKMapView,
            annotationView view: MKAnnotationView,
            didChange newState: MKAnnotationView.DragState,
            fromOldState oldState: MKAnnotationView.DragState
        ) {
            // Publish only once the drag settles, not on every intermediate frame.
            guard newState == .ending, let dragged = view.annotation else { return }
            publishFromMap(dragged.coordinate)
        }
    }
}
