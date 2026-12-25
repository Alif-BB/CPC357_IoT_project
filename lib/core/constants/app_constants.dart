/// Application-wide constants and environment flags.
///
/// Every numeric constant from the System Requirement and Design (SRD) report
/// includes a citation to its SRD section/table. Assumptions where the SRD is
/// silent are grouped separately and documented in `ASSUMPTIONS.md`.
abstract final class AppConstants {
  // ---------------------------------------------------------------------------
  // SRD-defined parameters
  // ---------------------------------------------------------------------------

  /// Radius around a bus stop within which a bus is considered inside the stop
  /// zone (metres).
  /// Cited in: SRD Table 2, UC-07, Section 4.1.
  static const double stopZoneRadiusM = 25.0;

  /// Fixed dwell time added for a bus stopping at a stop zone (seconds).
  /// Cited in: SRD Table 2, UC-07, Section 3.9.1, Section 4.1.
  static const int dwellTimeSeconds = 25;

  /// Speed below which a bus inside a stop zone is considered dwelling (km/h).
  /// Cited in: SRD UC-07, Section 4.1.
  static const double dwellSpeedThresholdKmh = 5.0;

  /// Assumed student walking speed for first-mile and last-mile legs (m/s).
  /// Cited in: SRD Table 2, Section 3.4, UC-06, Section 4.1.
  static const double walkingSpeedMs = 1.3;

  /// Multiplier applied to straight-line Haversine distance to approximate
  /// real campus footpath detours.
  /// Cited in: SRD Table 2, Section 3.4, UC-06, Section 4.1.
  static const double walkingDetourFactor = 1.2;

  /// Weight `A` given to live smoothed speed under normal traffic conditions.
  /// Cited in: SRD UC-07, Section 4.1.
  static const double normalLiveSpeedWeight = 0.50;

  /// Weight `A` given to live smoothed speed when congestion is detected.
  /// Cited in: SRD UC-07, Section 4.1.
  static const double congestedLiveSpeedWeight = 0.85;

  /// Interval at which bus telemetry is refreshed (seconds).
  /// Cited in: SRD Table 2, UC-08, Section 4.1.
  static const int liveUpdateIntervalSeconds = 3;

  // ---------------------------------------------------------------------------
  // Assumptions (where the SRD is silent)
  // ---------------------------------------------------------------------------

  /// A segment is treated as congested when `V_smooth < 0.60 * V_history`.
  static const double congestionSpeedRatio = 0.60;

  /// Minimum speed floor (km/h) to prevent division by zero in ETA calculation.
  static const double minSpeedFloorKmh = 3.0;

  /// Maximum walking distance (metres) from origin to a candidate boarding stop.
  static const double maxWalkToBoardingStopM = 800.0;

  /// Maximum walking distance (metres) for suggesting a direct walk when no
  /// catchable bus is available.
  static const double maxDirectWalkM = 1000.0;

  /// Age (seconds) after which live telemetry is treated as stale.
  static const int telemetryStaleAfterSeconds = 30;

  /// Client polling interval (seconds) for `watchLiveBuses()` in v1.
  /// SRD Section 7.3 lists server push updates as future work.
  static const int pollingIntervalSeconds = liveUpdateIntervalSeconds;

  /// Fallback segment speed (km/h) if a historical profile entry is missing.
  static const double defaultHistoricalSpeedKmh = 20.0;

  /// Maximum bus rides per planned route in v1 (single bus ride, no transfers).
  /// SRD UC-06 formula defines one wait and one ride (`T_wait + T_ride`).
  static const int maxBusLegs = 1;

  // ---------------------------------------------------------------------------
  // Map & Campus configuration
  // ---------------------------------------------------------------------------

  /// Approximate center of Universiti Sains Malaysia (USM) Main Campus.
  static const double usmCampusCenterLat = 5.3560;
  static const double usmCampusCenterLng = 100.3030;
  static const double defaultMapZoom = 15.5;

  /// OpenFreeMap vector style URLs (free, no API key required).
  /// `liberty` has soft pastel parks/lakes; `positron` is ultra-minimal gray.
  static const String openFreeMapLibertyStyleUrl =
      'https://tiles.openfreemap.org/styles/liberty';
  static const String openFreeMapPositronStyleUrl =
      'https://tiles.openfreemap.org/styles/positron';

  /// Fallback OpenStreetMap raster tile URL template (no API key required,
  /// SRD Table 16). Used only if loading the vector style fails.
  static const String osmTileUrlTemplate =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  /// Package identifier sent in OpenStreetMap tile requests.
  static const String userAgentPackageName = 'com.alif.usm_bus_tracker';
}

/// Build-time configuration supplied via `--dart-define`.
abstract final class AppConfig {
  /// Whether to use local simulated stub data instead of the FastAPI backend.
  /// Run with `--dart-define=USE_STUBS=false` to switch to `ApiRepository`.
  static const bool useStubs = bool.fromEnvironment(
    'USE_STUBS',
    defaultValue: false,
  );

  /// Base URL of the FastAPI backend when `USE_STUBS=false`.
  /// Defaults to Android emulator host loopback (`10.0.2.2:8000`).
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.207.154.243:8000',
  );

  /// MapLibre style JSON URL used by `flutter_map_vector_tiles`.
  /// Defaults to OpenFreeMap Liberty. Override with e.g.
  /// `--dart-define=MAP_STYLE_URL=https://tiles.openfreemap.org/styles/positron`.
  static const String mapStyleUrl = String.fromEnvironment(
    'MAP_STYLE_URL',
    defaultValue: AppConstants.openFreeMapLibertyStyleUrl,
  );
}
