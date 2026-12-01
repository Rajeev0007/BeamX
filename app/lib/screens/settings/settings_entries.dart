import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_theme.dart';
import '../../core/app_config.dart';
import '../../core/credits.dart';
import '../../core/diag_log.dart';
import '../../core/platform.dart';
import '../../l10n/strings.dart';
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

  /// Matches the English and the translated words.
  bool matches(String q) =>
      q.isEmpty ||
      '$section $title $keywords ${tr(section)} ${tr(title)}'
          .toLowerCase()
          .contains(q.toLowerCase());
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
      SnackBar(
        content: Text(tr('Password set. Share it only with people you trust.')),
      ),
    );
  }
}

final settingsEntries = <SettingsEntry>[
  // Streaming
  SettingsEntry(msg('Streaming'), msg('Resolution'), 'quality hd 4k 1080 720', (
    c,
    st,
    s,
  ) {
    return ChoiceRow<int>(
      title: tr('Resolution'),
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
  SettingsEntry(msg('Streaming'), msg('Frame rate'), 'fps smooth 60 120', (
    c,
    st,
    s,
  ) {
    return ChoiceRow<int>(
      title: tr('Frame rate'),
      icon: Icons.speed_rounded,
      value: s.fps,
      options: const {30: '30', 60: '60', 90: '90', 120: '120'},
      onChanged: (v) => _setStream(st, (x) => x.copyWith(fps: v)),
    );
  }),
  SettingsEntry(
    msg('Streaming'),
    msg('Automatic bitrate'),
    'adaptive data quality',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.auto_graph_rounded),
        title: Text(tr('Automatic bitrate')),
        subtitle: Text(tr('Adjusts quality to your connection')),
        value: s.autoBitrate,
        onChanged: (v) => _setStream(st, (x) => x.copyWith(autoBitrate: v)),
      );
    },
  ),
  SettingsEntry(msg('Streaming'), msg('Bitrate'), 'mbps data quality', (
    c,
    st,
    s,
  ) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      child: s.autoBitrate
          ? const SizedBox(width: double.infinity)
          : ListTile(
              leading: const Icon(Icons.data_usage_rounded),
              title: Text(
                tr('Bitrate: {mbps} Mbps', {'mbps': s.bitrateMbps.round()}),
              ),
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
  SettingsEntry(msg('Streaming'), msg('Video codec'), 'h264 h265 hevc av1', (
    c,
    st,
    s,
  ) {
    return DropdownRow<VideoCodec>(
      title: tr('Video codec'),
      icon: Icons.movie_filter_rounded,
      value: s.codec,
      items: {for (final v in VideoCodec.values) v: v.label},
      onChanged: (v) => _setStream(st, (x) => x.copyWith(codec: v)),
    );
  }),

  // Audio
  SettingsEntry(msg('Audio'), msg('Stream audio'), 'sound', (c, st, s) {
    return SwitchListTile(
      secondary: const Icon(Icons.volume_up_rounded),
      title: Text(tr('Stream audio')),
      subtitle: Text(
        tr('Hear the sound of Windows and Linux devices you view'),
      ),
      value: s.audioEnabled,
      onChanged: (v) => st.update((x) => x.copyWith(audioEnabled: v)),
    );
  }),
  SettingsEntry(msg('Audio'), msg('Play sound on'), 'speaker output', (
    c,
    st,
    s,
  ) {
    return DropdownRow<AudioOutput>(
      title: tr('Play sound on'),
      icon: Icons.speaker_rounded,
      value: s.audioOutput,
      items: {for (final v in AudioOutput.values) v: v.label},
      onChanged: (v) => st.update((x) => x.copyWith(audioOutput: v)),
    );
  }),
  SettingsEntry(msg('Audio'), msg('Share microphone'), 'mic voice', (c, st, s) {
    return SwitchListTile(
      secondary: const Icon(Icons.mic_rounded),
      title: Text(tr('Share my microphone when viewing')),
      subtitle: Text(
        tr(
          'The other device plays your voice. Mute it any '
          'time with the 🎤 button.',
        ),
      ),
      value: s.micSharing,
      onChanged: (v) => st.update((x) => x.copyWith(micSharing: v)),
    );
  }),

  // Connection
  SettingsEntry(msg('Connection'), msg('Port'), 'network advanced', (c, st, s) {
    return SettingsTextRow(
      title: tr('Port'),
      icon: Icons.settings_ethernet_rounded,
      initial: '${s.port}',
      numeric: true,
      validate: (v) {
        final p = int.tryParse(v);
        return p != null && p >= 1024 && p <= 65535
            ? null
            : tr('Use a number from 1024 to 65535');
      },
      onSaved: (v) => st.update((x) => x.copyWith(port: int.parse(v))),
    );
  }),
  SettingsEntry(
    msg('Access from anywhere'),
    msg('Connect from anywhere'),
    'internet remote anywhere online',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.public_rounded),
        title: Text(tr('Connect from anywhere')),
        subtitle: Text(
          s.signalingServer.isNotEmpty
              ? tr('Reachable by ID over the internet through your own server')
              : AppConfig.hasDefaultServer
              ? tr(
                  'Reachable by ID over the internet while BeamX is open, '
                  'through the BeamX server.',
                )
              : tr(
                  'Reachable by ID over the internet while BeamX is open. '
                  'Uses the free public server (no setup).',
                ),
        ),
        value: s.internetEnabled,
        onChanged: (v) => st.update((x) => x.copyWith(internetEnabled: v)),
      );
    },
  ),
  SettingsEntry(
    msg('Access from anywhere'),
    msg('Password access'),
    'password unattended id',
    (c, st, s) {
      final has = AppScope.of(c).trust.hasPassword;
      return Column(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.key_rounded),
            title: Text(tr('Allow connecting with a password')),
            subtitle: Text(
              tr(
                'People who know this device\'s ID and your password can '
                'connect without the code, even when you\'re away',
              ),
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
              title: Text(tr('Change password')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _setPassword(c, st),
            ),
            SwitchListTile(
              secondary: const SizedBox(width: 24),
              title: Text(tr('Still ask me to Allow')),
              subtitle: Text(
                tr('Off: password connections start straight away'),
              ),
              value: s.passwordAsk,
              onChanged: (v) => st.update((x) => x.copyWith(passwordAsk: v)),
            ),
            SwitchListTile(
              secondary: const SizedBox(width: 24),
              title: Text(tr('Password connections can control this device')),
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
    msg('Connection'),
    msg('Internet server'),
    'signaling relay remote anywhere',
    (c, st, s) {
      return SettingsTextRow(
        title: tr('Your own internet server (optional, more reliable)'),
        icon: Icons.public_rounded,
        initial: s.signalingServer,
        hint: tr('wss://1-2-3-4.sslip.io/beamx'),
        validate: (v) {
          if (v.trim().isEmpty) return null;
          final u = Uri.tryParse(v.trim());
          return u != null && u.scheme == 'wss' && u.host.isNotEmpty
              ? null
              : tr(
                  'Must be a wss:// address (encrypted), see server/README.md',
                );
        },
        onSaved: (v) => st.update((x) => x.copyWith(signalingServer: v.trim())),
      );
    },
  ),
  SettingsEntry(
    msg('Connection'),
    msg('Relay server (TURN)'),
    'turn relay mobile data internet nat firewall',
    (c, st, s) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              tr(
                'Connecting by ID over mobile data or a strict network '
                'often needs a relay. Your own internet server includes '
                'one; with the free public server, add a relay here.',
              ),
            ),
          ),
          SettingsTextRow(
            title: tr('Relay address'),
            icon: Icons.alt_route_rounded,
            initial: s.turnUrl,
            hint: 'turn:relay.example.com:3478',
            validate: (v) => isValidTurnUrl(v.trim())
                ? null
                : tr('Must start with turn: or turns:'),
            onSaved: (v) => st.update((x) => x.copyWith(turnUrl: v.trim())),
          ),
          SettingsTextRow(
            title: tr('Relay username'),
            icon: Icons.person_rounded,
            initial: s.turnUsername,
            validate: (v) => v.length > 256 ? tr('Too long') : null,
            onSaved: (v) => st.update((x) => x.copyWith(turnUsername: v)),
          ),
          SettingsTextRow(
            title: tr('Relay password'),
            icon: Icons.password_rounded,
            initial: s.turnPassword,
            obscure: true,
            validate: (v) => v.length > 256 ? tr('Too long') : null,
            onSaved: (v) => st.update((x) => x.copyWith(turnPassword: v)),
          ),
        ],
      );
    },
  ),
  SettingsEntry(
    msg('Connection'),
    msg('Auto-connect trusted devices'),
    'reconnect',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.autorenew_rounded),
        title: Text(tr('Trusted devices skip the Allow prompt')),
        subtitle: Text(
          tr('Turn off to approve every connection, even from trusted devices'),
        ),
        value: s.autoConnectTrusted,
        onChanged: (v) => st.update((x) => x.copyWith(autoConnectTrusted: v)),
      );
    },
  ),

  // Control & display
  SettingsEntry(
    msg('Control & display'),
    msg('Scroll speed'),
    'mouse wheel touch sensitivity pointer',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.swap_vert_rounded),
        title: Text(
          tr('Scroll speed when controlling: {speed}×', {
            'speed': s.pointerSpeed.toStringAsFixed(1),
          }),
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
      msg('Control & display'),
      msg('Screen rotation'),
      'rotate orientation portrait landscape lock',
      (c, st, s) {
        return ChoiceRow<String>(
          title: tr('Screen rotation'),
          icon: Icons.screen_rotation_rounded,
          value: s.orientation,
          options: {
            'auto': tr('Auto'),
            'portrait': tr('Portrait'),
            'landscape': tr('Landscape'),
          },
          onChanged: (v) => st.update((x) => x.copyWith(orientation: v)),
        );
      },
    ),
  SettingsEntry(
    msg('Control & display'),
    msg('Gamepad keys'),
    'game controller keys wasd arrows',
    (c, st, s) {
      return ChoiceRow<String>(
        title: tr('Gamepad keys'),
        icon: Icons.sports_esports_rounded,
        value: s.gamepadPreset,
        options: {'arrows': tr('Arrows + Space'), 'wasd': tr('WASD + Space')},
        onChanged: (v) => st.update((x) => x.copyWith(gamepadPreset: v)),
      );
    },
  ),
  SettingsEntry(
    msg('Control & display'),
    msg('Three-finger swipes'),
    'gesture swipe shortcut touch fingers',
    (c, st, s) {
      DropdownRow<SwipeAction> row(
        String title,
        IconData icon,
        SwipeAction value,
        BeamSettings Function(SwipeAction) change,
      ) => DropdownRow<SwipeAction>(
        title: title,
        icon: icon,
        value: value,
        items: {for (final a in SwipeAction.values) a: a.label},
        onChanged: (v) => st.update((_) => change(v)),
      );
      return ExpansionTile(
        leading: const Icon(Icons.swipe_rounded),
        title: Text(tr('Three-finger swipes')),
        subtitle: Text(
          tr('When controlling a computer from a phone or tablet'),
        ),
        children: [
          row(
            tr('Swipe left'),
            Icons.west_rounded,
            s.swipeLeft,
            (v) => s.copyWith(swipeLeft: v),
          ),
          row(
            tr('Swipe right'),
            Icons.east_rounded,
            s.swipeRight,
            (v) => s.copyWith(swipeRight: v),
          ),
          row(
            tr('Swipe up'),
            Icons.north_rounded,
            s.swipeUp,
            (v) => s.copyWith(swipeUp: v),
          ),
          row(
            tr('Swipe down'),
            Icons.south_rounded,
            s.swipeDown,
            (v) => s.copyWith(swipeDown: v),
          ),
        ],
      );
    },
  ),
  SettingsEntry(msg('Control & display'), msg('View only'), 'control disable', (
    c,
    st,
    s,
  ) {
    return SwitchListTile(
      secondary: const Icon(Icons.visibility_rounded),
      title: Text(tr('View only')),
      subtitle: Text(tr('Watch without controlling the other device')),
      value: s.viewOnly,
      onChanged: (v) => st.update((x) => x.copyWith(viewOnly: v)),
    );
  }),
  SettingsEntry(
    msg('Control & display'),
    msg('Stats overlay'),
    'fps ping bitrate',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.query_stats_rounded),
        title: Text(tr('Stats overlay')),
        value: s.showStatsOverlay,
        onChanged: (v) => st.update((x) => x.copyWith(showStatsOverlay: v)),
      );
    },
  ),
  SettingsEntry(msg('Control & display'), msg('Always on top'), 'window pc', (
    c,
    st,
    s,
  ) {
    return SwitchListTile(
      secondary: const Icon(Icons.picture_in_picture_rounded),
      title: Text(tr('Keep stream window on top')),
      subtitle: Text(
        tr('Computers only: the viewing window stays above other apps'),
      ),
      value: s.alwaysOnTop,
      onChanged: (v) => st.update((x) => x.copyWith(alwaysOnTop: v)),
    );
  }),

  // Appearance
  SettingsEntry(
    msg('Appearance'),
    msg('Style'),
    'liquid frost solid midnight glass blur black oled theme look battery',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.auto_awesome_rounded),
        title: Text(tr('Style')),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Liquid moves gently. Frost is the same glass, standing '
                  'still. Solid is plain and lightest on older devices. '
                  'Midnight is pure black and always dark.',
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final style in ThemeStyle.values)
                    StyleTile(
                      style: style,
                      selected: s.themeStyle == style,
                      onTap: () =>
                          st.update((x) => x.copyWith(themeStyle: style)),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  ),
  SettingsEntry(msg('Appearance'), msg('Language'), 'language hindi spanish', (
    c,
    st,
    s,
  ) {
    return DropdownRow<String>(
      title: tr('Language'),
      icon: Icons.translate_rounded,
      value: s.language,
      items: {'system': tr('Same as this device'), ...AppStrings.languages},
      onChanged: (v) => st.update((x) => x.copyWith(language: v)),
    );
  }),
  SettingsEntry(msg('Appearance'), msg('Device name'), 'rename', (c, st, s) {
    return SettingsTextRow(
      title: tr('Device name'),
      icon: Icons.badge_rounded,
      initial: s.deviceName,
      validate: (v) => v.trim().isEmpty || v.length > 40
          ? tr('Use 1 to 40 characters')
          : null,
      onSaved: (v) => st.update((x) => x.copyWith(deviceName: v.trim())),
    );
  }),
  SettingsEntry(msg('Appearance'), msg('Theme'), 'dark light mode', (c, st, s) {
    return ChoiceRow<ThemeMode>(
      title: tr('Theme'),
      icon: Icons.dark_mode_rounded,
      value: s.themeMode,
      options: {
        ThemeMode.system: tr('System'),
        ThemeMode.light: tr('Light'),
        ThemeMode.dark: tr('Dark'),
      },
      onChanged: (v) => st.update((x) => x.copyWith(themeMode: v)),
    );
  }),
  SettingsEntry(msg('Appearance'), msg('Accent colour'), 'color theme', (
    c,
    st,
    s,
  ) {
    return ListTile(
      leading: const Icon(Icons.palette_rounded),
      title: Text(tr('Accent colour')),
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
    msg('Security & privacy'),
    msg('Ask before every connection'),
    'approve permission',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.verified_user_rounded),
        title: Text(tr('Ask before every connection')),
        subtitle: Text(
          tr('Trusted devices can skip this if auto-connect is on'),
        ),
        value: s.requireApproval,
        onChanged: (v) => st.update((x) => x.copyWith(requireApproval: v)),
      );
    },
  ),
  SettingsEntry(
    msg('Security & privacy'),
    msg('End-to-end encryption'),
    'secure encrypt',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.lock_rounded),
        title: Text(tr('End-to-end encryption')),
        subtitle: Text(tr('Always on. BeamX never sends unencrypted streams.')),
        trailing: const Icon(Icons.check_circle_rounded, color: Colors.green),
      );
    },
  ),
  if (AppPlatform.isDesktop)
    SettingsEntry(
      msg('Security & privacy'),
      msg('Save folder'),
      'download folder location files',
      (c, st, s) {
        return ListTile(
          leading: const Icon(Icons.folder_rounded),
          title: Text(tr('Save received files to')),
          subtitle: Text(
            s.saveFolder.isEmpty
                ? tr('Downloads/BeamX (default)')
                : s.saveFolder,
          ),
          trailing: Wrap(
            spacing: 4,
            children: [
              if (s.saveFolder.isNotEmpty)
                TextButton(
                  onPressed: () => st.update((x) => x.copyWith(saveFolder: '')),
                  child: Text(tr('Default')),
                ),
              FilledButton.tonal(
                onPressed: () async {
                  final uri = await FilePicker.pickDirectory();
                  if (uri != null && uri.scheme == 'file') {
                    st.update((x) => x.copyWith(saveFolder: uri.toFilePath()));
                  }
                },
                child: Text(tr('Change')),
              ),
            ],
          ),
        );
      },
    ),
  SettingsEntry(
    msg('Security & privacy'),
    msg('Clipboard sync'),
    'copy paste',
    (c, st, s) {
      return DropdownRow<ClipboardSync>(
        title: tr('Clipboard sync'),
        icon: Icons.content_paste_rounded,
        value: s.clipboardSync,
        items: {for (final v in ClipboardSync.values) v: v.label},
        onChanged: (v) => st.update((x) => x.copyWith(clipboardSync: v)),
      );
    },
  ),
  SettingsEntry(
    msg('Security & privacy'),
    msg('Trusted devices'),
    'trust remember forget remove',
    (c, st, s) {
      final trust = AppScope.of(c).trust;
      return ValueListenableBuilder<List<TrustedDevice>>(
        valueListenable: trust.trustedByMe,
        builder: (c, list, _) => ExpansionTile(
          leading: const Icon(Icons.verified_user_rounded),
          title: Text(tr('Trusted devices')),
          subtitle: Text(
            list.isEmpty
                ? tr(
                    'None. Tick "Trust this device" when allowing a connection.',
                  )
                : tr('{count} can connect without a code', {
                    'count': list.length,
                  }),
          ),
          children: [
            for (final d in list)
              ListTile(
                title: Text(d.name),
                subtitle: Text(
                  tr('{platform} · added {date}', {
                    'platform': d.platform,
                    'date': d.added.toLocal().toString().substring(0, 10),
                  }),
                ),
                trailing: TextButton(
                  onPressed: () => trust.untrust(d.id),
                  child: Text(tr('Remove')),
                ),
              ),
          ],
        ),
      );
    },
  ),
  SettingsEntry(
    msg('Security & privacy'),
    msg('Visible to nearby devices'),
    'discoverable hidden',
    (c, st, s) {
      return SwitchListTile(
        secondary: const Icon(Icons.wifi_tethering_rounded),
        title: Text(tr('Visible to nearby devices')),
        value: s.discoverable,
        onChanged: (v) => st.update((x) => x.copyWith(discoverable: v)),
      );
    },
  ),

  // About
  SettingsEntry(
    msg('About'),
    msg('About BeamX'),
    'version licence license copyright rajeev development',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.info_outline_rounded),
        title: Text(tr('About BeamX')),
        subtitle: Text(
          tr('Version {version} · {copyright}', {
            'version': Credits.version,
            'copyright': Credits.copyright,
          }),
        ),
        onTap: () => showAboutDialog(
          context: c,
          applicationName: 'BeamX',
          applicationVersion: Credits.version,
          applicationIcon: const Icon(Icons.cast_rounded, size: 40),
          applicationLegalese: tr(
            '© 2026 Rajeev Development.\n'
            'Free and open source under the GNU GPL v3. "BeamX" is a name of '
            'Rajeev Development.',
          ),
          children: [
            const SizedBox(height: 16),
            SelectableText(
              tr(
                'Official downloads and source code:\n'
                'https://github.com/Rajeev0007/BeamX',
              ),
            ),
          ],
        ),
      );
    },
  ),
  SettingsEntry(
    msg('About'),
    msg('Terms of Service'),
    'tos terms legal agreement',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.gavel_rounded),
        title: Text(tr('Terms of Service')),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => LegalScreen.open(c, tr('Terms of Service'), 'TERMS.md'),
      );
    },
  ),
  SettingsEntry(msg('About'), msg('Privacy Policy'), 'privacy data policy', (
    c,
    st,
    s,
  ) {
    return ListTile(
      leading: const Icon(Icons.privacy_tip_rounded),
      title: Text(tr('Privacy Policy')),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => LegalScreen.open(c, tr('Privacy Policy'), 'PRIVACY.md'),
    );
  }),
  SettingsEntry(
    msg('About'),
    msg('Copy diagnostics log'),
    'bug report log debug problem',
    (c, st, s) {
      return ListTile(
        leading: const Icon(Icons.bug_report_rounded),
        title: Text(tr('Copy diagnostics log')),
        subtitle: Text(
          tr(
            'Connection events from this app session, without '
            'passwords or codes. Paste it into a bug report.',
          ),
        ),
        onTap: () async {
          final text = DiagLog.isEmpty ? tr('No events yet') : DiagLog.text;
          await Clipboard.setData(
            ClipboardData(text: 'BeamX ${AppPlatform.name}\n$text'),
          );
          if (c.mounted) {
            ScaffoldMessenger.of(c).showSnackBar(
              SnackBar(content: Text(tr('Diagnostics log copied'))),
            );
          }
        },
      );
    },
  ),
  SettingsEntry(msg('About'), msg('Reset all settings'), 'default restore', (
    c,
    st,
    s,
  ) {
    return ListTile(
      leading: Icon(
        Icons.restart_alt_rounded,
        color: Theme.of(c).colorScheme.error,
      ),
      title: Text(tr('Reset all settings')),
      onTap: () async {
        final ok = await showDialog<bool>(
          context: c,
          builder: (d) => AlertDialog(
            title: Text(tr('Reset all settings?')),
            content: Text(tr('Every option returns to its default value.')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: Text(tr('Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(d, true),
                child: Text(tr('Reset')),
              ),
            ],
          ),
        );
        if (ok ?? false) st.reset();
      },
    );
  }),
];
