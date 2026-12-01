/// Texts that reach [tr] through a variable instead of a literal (default
/// parameters and constants), so test/l10n_test.dart can check that they
/// are translated too.
library;

const indirectStrings = <String>[
  // ConnectingOverlay's default text.
  'Connecting…',
  // BeamSession.couldNotConnect.
  'Could not connect the video. A firewall, VPN or guest Wi-Fi may be '
      'blocking the devices from reaching each other.',
  // BeamSession._sharerNotStarted.
  'The other device didn\'t start sharing. Someone may need to allow '
      'screen sharing on it, or BeamX is in the background there.',
  // BeamSession.close() default reason.
  'Session ended',
  // Reasons sent by older BeamX versions, shown with tr().
  'The device is busy with another session',
];
