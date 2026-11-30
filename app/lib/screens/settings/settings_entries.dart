import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_theme.dart';
import '../../core/credits.dart';
import '../../core/diag_log.dart';
import '../../core/platform.dart';
import '../../models/settings.dart';
import '../../services/security/trust_store.dart';
import '../../services/storage/settings_store.dart';
import '../legal/legal_screen.dart';
import 'password_dialog.dart';
import 'settings_rows.dart';

/// One searchable row in the settings list.
class SettingsEntry {
  const SettingsEntry(this.section, this.title, this.keywords, this.build);
  final String section;
  final String title;
  final String keywords;
  final Widget Function(BuildContext, SettingsStore, BeamSettings) build;

  bool matches(String q) =>
      q.isEmpty ||
      '$section $title $keywords'.toLowerCase().contains(q.toLowerCase());
}

/// Streaming changes made by hand switch the active profile to "Custom".
void _setStream(SettingsStore store, BeamSettings Function(BeamSettings) f) =>
    store.update((s) => f(s).copyWith(activeProfile: 'Custom'));

/// Asks for a new access password twice, then stores only its derived key.
Future<void> _setPassword(BuildContext c, SettingsStore st) async {
  final scope = AppScope.of(c);
  final key = await showDialog<String>(
    context: c,
    barrierDismissible: false,
    builder: (_) => PasswordDialog(hostId: scope.trust.deviceId),
  );
  if (key == null) return;
  await scope.trust.setPasswordKey(key);
  st.update((x) => x.copyWith(passwordAccess: true));
  if (c.mounted) {
    ScaffoldMessenger.of(c).showSnackBar(
      const SnackBar(
        content: Text('Password set. Share it only with people you trust.'),
      ),
    );
  }
}

final settingsEntries = <SettingsEntry>[
  // Streaming
  SettingsEntry('Streaming', 'Resolution', 'quality hd 4k 1080 720', (
    c,
    st,
    s,
  ) {
    return ChoiceRow<int>(
      title: 'Resolution',
      icon: Icons.aspect_ratio_rounded,
      value: s.resolution,
      options: const {
        480: '480p',
        720: '720p',
        1080: '1080p',
        1440: '1440p',
        2160: '4K',
      },
      onChanged: (v) => _setStream(st, (x) => x.copyWith(resolution: v)),
    );
  }),
  SettingsEntry('Streaming', 'Frame rate', 'fps smooth 60 120', (c, st, s) {
    return ChoiceRow<int>(
      title: 'Frame rate',
      icon: Icons.speed_rounded,
      value: s.fps,
      options: const {30: '30', 60: '60', 90: '90', 120: '120'},
      onChanged: (v) => _setStream(st, (x) => x.copyWith(fps: v)),
    );
  }),
  SettingsEntry('Streaming', 'Automatic bitrate', 'adaptive data quality', (
    c,
    st,
    s,
  ) {
    return SwitchListTile(
      secondary: const Icon(Icons.auto_graph_rounded),
      title: const Text('Automatic bitrate'),
      subtitle: const Text('Adjusts quality to your connection'),
      value: s.autoBitrate,
      onChanged: (v) => _setStream(st, (x) => x.copyWith(autoBitrate: v)),
    );
  }),
  SettingsEntry('Streaming', 'Bitrate', 'mbps data quality', (c, st, s) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      child: s.autoBitrate
          ? const SizedBox(width: double.infinity)
          : ListTile(
              leading: const Icon(Icons.data_usage_rounded),
              title: Text('Bitrate: ${s.bitrateMbps.round()} Mbps'),
              subtitle: Slider(
                min: 1,
                max: 80,
                divisions: 79,
                value: s.bitrateMbps.clamp(1, 80).toDouble(),
                label: '${s.bitrateMbps.round()} Mbps',
                onChanged: (v) =>
                    _setStream(st, (x) => x.copyWith(bitrateMbps: v)),
              ),
            ),
    );
  }),
  SettingsEntry('Streaming', 'Video codec', 'h264 h265 hevc av1', (c, st, s) {
    return DropdownRow<VideoCodec>(
      title: 'Video codec',
      icon: Icons.movie_filter_rounded,
      value: s.codec,
      items: {for (final v in VideoCodec.values) v: v.label},
      onChanged: (v) => _setStream(st, (x) => x.copyWith(codec: v)),
    );
  }),

  // Audio
  SettingsEntry('Audio', 'Stream audio', 'sound', (c, st, s) {
    return SwitchListTile(
      secondary: const Icon(Icons.volume_up_rounded),
      title: const Text('Stream audio'),
      subtitle: const Text(
        'Hear the sound of Windows and Linux devices you view',
      ),
      value: s.audioEnabled,
      onChanged: (v) => st.update((x) => x.copyWith(audioEnabled: v)),
    );
  }),
  SettingsEntry('Audio', 'Play sound on', 'speaker output', (c, st, s) {
    return DropdownRow<AudioOutput>(
      title: 'Play sound on',
      icon: Icons.speaker_rounded,
      value: s.audioOutput,
      items: {for (final v in AudioOutput.values) v: v.label},
      onChanged: (v) => st.update((x) => x.copyWith(audioOutput: v)),
    );
  }),
  SettingsEntry('Audio', 'Share microphone', 'mic voice', (c, st, s) {
    return SwitchListTile(
      secondary: const Icon(Icons.mic_rounded),
      title: const Text('Share my microphone when viewing'),
      subtitle: const Text(
        'The other device plays your voice. Mute it any '
        'time with the 🎤 button.',
      ),
      value: s.micSharing,
      onChanged: (v) => st.update((x) => x.copyWith(micSharing: v)),
    );
  }),

  // Connection
  SettingsEntry('Connection', 'Port', 'network advanced', (c, st, s) {
    return SettingsTextRow(
      title: 'Port',
      icon: Icons.settings_ethernet_rounded,
      initial: '${s.port}',
      numeric: true,
      validate: (v) {
        final p = int.tryParse(v);
        return p != null && p >= 1024 && p <= 65535
            ? null
            : 'Use a number from 1024 to 65535';
      },
      onSaved: (v) => st.update((x) => x.copyWith(port: int.parse(v))),
    );
  }),
  SettingsEntry(
    'Access from anywhere',
    'Connect from anywhere',
    'internet remote anywhere online',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.public_rounded),
        title: const Text('Connect from anywhere'),
        subtitle: Text(
          s.signalingServer.isEmpty
              ? 'Reachable by ID over the internet while BeamX is open. Uses the '
                    'free public server (no setup).'
              : 'Reachable by ID over the internet through your own server',
        ),
        value: s.internetEnabled,
        onChanged: (v) => st.update((x) => x.copyWith(internetEnabled: v)),
      );
    },
  ),
  SettingsEntry(
    'Access from anywhere',
    'Password access',
    'password unattended id',
    (c, st, s) {
      final has = AppScope.of(c).trust.hasPassword;
      return Column(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.key_rounded),
            title: const Text('Allow connecting with a password'),
            subtitle: const Text(
              'People who know this device\'s ID and your password can '
              'connect without the code, even when you\'re away',
            ),
            value: s.passwordAccess && has,
            onChanged: (v) async {
              if (v) {
                await _setPassword(c, st);
              } else {
                await AppScope.of(c).trust.setPasswordKey(null);
                st.update((x) => x.copyWith(passwordAccess: false));
              }
            },
          ),
          if (s.passwordAccess && has) ...[
            ListTile(
              leading: const SizedBox(width: 24),
              title: const Text('Change password'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _setPassword(c, st),
            ),
            SwitchListTile(
              secondary: const SizedBox(width: 24),
              title: const Text('Still ask me to Allow'),
              subtitle: const Text(
                'Off: password connections start straight away',
              ),
              value: s.passwordAsk,
              onChanged: (v) => st.update((x) => x.copyWith(passwordAsk: v)),
            ),
            SwitchListTile(
              secondary: const SizedBox(width: 24),
              title: const Text('Password connections can control this device'),
              value: s.passwordControl,
              onChanged: (v) =>
                  st.update((x) => x.copyWith(passwordControl: v)),
            ),
          ],
        ],
      );
    },
  ),
  SettingsEntry(
    'Connection',
    'Internet server',
    'signaling relay remote anywhere',
    (c, st, s) {
      return SettingsTextRow(
        title: 'Your own internet server (optional, more reliable)',
        icon: Icons.public_rounded,
        initial: s.signalingServer,
        hint: 'wss://1-2-3-4.sslip.io/beamx',
        validate: (v) {
          if (v.trim().isEmpty) return null;
          final u = Uri.tryParse(v.trim());
          return u != null && u.scheme == 'wss' && u.host.isNotEmpty
              ? null
              : 'Must be a wss:// address (encrypted), see server/README.md';
        },
        onSaved: (v) => st.update((x) => x.copyWith(signalingServer: v.trim())),
      );
    },
  ),
  SettingsEntry('Connection', 'Auto-connect trusted devices', 'reconnect', (
    c,
    st,
    s,
  ) {
    return SwitchListTile(
      secondary: const Icon(Icons.autorenew_rounded),
      title: const Text('Trusted devices skip the Allow prompt'),
      subtitle: const Text(
        'Turn off to approve every connection, even from trusted devices',
      ),
      value: s.autoConnectTrusted,
      onChanged: (v) => st.update((x) => x.copyWith(autoConnectTrusted: v)),
    );
  }),

  // Control & display
  SettingsEntry(
    'Control & display',
    'Scroll speed',
    'mouse wheel touch sensitivity pointer',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.swap_vert_rounded),
        title: Text(
          'Scroll speed when controlling: ${s.pointerSpeed.toStringAsFixed(1)}×',
        ),
        subtitle: Slider(
          min: 0.2,
          max: 3,
          divisions: 28,
          value: s.pointerSpeed.clamp(0.2, 3).toDouble(),
          onChanged: (v) => st.update((x) => x.copyWith(pointerSpeed: v)),
        ),
      );
    },
  ),
  if (AppPlatform.isMobile)
    SettingsEntry(
      'Control & display',
      'Screen rotation',
      'rotate orientation portrait landscape lock',
      (c, st, s) {
        return ChoiceRow<String>(
          title: 'Screen rotation',
          icon: Icons.screen_rotation_rounded,
          value: s.orientation,
          options: const {
            'auto': 'Auto',
            'portrait': 'Portrait',
            'landscape': 'Landscape',
          },
          onChanged: (v) => st.update((x) => x.copyWith(orientation: v)),
        );
      },
    ),
  SettingsEntry(
    'Control & display',
    'Gamepad keys',
    'game controller keys wasd arrows',
    (c, st, s) {
      return ChoiceRow<String>(
        title: 'Gamepad keys',
        icon: Icons.sports_esports_rounded,
        value: s.gamepadPreset,
        options: const {'arrows': 'Arrows + Space', 'wasd': 'WASD + Space'},
        onChanged: (v) => st.update((x) => x.copyWith(gamepadPreset: v)),
      );
    },
  ),
  SettingsEntry('Control & display', 'View only', 'control disable', (
    c,
    st,
    s,
  ) {
    return SwitchListTile(
      secondary: const Icon(Icons.visibility_rounded),
      title: const Text('View only'),
      subtitle: const Text('Watch without controlling the other device'),
      value: s.viewOnly,
      onChanged: (v) => st.update((x) => x.copyWith(viewOnly: v)),
    );
  }),
  SettingsEntry('Control & display', 'Stats overlay', 'fps ping bitrate', (
    c,
    st,
    s,
  ) {
    return SwitchListTile(
      secondary: const Icon(Icons.query_stats_rounded),
      title: const Text('Stats overlay'),
      value: s.showStatsOverlay,
      onChanged: (v) => st.update((x) => x.copyWith(showStatsOverlay: v)),
    );
  }),
  SettingsEntry('Control & display', 'Always on top', 'window pc', (c, st, s) {
    return SwitchListTile(
      secondary: const Icon(Icons.picture_in_picture_rounded),
      title: const Text('Keep stream window on top'),
      subtitle: const Text(
        'Computers only: the viewing window stays above other apps',
      ),
      value: s.alwaysOnTop,
      onChanged: (v) => st.update((x) => x.copyWith(alwaysOnTop: v)),
    );
  }),

  // Appearance
  SettingsEntry('Appearance', 'Device name', 'rename', (c, st, s) {
    return SettingsTextRow(
      title: 'Device name',
      icon: Icons.badge_rounded,
      initial: s.deviceName,
      validate: (v) =>
          v.trim().isEmpty || v.length > 40 ? 'Use 1 to 40 characters' : null,
      onSaved: (v) => st.update((x) => x.copyWith(deviceName: v.trim())),
    );
  }),
  SettingsEntry('Appearance', 'Theme', 'dark light mode', (c, st, s) {
    return ChoiceRow<ThemeMode>(
      title: 'Theme',
      icon: Icons.dark_mode_rounded,
      value: s.themeMode,
      options: const {
        ThemeMode.system: 'System',
        ThemeMode.light: 'Light',
        ThemeMode.dark: 'Dark',
      },
      onChanged: (v) => st.update((x) => x.copyWith(themeMode: v)),
    );
  }),
  SettingsEntry('Appearance', 'Accent colour', 'color theme', (c, st, s) {
    return ListTile(
      leading: const Icon(Icons.palette_rounded),
      title: const Text('Accent colour'),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (var i = 0; i < AppTheme.accents.length; i++)
              ColorDot(
                color: AppTheme.accents[i],
                selected: s.accentIndex == i,
                onTap: () => st.update((x) => x.copyWith(accentIndex: i)),
              ),
          ],
        ),
      ),
    );
  }),

  // Security & privacy
  SettingsEntry(
    'Security & privacy',
    'Ask before every connection',
    'approve permission',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.verified_user_rounded),
        title: const Text('Ask before every connection'),
        subtitle: const Text(
          'Trusted devices can skip this if auto-connect is on',
        ),
        value: s.requireApproval,
        onChanged: (v) => st.update((x) => x.copyWith(requireApproval: v)),
      );
    },
  ),
  SettingsEntry(
    'Security & privacy',
    'End-to-end encryption',
    'secure encrypt',
    (c, st, s) {
      return const ListTile(
        leading: Icon(Icons.lock_rounded),
        title: Text('End-to-end encryption'),
        subtitle: Text('Always on. BeamX never sends unencrypted streams.'),
        trailing: Icon(Icons.check_circle_rounded, color: Colors.green),
      );
    },
  ),
  if (AppPlatform.isDesktop)
    SettingsEntry(
      'Security & privacy',
      'Save folder',
      'download folder location files',
      (c, st, s) {
        return ListTile(
          leading: const Icon(Icons.folder_rounded),
          title: const Text('Save received files to'),
          subtitle: Text(
            s.saveFolder.isEmpty ? 'Downloads/BeamX (default)' : s.saveFolder,
          ),
          trailing: Wrap(
            spacing: 4,
            children: [
              if (s.saveFolder.isNotEmpty)
                TextButton(
                  onPressed: () => st.update((x) => x.copyWith(saveFolder: '')),
                  child: const Text('Default'),
                ),
              FilledButton.tonal(
                onPressed: () async {
                  final uri = await FilePicker.pickDirectory();
                  if (uri != null && uri.scheme == 'file') {
                    st.update((x) => x.copyWith(saveFolder: uri.toFilePath()));
                  }
                },
                child: const Text('Change'),
              ),
            ],
          ),
        );
      },
    ),
  SettingsEntry('Security & privacy', 'Clipboard sync', 'copy paste', (
    c,
    st,
    s,
  ) {
    return DropdownRow<ClipboardSync>(
      title: 'Clipboard sync',
      icon: Icons.content_paste_rounded,
      value: s.clipboardSync,
      items: {for (final v in ClipboardSync.values) v: v.label},
      onChanged: (v) => st.update((x) => x.copyWith(clipboardSync: v)),
    );
  }),
  SettingsEntry(
    'Security & privacy',
    'Trusted devices',
    'trust remember forget remove',
    (c, st, s) {
      final trust = AppScope.of(c).trust;
      return ValueListenableBuilder<List<TrustedDevice>>(
        valueListenable: trust.trustedByMe,
        builder: (c, list, _) => ExpansionTile(
          leading: const Icon(Icons.verified_user_rounded),
          title: const Text('Trusted devices'),
          subtitle: Text(
            list.isEmpty
                ? 'None. Tick "Trust this device" when allowing a connection.'
                : '${list.length} can connect without a code',
          ),
          children: [
            for (final d in list)
              ListTile(
                title: Text(d.name),
                subtitle: Text(
                  '${d.platform} · added '
                  '${d.added.toLocal().toString().substring(0, 10)}',
                ),
                trailing: TextButton(
                  onPressed: () => trust.untrust(d.id),
                  child: const Text('Remove'),
                ),
              ),
          ],
        ),
      );
    },
  ),
  SettingsEntry(
    'Security & privacy',
    'Visible to nearby devices',
    'discoverable hidden',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.wifi_tethering_rounded),
        title: const Text('Visible to nearby devices'),
        value: s.discoverable,
        onChanged: (v) => st.update((x) => x.copyWith(discoverable: v)),
      );
    },
  ),

  // About
  SettingsEntry(
    'About',
    'About BeamX',
    'version licence license copyright rajeev development',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.info_outline_rounded),
        title: const Text('About BeamX'),
        subtitle: const Text(
          'Version ${Credits.version} · ${Credits.copyright}',
        ),
        onTap: () => showAboutDialog(
          context: c,
          applicationName: 'BeamX',
          applicationVersion: Credits.version,
          applicationIcon: const Icon(Icons.cast_rounded, size: 40),
          applicationLegalese:
              '© 2026 Rajeev Development.\n'
              'Free and open source under the GNU GPL v3. "BeamX" is a name of '
              'Rajeev Development.',
          children: const [
            SizedBox(height: 16),
            SelectableText(
              'Official downloads and source code:\n'
              'https://github.com/Rajeev0007/BeamX',
            ),
          ],
        ),
      );
    },
  ),
  SettingsEntry('About', 'Terms of Service', 'tos terms legal agreement', (
    c,
    st,
    s,
  ) {
    return ListTile(
      leading: const Icon(Icons.gavel_rounded),
      title: const Text('Terms of Service'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => LegalScreen.open(c, 'Terms of Service', 'TERMS.md'),
    );
  }),
  SettingsEntry('About', 'Privacy Policy', 'privacy data policy', (c, st, s) {
    return ListTile(
      leading: const Icon(Icons.privacy_tip_rounded),
      title: const Text('Privacy Policy'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => LegalScreen.open(c, 'Privacy Policy', 'PRIVACY.md'),
    );
  }),
  SettingsEntry(
    'About',
    'Copy diagnostics log',
    'bug report log debug problem',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.bug_report_rounded),
        title: const Text('Copy diagnostics log'),
        subtitle: const Text(
          'Connection events from this app session, without '
          'passwords or codes. Paste it into a bug report.',
        ),
        onTap: () async {
          final text = DiagLog.isEmpty ? 'No events yet' : DiagLog.text;
          await Clipboard.setData(
            ClipboardData(text: 'BeamX ${AppPlatform.name}\n$text'),
          );
          if (c.mounted) {
            ScaffoldMessenger.of(c).showSnackBar(
              const SnackBar(content: Text('Diagnostics log copied')),
            );
          }
        },
      );
    },
  ),
  SettingsEntry('About', 'Reset all settings', 'default restore', (c, st, s) {
    return ListTile(
      leading: Icon(
        Icons.restart_alt_rounded,
        color: Theme.of(c).colorScheme.error,
      ),
      title: const Text('Reset all settings'),
      onTap: () async {
        final ok = await showDialog<bool>(
          context: c,
          builder: (d) => AlertDialog(
            title: const Text('Reset all settings?'),
            content: const Text('Every option returns to its default value.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(d, true),
                child: const Text('Reset'),
              ),
            ],
          ),
        );
        if (ok ?? false) st.reset();
      },
    );
  }),
];
