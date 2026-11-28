import 'dart:async';

import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import 'titli_call.dart';
import 'titli_gifts.dart';
import 'titli_live.dart';

/// A ready-made full-screen call UI: remote video (or an avatar for audio calls),
/// a picture-in-picture self view, and microphone, camera, flip and hang-up controls.
///
/// ```dart
/// final call = await TitliCall.connect(url: url, token: token, video: true);
/// Navigator.of(context).push(MaterialPageRoute(
///   builder: (_) => TitliCallScreen(call: call, title: 'Asha'),
/// ));
/// ```
class TitliCallScreen extends StatefulWidget {
  const TitliCallScreen({
    super.key,
    required this.call,
    this.title,
    this.onEnded,
    this.accentColor = const Color(0xFF6D4AFF),
    this.disposeCallOnClose = true,
    this.onLiveEvent,
    this.liveStrings = const TitliLiveStrings(),
    this.giftCatalog,
    this.onSendGift,
    this.giftStrings = const TitliGiftStrings(),
    this.onGiftsReloadNeeded,
  });

  final TitliCall call;

  /// Shown at the top, usually the other person's display name.
  final String? title;

  /// Called once when the call ends, with the reason.
  final void Function(TitliCallEndReason reason)? onEnded;
  final Color accentColor;

  /// Dispose the [TitliCall] when this screen is removed.
  final bool disposeCallOnClose;

  /// Viewer mode: called for every live event (chat, gift, host away/back, viewers, ended, kicked).
  /// In a 1:1 call: called with the [TitliLiveGiftEvent] of each gift this user sent.
  final void Function(TitliLiveEvent event)? onLiveEvent;

  /// The gift list your backend relays from `GET /v1/gifts` (a [TitliGiftCatalog], or the JSON map or string).
  /// Same as `call.gifts.setCatalog(...)`.
  final Object? giftCatalog;

  /// Your backend call that sends one gift. Same as `call.gifts.onSendGift = ...`. The gift button and sheet show
  /// only when gifts are enabled in the catalog, it has at least one gift, and this handler is set.
  final TitliSendGiftHandler? onSendGift;

  /// Texts of the gift button and sheet.
  final TitliGiftStrings giftStrings;

  /// Called when a send from the gift sheet was refused because the gift is gone
  /// ([TitliGiftErrorCode.giftUnavailable]) or its price changed ([TitliGiftErrorCode.giftPriceChanged]): fetch
  /// the list from your backend again and call `call.gifts.setCatalog(...)`. The error carries the gift
  /// (`error.request?.giftId`) and, for a changed price, the new price (`error.price`), which the sheet already
  /// shows.
  final void Function(TitliGiftError error)? onGiftsReloadNeeded;

  /// Viewer mode: texts on the live screen.
  final TitliLiveStrings liveStrings;

  @override
  State<TitliCallScreen> createState() => _TitliCallScreenState();
}

class _TitliCallScreenState extends State<TitliCallScreen> {
  bool _reported = false;
  StreamSubscription<TitliLiveEvent>? _liveSub;
  Route<void>? _giftSheet;
  NavigatorState? _giftSheetNavigator;

  TitliCall get call => widget.call;

  @override
  void initState() {
    super.initState();
    call.state.addListener(_onState);
    call.liveEnd.addListener(_closeGiftSheet);
    if (widget.giftCatalog != null) call.gifts.setCatalog(widget.giftCatalog);
    if (widget.onSendGift != null) call.gifts.onSendGift = widget.onSendGift;
    _liveSub = call.liveEvents.listen((e) => widget.onLiveEvent?.call(e));
  }

  @override
  void didUpdateWidget(TitliCallScreen old) {
    super.didUpdateWidget(old);
    final catalog = widget.giftCatalog != old.giftCatalog ? widget.giftCatalog : null;
    final handler = widget.onSendGift != old.onSendGift ? widget.onSendGift : null;
    if (catalog == null && handler == null) return;
    // The controller notifies its listeners, which must not happen while the tree is being built: apply after
    // this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (catalog != null && identical(catalog, widget.giftCatalog)) call.gifts.setCatalog(catalog);
      if (handler != null && identical(handler, widget.onSendGift)) call.gifts.onSendGift = handler;
    });
  }

  void _openGifts() {
    if (_giftSheet != null || !call.gifts.canSend) return;
    final navigator = Navigator.of(context);
    final route = ModalBottomSheetRoute<void>(
      backgroundColor: const Color(0xFF161C30),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _GiftSheet(gifts: call.gifts, strings: widget.giftStrings, accent: widget.accentColor, onReloadNeeded: (e) => widget.onGiftsReloadNeeded?.call(e)),
    );
    _giftSheet = route;
    _giftSheetNavigator = navigator;
    navigator.push(route).whenComplete(() {
      if (identical(_giftSheet, route)) {
        _giftSheet = null;
        _giftSheetNavigator = null;
      }
    });
  }

  /// Takes the gift sheet off the navigator at once (no animation), so that a `Navigator.pop` in `onEnded` closes
  /// the call screen and not the sheet.
  void _closeGiftSheet() {
    final route = _giftSheet;
    final navigator = _giftSheetNavigator;
    _giftSheet = null;
    _giftSheetNavigator = null;
    if (route != null && navigator != null && navigator.mounted && route.isActive) navigator.removeRoute(route);
  }

  void _onState() {
    if (call.state.value == TitliCallState.ended && !_reported) {
      _reported = true;
      _closeGiftSheet();
      widget.onEnded?.call(call.endReason.value ?? TitliCallEndReason.connectionLost);
    }
  }

  @override
  void dispose() {
    _liveSub?.cancel();
    call.state.removeListener(_onState);
    call.liveEnd.removeListener(_closeGiftSheet);
    final sheet = _giftSheet;
    final sheetNavigator = _giftSheetNavigator;
    if (sheet != null && sheetNavigator != null) {
      // Not from inside dispose (the tree is locked): right after this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (sheetNavigator.mounted && sheet.isActive) sheetNavigator.removeRoute(sheet);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    if (widget.disposeCallOnClose) call.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F1424),
      body: ValueListenableBuilder<TitliCallState>(
        valueListenable: call.state,
        builder: (context, state, _) {
          if (state == TitliCallState.ended) return _EndedView(call: call, accent: widget.accentColor, liveStrings: widget.liveStrings);
          if (call.isViewer) {
            return _ViewerStage(call: call, title: widget.title, strings: widget.liveStrings, giftStrings: widget.giftStrings, onGifts: _openGifts);
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              _RemoteView(call: call, title: widget.title),
              if (call.video) _SelfView(call: call),
              SafeArea(child: _TopBar(call: call, title: widget.title, state: state)),
              Positioned(
                left: 12,
                right: 12,
                bottom: 112,
                child: SafeArea(
                  child: IgnorePointer(
                    child: _GiftToasts(call: call, text: (e) => widget.giftStrings.youSent(e.gift.count, e.gift.name)),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: SafeArea(child: _Controls(call: call, accent: widget.accentColor, giftLabel: widget.giftStrings.gifts, onGifts: _openGifts)),
              ),
            ],
          );
        },
      ),
    );
  }
}

String _fmt(Duration d) {
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.call, required this.title, required this.state});
  final TitliCall call;
  final String? title;
  final TitliCallState state;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title ?? 'Call', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                ValueListenableBuilder<List<TitliParticipant>>(
                  valueListenable: call.participants,
                  builder: (context, ps, _) => ValueListenableBuilder<Duration>(
                    valueListenable: call.duration,
                    builder: (context, d, _) {
                      final label = state == TitliCallState.reconnecting
                          ? 'Reconnecting…'
                          : ps.isEmpty
                              ? 'Waiting for the other person'
                              : _fmt(d);
                      return Text(label, style: const TextStyle(color: Color(0xFFB8C0D9), fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]));
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteView extends StatelessWidget {
  const _RemoteView({required this.call, required this.title});
  final TitliCall call;
  final String? title;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<TitliParticipant>>(
      valueListenable: call.participants,
      builder: (context, ps, _) {
        final p = ps.isEmpty ? null : ps.first;
        final track = p?.videoTrack;
        if (track != null) {
          return lk.VideoTrackRenderer(track, fit: lk.VideoViewFit.cover);
        }
        final name = p?.name ?? title ?? '';
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 56,
                backgroundColor: const Color(0xFF26304B),
                child: Text(name.isEmpty ? '•' : name.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w600)),
              ),
              if (p != null && !p.microphoneEnabled) ...[
                const SizedBox(height: 14),
                const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.mic_off, color: Color(0xFFB8C0D9), size: 16),
                  SizedBox(width: 6),
                  Text('Muted', style: TextStyle(color: Color(0xFFB8C0D9))),
                ]),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SelfView extends StatelessWidget {
  const _SelfView({required this.call});
  final TitliCall call;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      right: 16,
      top: MediaQuery.paddingOf(context).top + 72,
      width: 108,
      height: 152,
      child: ValueListenableBuilder<lk.VideoTrack?>(
        valueListenable: call.localVideoTrack,
        builder: (context, track, _) => ValueListenableBuilder<bool>(
          valueListenable: call.cameraEnabled,
          builder: (context, on, _) => ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              color: const Color(0xFF26304B),
              child: track != null && on
                  ? lk.VideoTrackRenderer(track, fit: lk.VideoViewFit.cover, mirrorMode: lk.VideoViewMirrorMode.mirror)
                  : const Center(child: Icon(Icons.videocam_off, color: Color(0xFFB8C0D9))),
            ),
          ),
        ),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.call, required this.accent, required this.giftLabel, required this.onGifts});
  final TitliCall call;
  final Color accent;
  final String giftLabel;
  final VoidCallback onGifts;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: call.microphoneEnabled,
            builder: (context, on, _) => _RoundButton(
              icon: on ? Icons.mic : Icons.mic_off,
              label: on ? 'Mute' : 'Unmute',
              active: on,
              onTap: call.toggleMicrophone,
            ),
          ),
          if (call.video) ...[
            const SizedBox(width: 18),
            ValueListenableBuilder<bool>(
              valueListenable: call.cameraEnabled,
              builder: (context, on, _) => _RoundButton(
                icon: on ? Icons.videocam : Icons.videocam_off,
                label: on ? 'Camera off' : 'Camera on',
                active: on,
                onTap: call.toggleCamera,
              ),
            ),
            const SizedBox(width: 18),
            _RoundButton(icon: Icons.cameraswitch, label: 'Flip camera', active: true, onTap: call.switchCamera),
          ],
          ListenableBuilder(
            listenable: call.gifts,
            builder: (context, _) => !call.gifts.canSend
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(left: 18),
                    child: _RoundButton(icon: Icons.card_giftcard, label: giftLabel, active: true, color: accent, onTap: () async => onGifts()),
                  ),
          ),
          const SizedBox(width: 18),
          _RoundButton(icon: Icons.call_end, label: 'Hang up', active: true, color: const Color(0xFFE5484D), onTap: call.hangUp),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.active, required this.onTap, this.color});
  final IconData icon;
  final String label;
  final bool active;
  final Future<void> Function() onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final bg = color ?? (active ? Colors.white.withValues(alpha: 0.14) : Colors.white);
    final fg = color != null ? Colors.white : (active ? Colors.white : const Color(0xFF0F1424));
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: bg,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onTap(),
          child: SizedBox(width: 60, height: 60, child: Icon(icon, color: fg, size: 26)),
        ),
      ),
    );
  }
}

class _EndedView extends StatelessWidget {
  const _EndedView({required this.call, required this.accent, required this.liveStrings});
  final TitliCall call;
  final Color accent;
  final TitliLiveStrings liveStrings;

  String _message(TitliCallEndReason? r) {
    switch (r) {
      case TitliCallEndReason.hungUp:
        return 'You left the call';
      case TitliCallEndReason.endedByServer:
        return 'The call has ended';
      case TitliCallEndReason.removed:
        return 'You were removed from the call';
      case TitliCallEndReason.joinedElsewhere:
        return 'You joined this call on another device';
      case TitliCallEndReason.failedToConnect:
        return 'Could not connect. Check your network and try again.';
      case TitliCallEndReason.connectionLost:
      case null:
        return 'The connection was lost';
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.call_end, color: accent, size: 48),
              const SizedBox(height: 16),
              Text(
                call.isViewer && call.liveEnd.value != null
                    ? (call.liveEnd.value is TitliLiveKickedEvent ? liveStrings.kicked : liveStrings.ended)
                    : _message(call.endReason.value),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
              ),
              if (!call.isViewer) ...[
                const SizedBox(height: 6),
                Text(_fmt(call.duration.value), style: const TextStyle(color: Color(0xFFB8C0D9), fontFeatures: [FontFeature.tabularFigures()])),
              ],
              const SizedBox(height: 24),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: accent),
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- viewer mode

/// Viewer mode: the host's relayed video full-screen (her audio plays on its own), a Titli watermark, the latest
/// chat lines, gift toasts, a host-away banner, the viewer count, a leave button and the end message.
class _ViewerStage extends StatefulWidget {
  const _ViewerStage({required this.call, required this.title, required this.strings, required this.giftStrings, required this.onGifts});
  final TitliCall call;
  final String? title;
  final TitliLiveStrings strings;
  final TitliGiftStrings giftStrings;
  final VoidCallback onGifts;

  @override
  State<_ViewerStage> createState() => _ViewerStageState();
}

class _ViewerStageState extends State<_ViewerStage> {
  static const _chatLines = 5;

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    final s = widget.strings;
    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<TitliParticipant?>(
          valueListenable: call.liveHost,
          builder: (context, host, _) {
            final track = host?.videoTrack;
            if (track != null) return lk.VideoTrackRenderer(track, fit: lk.VideoViewFit.cover);
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(color: Colors.white),
                const SizedBox(height: 14),
                Text(s.waitingForHost, style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 15)),
              ]),
            );
          },
        ),
        const IgnorePointer(
          child: Column(children: [
            SizedBox(height: 150, width: double.infinity, child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x8C000000), Color(0x00000000)])))),
            Spacer(),
            SizedBox(height: 240, width: double.infinity, child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0x99000000)])))),
          ]),
        ),
        SafeArea(
          child: Stack(children: [
            // top bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: const Color(0xFFE5484D), borderRadius: BorderRadius.circular(6)),
                  child: Text(s.live, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: ValueListenableBuilder<TitliParticipant?>(
                    valueListenable: call.liveHost,
                    builder: (context, host, _) => Text(widget.title ?? host?.name ?? '',
                        overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                ),
                ValueListenableBuilder<int?>(
                  valueListenable: call.liveViewers,
                  builder: (context, n, _) => n == null
                      ? const SizedBox.shrink()
                      : Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(color: const Color(0x59000000), borderRadius: BorderRadius.circular(99)),
                          child: Text(s.viewers(n), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
                        ),
                ),
                const Spacer(),
                Semantics(
                  button: true,
                  label: s.leave,
                  child: Material(
                    color: const Color(0x66000000),
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: call.hangUp,
                      child: const SizedBox(width: 40, height: 40, child: Icon(Icons.close, color: Colors.white, size: 22)),
                    ),
                  ),
                ),
              ]),
            ),
            // watermark
            Positioned(
              top: 60,
              right: 16,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: Text(s.watermark,
                      style: const TextStyle(color: Color(0x80FFFFFF), fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: 0.4, shadows: [Shadow(color: Color(0x66000000), blurRadius: 4)])),
                ),
              ),
            ),
            // host away
            Positioned(
              top: 96,
              left: 16,
              right: 16,
              child: ValueListenableBuilder<bool>(
                valueListenable: call.liveHostAway,
                builder: (context, away, _) => !away
                    ? const SizedBox.shrink()
                    : Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(color: const Color(0xB3141000), borderRadius: BorderRadius.circular(99)),
                          child: Text(s.hostAway, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFFD58A), fontSize: 13, fontWeight: FontWeight.w600)),
                        ),
                      ),
              ),
            ),
            // gifts + chat
            Positioned(
              left: 12,
              right: 72,
              bottom: 16,
              child: IgnorePointer(
                child: ValueListenableBuilder<List<TitliLiveChatEvent>>(
                  valueListenable: call.liveChat,
                  builder: (context, chat, _) {
                    final lines = chat.length > _chatLines ? chat.sublist(chat.length - _chatLines) : chat;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _GiftToasts(call: call, text: (e) => s.giftSent(e.from.name, e.gift.count, e.gift.name)),
                        for (final m in lines)
                          Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(color: const Color(0x59000000), borderRadius: BorderRadius.circular(12)),
                            child: Text.rich(
                              TextSpan(children: [
                                TextSpan(
                                  text: '${m.from.name.isEmpty ? '…' : m.from.name} ',
                                  style: TextStyle(color: m.from.role == 'host' ? const Color(0xFFFFB224) : const Color(0xBFFFFFFF), fontWeight: FontWeight.w700),
                                ),
                                TextSpan(text: m.text),
                              ]),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.35),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            // gift button (only with a gift list and a send handler)
            Positioned(
              right: 12,
              bottom: 16,
              child: ListenableBuilder(
                listenable: call.gifts,
                builder: (context, _) => !call.gifts.canSend
                    ? const SizedBox.shrink()
                    : Semantics(
                        button: true,
                        label: widget.giftStrings.gifts,
                        child: Material(
                          color: const Color(0xD96D4AFF),
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: widget.onGifts,
                            child: const SizedBox(width: 48, height: 48, child: Icon(Icons.card_giftcard, color: Colors.white, size: 24)),
                          ),
                        ),
                      ),
              ),
            ),
          ]),
        ),
        // end message
        ValueListenableBuilder<TitliLiveEvent?>(
          valueListenable: call.liveEnd,
          builder: (context, end, _) => end == null
              ? const SizedBox.shrink()
              : Container(
                  color: const Color(0xB80A0B1F),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(end is TitliLiveKickedEvent ? s.kicked : s.ended,
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- gifts

/// The last few gift events as pills ("name sent N x Gift"), each for 4 seconds.
class _GiftToasts extends StatefulWidget {
  const _GiftToasts({required this.call, required this.text});
  final TitliCall call;
  final String Function(TitliLiveGiftEvent event) text;

  @override
  State<_GiftToasts> createState() => _GiftToastsState();
}

class _GiftToastsState extends State<_GiftToasts> {
  final List<({int key, String text})> _toasts = [];
  final Set<Timer> _timers = {};
  int _seq = 0;
  StreamSubscription<TitliLiveEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.call.liveEvents.listen((e) {
      if (e is! TitliLiveGiftEvent || !mounted) return;
      final key = ++_seq;
      setState(() {
        if (_toasts.length >= 3) _toasts.removeAt(0);
        _toasts.add((key: key, text: widget.text(e)));
      });
      late final Timer t;
      t = Timer(const Duration(seconds: 4), () {
        _timers.remove(t);
        if (mounted) setState(() => _toasts.removeWhere((x) => x.key == key));
      });
      _timers.add(t);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final t in _toasts)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: const Color(0xD96D4AFF), borderRadius: BorderRadius.circular(99)),
            child: Text('\u{1F381} ${t.text}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
          ),
      ],
    );
  }
}

/// The gift sheet: a grid of icon, name and price, a count stepper and Send.
class _GiftSheet extends StatefulWidget {
  const _GiftSheet({required this.gifts, required this.strings, required this.accent, this.onReloadNeeded});
  final TitliGifts gifts;
  final TitliGiftStrings strings;
  final Color accent;
  final void Function(TitliGiftError error)? onReloadNeeded;

  @override
  State<_GiftSheet> createState() => _GiftSheetState();
}

class _GiftSheetState extends State<_GiftSheet> {
  static const _muted = Color(0xFFB8C0D9);
  String? _selectedId;
  int _count = 1;
  String? _error;

  // "Busy" is the controller's own flag, not a copy: it is right when the sheet is opened again during a send,
  // and it is set before the first await of send(), so a second tap in the same frame is refused here.
  bool get _busy => widget.gifts.sending;

  Future<void> _send(TitliGift gift) async {
    if (_busy) return;
    final onReload = widget.onReloadNeeded;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    // The app's language: an error is shown in Hindi when the app runs in Hindi and the answer carried Hindi.
    final language = Localizations.maybeLocaleOf(context)?.languageCode;
    setState(() => _error = null);
    try {
      await widget.gifts.send(gift, count: _count.clamp(1, widget.gifts.maxCount));
      if (mounted && route != null && route.isActive) {
        if (route.isCurrent) {
          navigator.pop();
        } else {
          navigator.removeRoute(route);
        }
      }
    } on TitliGiftError catch (e) {
      if (mounted) setState(() => _error = e.userMessageFor(language) ?? widget.strings.failed);
      if (e.code == TitliGiftErrorCode.giftPriceChanged || e.code == TitliGiftErrorCode.giftUnavailable) {
        try {
          onReload?.call(e);
        } catch (err) {
          debugPrint('titli_video_sdk: onGiftsReloadNeeded threw: $err');
        }
      }
    }
  }

  void _step(int by) => setState(() => _count = (_count + by).clamp(1, widget.gifts.maxCount));

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return ListenableBuilder(
      listenable: widget.gifts,
      builder: (context, _) {
        final list = widget.gifts.gifts;
        final selected = list.where((g) => g.giftId == _selectedId).firstOrNull ?? list.firstOrNull;
        final canSend = selected != null && !_busy && widget.gifts.canSend;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(child: Text(s.gifts, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
                    IconButton(tooltip: s.close, onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.close, color: _muted)),
                  ]),
                  Flexible(
                    child: GridView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 96, mainAxisExtent: 108, crossAxisSpacing: 8, mainAxisSpacing: 8),
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final g = list[i];
                        final on = g.giftId == selected?.giftId;
                        return Semantics(
                          button: true,
                          selected: on,
                          label: '${g.name}, ${g.priceLabel}',
                          excludeSemantics: true,
                          child: Material(
                            color: on ? widget.accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.06),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(color: on ? widget.accent : Colors.transparent, width: 1.5),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _busy ? null : () => setState(() {
                                    _selectedId = g.giftId;
                                    _error = null;
                                  }),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                  SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: g.iconUrl == null
                                        ? const Icon(Icons.card_giftcard, color: _muted, size: 32)
                                        : Image.network(g.iconUrl!, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.card_giftcard, color: _muted, size: 32)),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                                  Text(g.priceLabel, maxLines: 1, style: const TextStyle(color: _muted, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
                                ]),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(color: Color(0xFFFF9B9E), fontSize: 13))),
                    ),
                  Row(children: [
                    IconButton(tooltip: s.fewer, onPressed: _busy || _count <= 1 ? null : () => _step(-1), icon: const Icon(Icons.remove_circle_outline), color: Colors.white, disabledColor: Colors.white24),
                    SizedBox(
                      width: 32,
                      child: Text('$_count', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
                    ),
                    IconButton(tooltip: s.more, onPressed: _busy || _count >= widget.gifts.maxCount ? null : () => _step(1), icon: const Icon(Icons.add_circle_outline), color: Colors.white, disabledColor: Colors.white24),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: widget.accent, disabledBackgroundColor: Colors.white12, disabledForegroundColor: Colors.white54, minimumSize: const Size.fromHeight(48)),
                        onPressed: canSend ? () => _send(selected) : null,
                        child: Text(
                          _busy ? s.sending : (selected == null ? s.send : s.total(s.send, titliFormatGiftPrice(selected.price * _count, selected.currency))),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
