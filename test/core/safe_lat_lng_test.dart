// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:socialmesh/core/safe_lat_lng.dart';

void main() {
  group('safeLatLng', () {
    test('accepts finite in-range coordinates', () {
      final p = safeLatLng(-33.8688, 151.2093);
      expect(p, isNotNull);
      expect(p!.latitude, -33.8688);
      expect(p.longitude, 151.2093);
    });

    test('accepts 0,0', () {
      expect(safeLatLng(0, 0), isNotNull);
    });

    test('rejects null inputs', () {
      expect(safeLatLng(null, 0), isNull);
      expect(safeLatLng(0, null), isNull);
    });

    test('rejects NaN', () {
      expect(safeLatLng(double.nan, 0), isNull);
      expect(safeLatLng(0, double.nan), isNull);
    });

    test('rejects infinities', () {
      expect(safeLatLng(double.infinity, 0), isNull);
      expect(safeLatLng(0, double.negativeInfinity), isNull);
    });

    test('rejects out-of-range latitude', () {
      expect(safeLatLng(91, 0), isNull);
      expect(safeLatLng(-91, 0), isNull);
    });

    test('rejects out-of-range longitude', () {
      expect(safeLatLng(0, 181), isNull);
      expect(safeLatLng(0, -181), isNull);
    });
  });

  group('isFiniteLatLng', () {
    test('true for valid', () {
      expect(isFiniteLatLng(const LatLng(10, 20)), isTrue);
    });

    test('false for null', () {
      expect(isFiniteLatLng(null), isFalse);
    });

    test('false for NaN', () {
      expect(isFiniteLatLng(LatLng(double.nan, 0)), isFalse);
    });

    test('false for out-of-range', () {
      expect(isFiniteLatLng(const LatLng(95, 0)), isFalse);
    });
  });

  group('isFiniteCameraPose', () {
    test('true for finite center and zoom', () {
      expect(isFiniteCameraPose(const LatLng(10, 20), 12.0), isTrue);
    });

    test('false for null center', () {
      expect(isFiniteCameraPose(null, 12.0), isFalse);
    });

    test('false for NaN center (flutter_map pinch overflow)', () {
      expect(isFiniteCameraPose(LatLng(double.nan, double.nan), 12.0), isFalse);
    });

    test('false for NaN zoom (math.log(scale<=0) overflow)', () {
      expect(isFiniteCameraPose(const LatLng(10, 20), double.nan), isFalse);
    });

    test('false for infinite zoom', () {
      expect(
        isFiniteCameraPose(const LatLng(10, 20), double.infinity),
        isFalse,
      );
    });

    test('false for out-of-range center', () {
      expect(isFiniteCameraPose(const LatLng(95, 0), 12.0), isFalse);
    });
  });

  group('finiteMarkers', () {
    test('filters out non-finite marker points', () {
      final good = Marker(point: const LatLng(10, 20), child: const SizedBox());
      final bad = Marker(point: LatLng(double.nan, 0), child: const SizedBox());
      final result = finiteMarkers([good, bad, good]);
      expect(result.length, 2);
      expect(result.every((m) => m.point.latitude.isFinite), isTrue);
    });

    test('empty input yields empty output', () {
      expect(finiteMarkers(const []), isEmpty);
    });
  });

  group('safeLatLngBounds', () {
    test('returns bounds over finite points only', () {
      final bounds = safeLatLngBounds([
        const LatLng(10, 20),
        LatLng(double.nan, double.nan),
        const LatLng(30, 40),
      ]);
      expect(bounds, isNotNull);
      expect(bounds!.southWest.latitude, 10);
      expect(bounds.northEast.latitude, 30);
    });

    test('null when no finite points', () {
      expect(safeLatLngBounds(const []), isNull);
      expect(safeLatLngBounds([LatLng(double.nan, double.nan)]), isNull);
    });
  });

  group('SafeMapControllerMove', () {
    test('safeMove skips non-finite destinations', () {
      final controller = MapController();
      expect(controller.safeMove(null, 10), isFalse);
      expect(controller.safeMove(LatLng(double.nan, 0), 10), isFalse);
      expect(controller.safeMove(const LatLng(10, 20), double.nan), isFalse);
    });

    test('safeMoveAndRotate skips non-finite inputs', () {
      final controller = MapController();
      // Should not throw - we only assert it does not call into flutter_map
      // with bad inputs. A unit-level check on the guard is sufficient here;
      // integration-level behavior is covered by widget tests.
      expect(() => controller.safeMoveAndRotate(null, 10, 0), returnsNormally);
      expect(
        () => controller.safeMoveAndRotate(
          const LatLng(10, 20),
          double.infinity,
          0,
        ),
        returnsNormally,
      );
    });
  });

  group('finiteCameraTileUpdateTransformer', () {
    MapCamera camera({LatLng? center, double zoom = 10}) => MapCamera(
      crs: const Epsg3857(),
      center: center ?? const LatLng(-33.8688, 151.2093),
      zoom: zoom,
      rotation: 0,
      nonRotatedSize: const Size(400, 800),
    );

    TileUpdateEvent moveEvent(MapCamera cam) => TileUpdateEvent(
      mapEvent: MapEventMove(
        source: MapEventSource.onMultiFinger,
        oldCamera: cam,
        camera: cam,
      ),
    );

    Future<List<TileUpdateEvent>> through(List<TileUpdateEvent> events) =>
        Stream.fromIterable(events)
            .transform(finiteCameraTileUpdateTransformer)
            .toList();

    test('passes events with a finite camera pose', () async {
      final out = await through([moveEvent(camera())]);
      expect(out, hasLength(1));
    });

    test('drops events whose camera centre is non-finite', () async {
      final out = await through([
        moveEvent(camera(center: LatLng(double.nan, double.nan))),
        moveEvent(camera()),
      ]);
      expect(out, hasLength(1));
    });

    // A NaN camera zoom cannot be constructed here: MapCamera asserts
    // zoom.isFinite in debug builds. The zoom leg of the guard is covered
    // by the isFiniteCameraPose tests above; in release builds (where the
    // field crash occurs) the assert is stripped and the transformer is
    // the only line of defence.
    test('drops events with a non-finite load override', () async {
      final out = await through([
        TileUpdateEvent(
          mapEvent: MapEventMove(
            source: MapEventSource.onMultiFinger,
            oldCamera: camera(),
            camera: camera(),
          ),
          loadCenterOverride: LatLng(double.nan, 0),
        ),
      ]);
      expect(out, isEmpty);
    });

    test('replicates the default ignoreTapEvents behaviour', () async {
      final out = await through([
        TileUpdateEvent(
          mapEvent: MapEventTap(
            tapPosition: const LatLng(1, 2),
            source: MapEventSource.tap,
            camera: camera(),
          ),
        ),
      ]);
      expect(out, isEmpty);
    });
  });

  group('fitPointsCamera', () {
    // A phone-sized viewport at the live map's zoom limits.
    final camera = MapCamera(
      crs: const Epsg3857(),
      center: const LatLng(0, 0),
      zoom: 2,
      rotation: 0,
      nonRotatedSize: const Size(440, 800),
      minZoom: 2,
      maxZoom: 18,
    );
    const padding = EdgeInsets.all(50);
    const melbourne = LatLng(-37.81, 144.96);
    const laHerradura = LatLng(-29.98, -71.36);
    const sydney = LatLng(-33.87, 151.21);
    const auckland = LatLng(-36.85, 174.76);
    const honolulu = LatLng(21.31, -157.86);

    test('crosses the meridian when that is the shorter way', () {
      final fit = fitPointsCamera(
        camera,
        [melbourne, laHerradura],
        padding: padding,
        crossAntimeridian: true,
      )!;
      // Halfway from 144.96 east to 288.64, over the Pacific.
      expect(fit.center.longitude, closeTo(-143.2, 0.5));
    });

    test('stays on the main world without crossAntimeridian', () {
      final fit = fitPointsCamera(camera, [
        melbourne,
        laHerradura,
      ], padding: padding)!;
      expect(fit.center.longitude, closeTo(36.8, 0.5));
    });

    test('a shorter span gives a closer zoom', () {
      final across = fitPointsCamera(
        camera,
        [auckland, honolulu],
        padding: padding,
        crossAntimeridian: true,
      )!;
      final around = fitPointsCamera(camera, [
        auckland,
        honolulu,
      ], padding: padding)!;
      expect(across.center.longitude, closeTo(-171.5, 0.5));
      expect(across.zoom, greaterThan(around.zoom));
    });

    test('points on one side frame the same either way', () {
      final across = fitPointsCamera(
        camera,
        [melbourne, sydney],
        padding: padding,
        crossAntimeridian: true,
      )!;
      final plain = fitPointsCamera(camera, [
        melbourne,
        sydney,
      ], padding: padding)!;
      expect(across.center.longitude, closeTo(plain.center.longitude, 1e-9));
      expect(across.center.latitude, closeTo(plain.center.latitude, 1e-9));
      expect(across.zoom, closeTo(plain.zoom, 1e-9));
    });

    test('a margin zooms out', () {
      final tight = fitPointsCamera(camera, [
        melbourne,
        sydney,
      ], padding: padding)!;
      final loose = fitPointsCamera(
        camera,
        [melbourne, sydney],
        padding: padding,
        marginFraction: 0.15,
      )!;
      expect(loose.zoom, lessThan(tight.zoom));
      expect(loose.center.longitude, closeTo(tight.center.longitude, 1e-9));
    });

    test('drops out-of-range points', () {
      final withGarbage = fitPointsCamera(
        camera,
        [melbourne, sydney, const LatLng(-211, 194)],
        padding: padding,
        crossAntimeridian: true,
      )!;
      final clean = fitPointsCamera(
        camera,
        [melbourne, sydney],
        padding: padding,
        crossAntimeridian: true,
      )!;
      expect(withGarbage.center.longitude, clean.center.longitude);
      expect(withGarbage.zoom, clean.zoom);
      expect(
        fitPointsCamera(camera, [const LatLng(-211, 194)], padding: padding),
        isNull,
      );
    });

    test('a single point is framed at the map maximum zoom', () {
      final fit = fitPointsCamera(camera, [melbourne], padding: padding)!;
      expect(fit.center.latitude, closeTo(melbourne.latitude, 1e-6));
      expect(fit.center.longitude, closeTo(melbourne.longitude, 1e-6));
      expect(fit.zoom, 18);
    });
  });
}
