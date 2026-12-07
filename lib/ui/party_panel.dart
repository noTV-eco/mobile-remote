import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/remote_api.dart';
import '../i18n/strings.dart';
import '../models/remote_models.dart';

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
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _do(Future<AuxSession?> Function() op, {String? done}) async {
    if (_busy) return;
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
      if (mounted) _toast(L.t('err_command', {'msg': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _end() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(L.t('party_end_confirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(L.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(L.t('party_end'))),
        ],
      ),
    );
    if (ok == true) await _do(() => widget.api.controlAux('close'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = _session;
    final children = <Widget>[];
    if (_loading && s == null) {
      children.add(
        Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            children: [const CircularProgressIndicator(), const SizedBox(height: 12), Text(L.t('party_loading'))],
          ),
        ),
      );
    } else if (_error != null && s == null) {
      children.addAll([
        const SizedBox(height: 24),
        const Icon(Icons.error_outline, size: 40),
        const SizedBox(height: 8),
        Text(_error!, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        Center(
          child: FilledButton.tonal(onPressed: _load, child: Text(L.t('retry'))),
        ),
      ]);
    } else if (s == null) {
      children.add(
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.celebration_rounded, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(L.t('party_title'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 10),
                Text(L.t('party_intro')),
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('party-start'),
                  onPressed: _busy ? null : () => _do(() => widget.api.startAuxSession(hostName: widget.hostName)),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(L.t('party_start')),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      children.addAll(_activeParty(theme, s));
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(14), children: children),
    );
  }

  List<Widget> _activeParty(ThemeData theme, AuxSession s) {
    final cs = theme.colorScheme;
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      L.t('party_title'),
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Chip(
                    avatar: Icon(
                      s.paused ? Icons.pause_circle : Icons.circle,
                      size: 14,
                      color: s.paused ? cs.tertiary : Colors.green,
                    ),
                    label: Text(s.paused ? L.t('party_pause') : L.t('party_active')),
                  ),
                ],
              ),
              if (s.paused) Text(L.t('party_paused'), style: TextStyle(color: cs.tertiary)),
              const SizedBox(height: 12),
              Text(L.t('party_pin'), style: theme.textTheme.labelMedium),
              SelectableText(
                s.pin,
                key: const Key('party-pin'),
                style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 4),
              ),
              if (s.displayUrl.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(L.t('party_link'), style: theme.textTheme.labelMedium),
                Row(
                  children: [
                    Expanded(child: SelectableText(s.displayUrl, maxLines: 2)),
                    IconButton(
                      tooltip: L.t('party_copy'),
                      icon: const Icon(Icons.copy_rounded),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: s.displayUrl));
                        _toast(L.t('party_copied'));
                      },
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.group_rounded, size: 18),
                      const SizedBox(width: 4),
                      Text(L.t('party_guests', {'count': s.guestsCount})),
                    ],
                  ),
                  if (s.expiresAt > 0)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.schedule_rounded, size: 18),
                        const SizedBox(width: 4),
                        Text(L.t('party_expires', {'time': _hhmm(s.expiresAt)})),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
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
      const SizedBox(height: 12),
      Text(L.t('party_queue'), style: theme.textTheme.titleSmall),
      const SizedBox(height: 6),
      if (s.queue.isEmpty)
        Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(L.t('party_queue_empty')))
      else
        ...s.queue.map(
          (q) => Card(
            child: ListTile(
              leading: q.artwork.isNotEmpty
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: CachedNetworkImage(
                        imageUrl: q.artwork,
                        width: 44,
                        height: 44,
                        fit: BoxFit.cover,
                        errorWidget: (_, _, _) => const Icon(Icons.music_note),
                      ),
                    )
                  : const Icon(Icons.music_note),
              title: Text(q.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  if (q.artist.isNotEmpty) q.artist,
                  if (q.addedByName.isNotEmpty) L.t('party_added_by', {'name': q.addedByName}),
                  if (q.votes > 0) L.t('party_votes', {'count': q.votes}),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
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
        const SizedBox(height: 12),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('${L.t('party_guest_list')} (${s.guests.length})', style: theme.textTheme.titleSmall),
          children: s.guests
              .map(
                (g) => ListTile(
                  dense: true,
                  leading: const Icon(Icons.person_outline),
                  title: Text(g.nickname),
                  trailing: IconButton(
                    tooltip: L.t('party_kick'),
                    icon: const Icon(Icons.person_remove_outlined),
                    onPressed: _busy ? null : () => _do(() => widget.api.controlAux('kick', guestId: g.guestId)),
                  ),
                ),
              )
              .toList(),
        ),
      ],
    ];
  }
}
