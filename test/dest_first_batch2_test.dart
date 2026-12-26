import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/geocoding/geocoding_provider.dart';
import 'package:windshield_hud/core/routing/connectivity_mode.dart';
import 'package:windshield_hud/core/routing/routing_adapter.dart';
import 'package:windshield_hud/core/trip/corridor_loader.dart';
import 'package:windshield_hud/hud/dest/dest_bookmarks.dart';
import 'package:windshield_hud/hud/dest/dest_saved_route.dart';
import 'package:windshield_hud/hud/dest/destination_picker.dart';
import 'package:windshield_hud/hud/dest/route_preview.dart';
import 'package:windshield_hud/hud/settings/settings_model.dart';
import 'package:windshield_hud/hud/themes/hud_theme_library.dart';
import 'package:windshield_hud/hud/themes/hud_tokens.dart';
import 'package:windshield_hud/main.dart';

void main() {
  group('geocoding (zero-key offline + optional OSM)', () {
    test('lat,lon paste parses; malformed rejected', () {
      final GeocodeResult? r =
          OfflineCoordinateGeocoder.parseCoordinate(' 52.5, 13.4 ');
      expect(r, isNotNull);
      expect(r!.latitude, 52.5);
      expect(r.longitude, 13.4);
      expect(OfflineCoordinateGeocoder.parseCoordinate('hello'), isNull);
      expect(OfflineCoordinateGeocoder.parseCoordinate('95, 13.4'), isNull);
      expect(OfflineCoordinateGeocoder.parseCoordinate('52.5; 13.4'), isNotNull);
    });

    test('geo: share-intent parsing', () {
      final GeocodeResult? r = parseGeoUri('geo:52.5,13.4?q=Gate');
      expect(r, isNotNull);
      expect(r!.latitude, 52.5);
      expect(parseGeoUri('https://example.com'), isNull);
      expect(parseGeoUri(null), isNull);
    });

    test('Photon fixture parses; empty URL falls back to offline', () async {
      final PhotonGeocoder photon = PhotonGeocoder(
        baseUrl: 'https://photon.example',
        get: (String url) async => '''
        {"features": [
          {"geometry": {"coordinates": [13.4, 52.5]},
           "properties": {"name": "Brandenburg Gate"}},
          {"geometry": {"coordinates": [13.9, 52.5]},
           "properties": {}}
        ]}
        ''',
      );
      final List<GeocodeResult> results = await photon.search('gate');
      expect(results, hasLength(2));
      expect(results.first.label, 'Brandenburg Gate');
      expect(
        buildGeocodingProvider(
          provider: GeocodingProviderId.photon, photonUrl: '',
        ),
        isA<OfflineCoordinateGeocoder>(),
      );
    });

    test('Nominatim fixture parses', () async {
      final NominatimGeocoder nom = NominatimGeocoder(
        baseUrl: 'https://nominatim.example',
        get: (String url) async =>
            '[{"lat": "52.5", "lon": "13.4", "display_name": "Berlin"}]',
      );
      final List<GeocodeResult> results = await nom.search('berlin');
      expect(results.single.label, 'Berlin');
      expect(results.single.latitude, 52.5);
    });
  });

  group('saved routes (GPX/JSON, zero key)', () {
    test('JSON shape with optional maxspeed', () {
      final SavedRoute? r = SavedRouteParser.parse(
        '{"name": "A9 run", "points": [[52.5, 13.4, 120], [52.6, 13.5]]}',
      );
      expect(r, isNotNull);
      expect(r!.name, 'A9 run');
      expect(r.points, hasLength(2));
      expect(r.points.first.speedLimitKmh, 120);
      expect(r.points.last.speedLimitKmh, isNull);
    });

    test('GPX rtept shape', () {
      final SavedRoute? r = SavedRouteParser.parse('''
        <gpx><rte><name>Morning loop</name>
        <rtept lat="52.5" lon="13.4"/>
        <rtept lat="52.6" lon="13.5"/>
        </rte></gpx>
        ''');
      expect(r, isNotNull);
      expect(r!.name, 'Morning loop');
      expect(r.points, hasLength(2));
    });

    test('garbage rejected', () {
      expect(SavedRouteParser.parse('not a route'), isNull);
      expect(SavedRouteParser.parse(''), isNull);
    });
  });

  group('recents & favorites', () {
    test('recents dedupe, most-recent-first, capped', () {
      final DestBookmarks b = DestBookmarks(maxRecents: 3);
      for (int i = 0; i < 5; i++) {
        b.addRecent(Destination(latitude: 52.0 + i / 100, longitude: 13.0, label: 'd$i'));
      }
      b.addRecent(const Destination(latitude: 52.04, longitude: 13.0, label: 'd4'));
      expect(b.recents, hasLength(3));
      expect(b.recents.first.label, 'd4');
    });

    test('favorites toggle', () {
      final DestBookmarks b = DestBookmarks();
      const Destination d = Destination(latitude: 52.5, longitude: 13.4, label: 'x');
      b.toggleFavorite(d);
      expect(b.isFavorite(d), isTrue);
      b.toggleFavorite(d);
      expect(b.isFavorite(d), isFalse);
    });
  });

  group('route preview helpers', () {
    test('duration formatting', () {
      expect(formatTripDuration(0), '0m');
      expect(formatTripDuration(59 * 60), '59m');
      expect(formatTripDuration(2 * 3600 + 14 * 60), '2h 14m');
    });

    test('corridor normalization handles empty/single/multi', () {
      expect(normalizeCorridor(const <CorridorSample>[], const Size(100, 50)),
          isEmpty,);
      final List<Offset> one = normalizeCorridor(
        const <CorridorSample>[
          CorridorSample(latitude: 52.5, longitude: 13.4),
        ],
        const Size(100, 50),
      );
      expect(one, hasLength(1));
      final List<Offset> two = normalizeCorridor(
        const <CorridorSample>[
          CorridorSample(latitude: 52.5, longitude: 13.4),
          CorridorSample(latitude: 52.6, longitude: 13.5),
        ],
        const Size(100, 50),
      );
      expect(two, hasLength(2));
      expect(two.first.dy, greaterThan(two.last.dy)); // north is up
    });

    test('MapLibre gated behind local pack only', () {
      expect(previewUsesMapLibre(pack: null), isFalse);
    });
  });

  group('settings persistence (geocoding)', () {
    test('geocoding fields round-trip; default offline', () {
      const HudSettings base = HudSettings();
      expect(base.geocodingProvider, GeocodingProviderId.offlineCoordinate);
      final HudSettings updated = base.copyWith(
        geocodingProvider: GeocodingProviderId.photon,
        photonUrl: 'https://photon.example',
      );
      final HudSettings parsed = HudSettings.fromJsonString(updated.toJsonString());
      expect(parsed.geocodingProvider, GeocodingProviderId.photon);
      expect(parsed.photonUrl, 'https://photon.example');
    });
  });

  group('entry flow widgets', () {
    final HudTokens tokens =
        HudThemeLibrary.resolve(ThemeId.sport, LuxMode.night);

    testWidgets('picker locks free-text while moving (>= 2 km/h)',
        (WidgetTester tester) async {
      Destination? picked;
      await tester.pumpWidget(MaterialApp(
        home: DestinationPicker(
          tokens: tokens,
          connectivity: ConnectivityMode.auto,
          onConnectivityChanged: (_) {},
          geocoder: const OfflineCoordinateGeocoder(),
          bookmarks: DestBookmarks(),
          locked: true,
          onPick: (Destination d) => picked = d,
          onFreeDrive: () {},
          onSavedRoute: (_) {},
        ),
      ),);
      expect(find.textContaining('STOP TO ENTER DESTINATION'), findsOne);
      final TextField field = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(field.enabled, isFalse);
      expect(picked, isNull);
    });

    testWidgets('free drive hands off without a route',
        (WidgetTester tester) async {
      bool freeDriven = false;
      await tester.pumpWidget(MaterialApp(
        home: DestinationPicker(
          tokens: tokens,
          connectivity: ConnectivityMode.auto,
          onConnectivityChanged: (_) {},
          geocoder: const OfflineCoordinateGeocoder(),
          bookmarks: DestBookmarks(),
          locked: false,
          onPick: (_) {},
          onFreeDrive: () => freeDriven = true,
          onSavedRoute: (_) {},
        ),
      ),);
      await tester.tap(find.text('FREE DRIVE (NO ROUTE)'));
      expect(freeDriven, isTrue);
    });

    testWidgets('app cold start: #000000 splash then destination picker',
        (WidgetTester tester) async {
      await tester.pumpWidget(const WindshieldHudApp());
      expect(find.text('WINDSHIELD HUD'), findsOne);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('DESTINATION'), findsOne);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}