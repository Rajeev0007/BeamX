import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/format.dart';
import '../../core/platform.dart';
import '../../l10n/strings.dart';
import '../../models/settings.dart';
import '../../services/session/beam_session.dart';
import '../../services/session/transfer_service.dart';
import '../../widgets/page_header.dart';

class TransfersScreen extends StatelessWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final store = scope.settings;
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        PageHeader(
          title: tr('Transfers'),
          subtitle: tr('Files and clipboard between connected devices'),
          trailing: ListenableBuilder(
            listenable: scope.transfers,
            builder: (context, _) => scope.transfers.items.isEmpty
                ? const SizedBox.shrink()
                : TextButton(
                    onPressed: scope.transfers.clearFinished,
                    child: Text(tr('Clear')),
                  ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ValueListenableBuilder<BeamSession?>(
            valueListenable: scope.connection.session,
            builder: (context, session, _) =>
                _SendCard(session: session, scheme: scheme, t: t),
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Card(
            child: ListenableBuilder(
              listenable: store,
              builder: (context, _) => ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                leading: const Icon(Icons.content_paste_rounded),
                title: Text(tr('Shared clipboard')),
                subtitle: Text(
                  tr(
                    '{mode} · text copied on one device can be pasted on the '
                    'other while connected',
                    {'mode': store.value.clipboardSync.label},
                  ),
                ),
                trailing: Switch(
                  value: store.value.clipboardSync != ClipboardSync.off,
                  onChanged: (v) => store.update(
                    (x) => x.copyWith(
                      clipboardSync: v ? ClipboardSync.both : ClipboardSync.off,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        ListenableBuilder(
          listenable: scope.transfers,
          builder: (context, _) {
            final items = scope.transfers.items;
            if (items.isEmpty) {
              return Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 40,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr('No transfers yet'),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [for (final i in items) _TransferTile(item: i)],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SendCard extends StatefulWidget {
  const _SendCard({
    required this.session,
    required this.scheme,
    required this.t,
  });
  final BeamSession? session;
  final ColorScheme scheme;
  final TextTheme t;

  @override
  State<_SendCard> createState() => _SendCardState();
}

class _SendCardState extends State<_SendCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final card = _card(context);
    if (!AppPlatform.isDesktop) return card;
    return DropTarget(
      onDragEntered: (_) => setState(() => _hover = true),
      onDragExited: (_) => setState(() => _hover = false),
      onDragDone: (d) {
        setState(() => _hover = false);
        final s = widget.session;
        final paths = [
          for (final f in d.files)
            if (f is DropItemFile && f.path.isNotEmpty) f.path,
        ];
        if (s != null && paths.isNotEmpty && s.link.ready.value) {
          s.link.sendPaths(paths);
        }
      },
      child: card,
    );
  }

  Widget _card(BuildContext context) {
    final s = widget.session;
    final scheme = widget.scheme;
    final t = widget.t;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: _hover ? scheme.primary : scheme.outlineVariant,
          width: 2,
        ),
        color: _hover ? scheme.primaryContainer : scheme.surfaceContainerLow,
      ),
      child: Column(
        children: [
          Icon(Icons.upload_file_rounded, size: 44, color: scheme.primary),
          const SizedBox(height: 12),
          Text(
            s == null
                ? tr('Not connected')
                : tr('Send files to {name}', {'name': s.peerName}),
            style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            s == null
                ? tr('Start a session from Devices to send files')
                : AppPlatform.isDesktop
                ? tr(
                    'Drop files here or choose them. They\'ll be asked to '
                    'accept each one.',
                  )
                : tr('They\'ll be asked to accept each file'),
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          if (s != null) ...[
            const SizedBox(height: 16),
            ValueListenableBuilder<bool>(
              valueListenable: s.link.ready,
              builder: (context, ready, _) => FilledButton.icon(
                onPressed: ready ? s.link.pickAndSend : null,
                icon: const Icon(Icons.attach_file_rounded),
                label: Text(ready ? tr('Choose files') : tr('Connecting…')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({required this.item});
  final TransferItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final out = item.direction == TransferDirection.outgoing;
    final status = switch (item.status) {
      TransferStatus.waiting =>
        out
            ? tr('Waiting for {name} to accept', {'name': item.peer})
            : tr('Waiting'),
      TransferStatus.active => tr('{done} of {total}', {
        'done': formatBytes(item.transferred),
        'total': formatBytes(item.size),
      }),
      TransferStatus.done =>
        out
            ? tr('Sent to {name} · {size}', {
                'name': item.peer,
                'size': formatBytes(item.size),
              })
            : tr('Saved to {path}', {'path': item.path ?? tr('Downloads')}),
      TransferStatus.declined => tr('{name} declined', {'name': item.peer}),
      TransferStatus.failed => tr('Failed: {error}', {
        'error': tr(item.error ?? msg('unknown error')),
      }),
    };
    final icon = switch (item.status) {
      TransferStatus.done => Icons.check_circle_rounded,
      TransferStatus.failed || TransferStatus.declined => Icons.error_rounded,
      _ => out ? Icons.north_east_rounded : Icons.south_west_rounded,
    };
    final color = switch (item.status) {
      TransferStatus.done => Colors.green,
      TransferStatus.failed || TransferStatus.declined => scheme.error,
      _ => scheme.primary,
    };
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(status, maxLines: 2),
          if (item.status == TransferStatus.active)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: LinearProgressIndicator(value: item.progress),
            ),
        ],
      ),
    );
  }
}
