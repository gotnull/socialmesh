// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:math' as math;

import 'package:flutter/widgets.dart' show EdgeInsets;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

// flutter_map's Crs.checkLatLng throws when a Marker's point is non-finite,
// which crashes the entire MarkerLayer build. Filter at construction.
// See: https://github.com/fleaflet/flutter_map/issues/2178
LatLng? safeLatLng(num? lat, num? lng) {
  if (lat == null || lng == null) return null;
  final dLat = lat.toDouble();
  final dLng = lng.toDouble();
  if (!dLat.isFinite || !dLng.isFinite) return null;
  if (dLat < -90.0 || dLat > 90.0) return null;
  if (dLng < -180.0 || dLng > 180.0) return null;
  return LatLng(dLat, dLng);
}

bool isFiniteLatLng(LatLng? p) {
  if (p == null) return false;
  return p.latitude.isFinite &&
      p.longitude.isFinite &&
      p.latitude >= -90.0 &&
      p.latitude <= 90.0 &&
      p.longitude >= -180.0 &&
      p.longitude <= 180.0;
}

List<Marker> finiteMarkers(Iterable<Marker> markers) {
  return markers.where((m) => isFiniteLatLng(m.point)).toList(growable: false);
}

// True when a camera pose (center + zoom) is safe to project. flutter_map's
// pinch pipeline can commit a non-finite pose through its internal moveRaw -
// a math.log(scale) overflow when the gesture's scale term reaches <= 0 -
// which bypasses safeMove entirely. Map surfaces watching onPositionChanged
// use this to detect that pose and snap the camera back to the last finite
// one before the crashing tile/marker projection runs.
bool isFiniteCameraPose(LatLng? center, double zoom) =>
    isFiniteLatLng(center) && zoom.isFinite;

// Tile-update transformer for every TileLayer in the app. A TileUpdateEvent
// carries a snapshot of the camera taken at emission time, so an event
// emitted while the camera held a non-finite pose still reaches
// TileRangeCalculator (and throws in Crs.checkLatLng) even after the
// onPositionChanged snap-back has restored the camera. Dropping the event
// here is safe: the snap-back move emits a fresh event with a finite camera
// that triggers the tile load instead. Also replicates the default
// ignoreTapEvents behaviour, which this transformer replaces on TileLayer.
final TileUpdateTransformer finiteCameraTileUpdateTransformer =
    TileUpdateTransformer.fromHandlers(
      handleData: (event, sink) {
        if (event.wasTriggeredByTap()) return;
        // Both the raw camera snapshot and the (possibly overridden) load
        // center/zoom feed tile range projection; either being non-finite
        // throws.
        if (!isFiniteCameraPose(event.camera.center, event.camera.zoom)) {
          return;
        }
        if (!isFiniteCameraPose(event.center, event.zoom)) return;
        sink.add(event);
      },
    );

// Build LatLngBounds.fromPoints only from finite points. Returns null when
// nothing finite is left - callers should skip the fit in that case rather
// than feed a degenerate bounds into the camera.
LatLngBounds? safeLatLngBounds(Iterable<LatLng> points) {
  final finite = points.where(isFiniteLatLng).toList(growable: false);
  if (finite.isEmpty) return null;
  return LatLngBounds.fromPoints(finite);
}

// Guarded camera movement. flutter_map's Crs.checkLatLng throws fatally when
// a non-finite center reaches projectAtZoom via the tile layer, so every
// programmatic move must filter NaN/out-of-range coordinates at the boundary.
extension SafeMapControllerMove on MapController {
  bool safeMove(LatLng? point, double zoom) {
    if (!isFiniteLatLng(point) || !zoom.isFinite) return false;
    return move(point!, zoom);
  }

  void safeMoveAndRotate(LatLng? point, double zoom, double rotation) {
    if (!isFiniteLatLng(point) || !zoom.isFinite || !rotation.isFinite) return;
    moveAndRotate(point!, zoom, rotation);
  }
}

/// Centre and zoom that frame every valid point in [points] inside
/// [camera]'s viewport, or null when no point is valid.
///
/// [marginFraction] widens the framed area by that share of its size on each
/// side before [padding] is applied in pixels.
///
/// With [crossAntimeridian] the framing takes the shorter way round the
/// globe, so points either side of the 180th meridian are framed over it
/// rather than across every other longitude. Use it only for a layer that
/// draws each marker on every world copy, as flutter_map's MarkerLayer does;
/// a layer that draws on the main world only would leave the far side
/// undrawn.
({LatLng center, double zoom})? fitPointsCamera(
  MapCamera camera,
  Iterable<LatLng> points, {
  required EdgeInsets padding,
  double marginFraction = 0,
  bool crossAntimeridian = false,
}) {
  final valid = points.where(isFiniteLatLng).toList(growable: false);
  if (valid.isEmpty) return null;

  var south = 90.0;
  var north = -90.0;
  for (final p in valid) {
    south = math.min(south, p.latitude);
    north = math.max(north, p.latitude);
  }

  // The framed longitudes run east from [west] for [span] degrees, leaving
  // out the largest empty stretch. Without crossing the meridian that
  // stretch is always the one around it.
  final lngs = [for (final p in valid) p.longitude]..sort();
  var west = lngs.first;
  var span = lngs.last - lngs.first;
  if (crossAntimeridian) {
    var gap = 360 - span;
    for (var i = 1; i < lngs.length; i++) {
      final g = lngs[i] - lngs[i - 1];
      if (g > gap) {
        gap = g;
        west = lngs[i];
      }
    }
    span = 360 - gap;
  }
  final centerLng = west + span / 2;

  // Web Mercator x is linear in longitude, so the span is fitted centred on
  // 0, where it never crosses the meridian, and the fitted centre is moved
  // back by the same amount. The zoom does not depend on the shift.
  final latMargin = (north - south) * marginFraction;
  final halfSpan = math.min(span / 2 * (1 + 2 * marginFraction), 180.0);
  final fitted = CameraFit.bounds(
    bounds: LatLngBounds(
      LatLng(math.max(south - latMargin, -90.0), -halfSpan),
      LatLng(math.min(north + latMargin, 90.0), halfSpan),
    ),
    padding: padding,
  ).fit(camera);
  final center = LatLng(
    fitted.center.latitude,
    (fitted.center.longitude + centerLng + 180) % 360 - 180,
  );
  if (!isFiniteCameraPose(center, fitted.zoom)) return null;
  return (center: center, zoom: fitted.zoom);
}
