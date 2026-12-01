/// Settings baked into official builds by CI (see docs/SETUP.md,
/// "Before launch"). Empty in builds made without them.
abstract final class AppConfig {
  /// The BeamX internet server official builds use for Connect from
  /// anywhere, e.g. `wss://1-2-3-4.sslip.io/beamx`. It includes a relay,
  /// so connecting by ID works on mobile data too. '' = the free public
  /// server, which has no relay.
  static const defaultServer = String.fromEnvironment('BEAMX_SERVER');

  /// A relay (TURN) used when no server above is set, e.g. a hosted one.
  static const defaultTurnUrl = String.fromEnvironment('BEAMX_TURN_URL');
  static const defaultTurnUsername = String.fromEnvironment(
    'BEAMX_TURN_USERNAME',
  );
  static const defaultTurnPassword = String.fromEnvironment(
    'BEAMX_TURN_PASSWORD',
  );

  static bool get hasDefaultServer =>
      defaultServer.startsWith('wss://') && defaultServer.length > 8;
}
