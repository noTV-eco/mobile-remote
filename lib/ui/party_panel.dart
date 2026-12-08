import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/remote_api.dart';
import '../i18n/strings.dart';
import '../models/remote_models.dart';
import '../theme.dart';
import 'widgets.dart';

String _hhmm(double epochSec) {
  final d = DateTime.fromMillisecondsSinceEpoch((epochSec * 1000).round());
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Host controls for Pass the Aux (`/app/api/aux/session*`): start, PIN + guest link, queue, guests.
class PartyPanel extends StatefulWidget {
  const PartyPanel({
    super.key,
    required this.api,
    required this.onUnauthorized,
    this.hostName = '',
    this.pollEvery = const Duration(seconds: 8),
  });

  final RemoteApi api;
  final VoidCallback onUnauthorized;
  final String hostName;

  /// Guests add songs from their phones; the host view refreshes on this interval while visible.
  final Duration? pollEvery;

  @override
  State<PartyPanel> createState() => _PartyPanelState();
}

class _PartyPanelState extends State<PartyPanel> {
  AuxSession? _session;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    final every = widget.pollEvery;
    if (every != null) _poll = Timer.periodic(every, (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _toast(String msg) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _load({bool quiet = false}) async {
    if (_busy && quiet) return;
    if (!quiet) setState(() => _loading = true);
    try {
      final s = await widget.api.getAuxSession();
      if (mounted) {
        setState(() {
          _session = s;
          _error = null;
          _loading = false;
        });
      }
    } on UnauthorizedException {
      widget.onUnauthorized();
    } catch (e) {
      if (mounted && !quiet) {
        setState(() {
          _error = friendlyError(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _do(Future<AuxSession?> Function() op, {String? done}) async {
    if (_busy) return;
    Haptics.tap();
    setState(() => _busy = true);
    try {
      final s = await op();
      if (!mounted) return;
      setState(() {
        _session = s;
        _error = null;
      });
      if (done != null) _toast(done);
    } on UnauthorizedException {
      widget.onUnauthorized();
    } catch (e) {
      if (mounted) _toast(L.t('err_command', {'msg': friendlyError(e)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String message, String action, IconData icon) async {
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: Icon(icon, color: cs.error),
        content: Text(message, textAlign: TextAlign.center),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(L.t('cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _end() async {
    if (await _confirm(L.t('party_end_confirm'), L.t('party_end'), Icons.stop_circle_outlined)) {
      await _do(() => widget.api.controlAux('close'));
    }
  }

  Future<void> _kick(AuxGuest g) async {
    if (await _confirm(
      L.t('party_kick_confirm', {'name': g.nickname}),
      L.t('party_kick'),
      Icons.person_remove_outlined,
    )) {
      await _do(() => widget.api.controlAux('kick', guestId: g.guestId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = _session;
    final Widget content;
    if (_loading && s == null) {
      content = Padding(
        key: const ValueKey('loading'),
        padding: const EdgeInsets.all(Space.xxl),
        child: Column(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: Space.md),
            Text(L.t('party_loading'), style: theme.textTheme.bodyMedium),
          ],
        ),
      );
    } else if (_error != null && s == null) {
      content = StatusView(
        key: const ValueKey('error'),
        icon: Icons.error_outline_rounded,
        tone: StatusTone.error,
        compact: true,
        title: L.t('party_error_title'),
        message: _error,
        action: FilledButton.tonalIcon(
          onPressed: _load,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(L.t('retry')),
        ),
      );
    } else if (s == null) {
      content = _startCard(theme);
    } else {
      content = Column(
        key: const ValueKey('active'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _activeParty(theme, s),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, Space.xl),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: AnimatedSwitcher(duration: const Duration(milliseconds: 220), child: content),
            ),
          ),
        ],
      ),
    );
  }

  Widget _startCard(ThemeData theme) {
    final cs = theme.colorScheme;
    return Card(
      key: const ValueKey('start'),
      child: Padding(
        padding: const EdgeInsets.all(Space.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: Radii.mdAll),
              child: Icon(Icons.celebration_rounded, color: cs.onPrimaryContainer, size: 30),
            ),
            const SizedBox(height: Space.lg),
            Semantics(header: true, child: Text(L.t('party_title'), style: theme.textTheme.titleLarge)),
            const SizedBox(height: Space.sm),
            Text(
              L.t('party_intro'),
              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: Space.xl),
            FilledButton.icon(
              key: const Key('party-start'),
              onPressed: _busy ? null : () => _do(() => widget.api.startAuxSession(hostName: widget.hostName)),
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.play_arrow_rounded),
              label: Text(L.t('party_start')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _meta(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
      const SizedBox(width: Space.xs),
      Flexible(child: Text(text)),
    ],
  );

  List<Widget> _activeParty(ThemeData theme, AuxSession s) {
    final cs = theme.colorScheme;
    final sc = StatusColors.of(context);
    final statusColor = s.paused ? sc.pending : sc.online;
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(Space.lg + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: Space.md,
                runSpacing: Space.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: Text(L.t('party_title'), style: theme.textTheme.titleLarge),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: Space.sm + 2, vertical: Space.xs),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.14),
                      borderRadius: const BorderRadius.all(Radius.circular(99)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(s.paused ? Icons.pause_rounded : Icons.circle, size: 12, color: statusColor),
                        const SizedBox(width: Space.xs + 2),
                        Flexible(
                          child: Text(
                            s.paused ? L.t('party_pause') : L.t('party_active'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: statusColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (s.paused) ...[
                const SizedBox(height: Space.xs),
                Text(L.t('party_paused'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
              const SizedBox(height: Space.lg),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(Space.lg),
                decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: Radii.mdAll),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L.t('party_pin'),
                      style: theme.textTheme.labelMedium?.copyWith(color: cs.onPrimaryContainer),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: SelectableText(
                        s.pin,
                        key: const Key('party-pin'),
                        style: theme.textTheme.displaySmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 6,
                          color: cs.onPrimaryContainer,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    if (s.displayUrl.isNotEmpty) ...[
                      const SizedBox(height: Space.sm),
                      Text(
                        L.t('party_link'),
                        style: theme.textTheme.labelMedium?.copyWith(color: cs.onPrimaryContainer),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              s.displayUrl,
                              maxLines: 2,
                              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onPrimaryContainer),
                            ),
                          ),
                          IconButton(
                            tooltip: L.t('party_copy'),
                            color: cs.onPrimaryContainer,
                            icon: const Icon(Icons.copy_rounded),
                            onPressed: () async {
                              Haptics.tap();
                              await Clipboard.setData(ClipboardData(text: s.displayUrl));
                              _toast(L.t('party_copied'));
                            },
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: Space.md),
              Wrap(
                spacing: Space.lg,
                runSpacing: Space.xs,
                children: [
                  _meta(Icons.group_rounded, L.t('party_guests', {'count': s.guestsCount})),
                  if (s.expiresAt > 0) _meta(Icons.schedule_rounded, L.t('party_expires', {'time': _hhmm(s.expiresAt)})),
                ],
              ),
              const SizedBox(height: Space.lg),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : () => _do(() => widget.api.controlAux('skip')),
                    icon: const Icon(Icons.skip_next_rounded),
                    label: Text(L.t('party_skip')),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _do(() => widget.api.controlAux(s.paused ? 'resume' : 'pause')),
                    icon: Icon(s.paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                    label: Text(s.paused ? L.t('party_resume') : L.t('party_pause')),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _do(() => widget.api.controlAux('extend', ttlMinutes: 60)),
                    icon: const Icon(Icons.more_time_rounded),
                    label: Text(L.t('party_extend')),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _do(() => widget.api.startAuxSession(rotate: true, hostName: widget.hostName)),
                    icon: const Icon(Icons.pin_rounded),
                    label: Text(L.t('party_new_pin')),
                  ),
                  TextButton.icon(
                    key: const Key('party-end'),
                    onPressed: _busy ? null : _end,
                    style: TextButton.styleFrom(foregroundColor: cs.error),
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: Text(L.t('party_end')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: Space.sm),
      SectionHeader(
        s.queue.isEmpty ? L.t('party_queue') : '${L.t('party_queue')} (${s.queue.length})',
      ),
      if (s.queue.isEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Row(
              children: [
                Icon(Icons.queue_music_rounded, color: cs.onSurfaceVariant),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(L.t('party_queue_empty'), style: theme.textTheme.titleSmall),
                      const SizedBox(height: Space.xxs),
                      Text(
                        L.t('party_queue_empty_hint'),
                        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        )
      else
        ...s.queue.map(
          (q) => Card(
            key: ValueKey('queue-${q.id}'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.xs, Space.sm),
              child: Row(
                children: [
                  ArtworkBox(url: q.artwork, size: 48),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(q.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                        Text(
                          [
                            if (q.artist.isNotEmpty) q.artist,
                            if (q.addedByName.isNotEmpty) L.t('party_added_by', {'name': q.addedByName}),
                            if (q.votes > 0) L.t('party_votes', {'count': q.votes}),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: L.t('party_play_next'),
                    icon: const Icon(Icons.queue_play_next_rounded),
                    onPressed: _busy ? null : () => _do(() => widget.api.controlAux('play_next', queueItemId: q.id)),
                  ),
                  IconButton(
                    tooltip: L.t('party_remove'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: _busy ? null : () => _do(() => widget.api.controlAux('remove', queueItemId: q.id)),
                  ),
                ],
              ),
            ),
          ),
        ),
      if (s.guests.isNotEmpty) ...[
        const SizedBox(height: Space.sm),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            leading: const Icon(Icons.group_rounded),
            title: Text('${L.t('party_guest_list')} (${s.guests.length})', style: theme.textTheme.titleSmall),
            children: s.guests
                .map(
                  (g) => ListTile(
                    leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: cs.secondaryContainer,
                      foregroundColor: cs.onSecondaryContainer,
                      child: Text(g.nickname.isEmpty ? '?' : g.nickname.characters.first.toUpperCase()),
                    ),
                    title: Text(g.nickname, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: IconButton(
                      tooltip: L.t('party_kick'),
                      icon: const Icon(Icons.person_remove_outlined),
                      onPressed: _busy ? null : () => _kick(g),
                    ),
                  ),
                )
                .toList(),
          ),
        ),
      ],
    ];
  }
}
