import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import 'titli_gifts.dart';
import 'titli_live.dart';

/// Viewer mode: how long the end message shows after `ended` / `kicked` before the SDK leaves.
const Duration _liveEndLeaveDelay = Duration(seconds: 3);
const int _liveChatKeep = 50;

/// Where a call is in its life.
enum TitliCallState { connecting, connected, reconnecting, ended }

/// Why a call ended.
enum TitliCallEndReason {
  /// This device hung up with [TitliCall.hangUp].
  hungUp,

  /// The server closed the call: your backend called `POST /v1/calls/{id}/end`,
  /// the account balance reached zero, the call hit its maximum duration, or
  /// an operator ended it. Billing is final when this arrives.
  endedByServer,

  /// Your backend removed this participant from the call.
  removed,

  /// The same end-user id joined the call from another device.
  joinedElsewhere,

  /// The network dropped and could not be restored.
  connectionLost,

  /// The first connection attempt failed (bad token, expired token, no network).
  failedToConnect,
}

/// A person in the call other than this device.
@immutable
class TitliParticipant {
  const TitliParticipant({
    required this.identity,
    required this.name,
    required this.isHost,
    required this.microphoneEnabled,
    required this.videoTrack,
  });

  /// The `end_user_id` your backend used when it minted this participant's token.
  final String identity;
  final String name;

  /// True when the token was minted with `role: "host"`.
  final bool isHost;
  final bool microphoneEnabled;

  /// The remote camera track, or null when the camera is off or the call is audio-only.
  final lk.VideoTrack? videoTrack;
}

/// One call on this device. Create it with [TitliCall.connect].
///
/// All durations shown here are for display only. Billing is measured on the
/// server from the media server's own join and leave events.
class TitliCall {
  TitliCall._(this.room, this.video, [this.isViewer = false, this.callId]);

  /// The id of this call: the `call_id` of a call or Live Hosts call, the `stream_ref` of a live you watch. Set by
  /// `TitliVideo.startCall` / `joinCall` / `liveHosts.startCall` / `liveStreams.watch` (Quick mode), or by the
  /// `callId` you pass to [connect]; null otherwise.
  final String? callId;

  /// Gifts of this call or live: the gift list from your backend, and sending through your backend.
  /// See [TitliGifts].
  final TitliGifts gifts = TitliGifts();

  /// The underlying LiveKit room, for advanced use.
  final lk.Room room;

  /// Whether this call publishes the camera.
  final bool video;

  /// True in viewer mode (live stream, subscribe-only): nothing is published and no permission is needed.
  final bool isViewer;

  final ValueNotifier<TitliCallState> state = ValueNotifier(TitliCallState.connecting);
  final ValueNotifier<List<TitliParticipant>> participants = ValueNotifier(const []);
  final ValueNotifier<bool> microphoneEnabled = ValueNotifier(false);
  final ValueNotifier<bool> cameraEnabled = ValueNotifier(false);
  final ValueNotifier<lk.VideoTrack?> localVideoTrack = ValueNotifier(null);

  /// Time since another participant first joined. Display only.
  final ValueNotifier<Duration> duration = ValueNotifier(Duration.zero);
  final ValueNotifier<TitliCallEndReason?> endReason = ValueNotifier(null);

  /// Viewer mode: the relayed host (`ls_host`) with her video track, or null until she is in the room.
  final ValueNotifier<TitliParticipant?> liveHost = ValueNotifier(null);

  /// Viewer mode: viewer count from the last `viewers` event, or null.
  final ValueNotifier<int?> liveViewers = ValueNotifier(null);

  /// Viewer mode: true between `host_away` and `host_back`.
  final ValueNotifier<bool> liveHostAway = ValueNotifier(false);

  /// Viewer mode: the most recent chat lines, oldest first (at most 50).
  final ValueNotifier<List<TitliLiveChatEvent>> liveChat = ValueNotifier(const []);

  /// Viewer mode: the [TitliLiveEndedEvent] or [TitliLiveKickedEvent] that ended the live, or null.
  final ValueNotifier<TitliLiveEvent?> liveEnd = ValueNotifier(null);

  final StreamController<TitliLiveEvent> _liveController = StreamController<TitliLiveEvent>.broadcast();
  void Function(TitliLiveEvent event)? _onLiveEvent;
  Timer? _liveEndTimer;
  TitliCallEndReason? _forcedReason;

  /// Viewer mode: every live event (chat, gift, host away/back, viewers, ended, kicked). In a 1:1 call: the
  /// [TitliLiveGiftEvent] of each gift this user sent.
  Stream<TitliLiveEvent> get liveEvents => _liveController.stream;

  lk.EventsListener<lk.RoomEvent>? _listener;
  Timer? _ticker;
  DateTime? _connectedAt;
  lk.CameraPosition _cameraPosition = lk.CameraPosition.front;
  bool _hangingUp = false;

  /// Joins the call.
  ///
  /// [url] and [token] come from your backend, which gets them from
  /// `POST /v1/calls/{call_id}/tokens` (`livekit_url` and `token`).
  /// Set [video] to false for audio calls; audio-call tokens cannot publish a camera.
  ///
  /// Viewer mode (Live Streamers Pool): pass a viewer token from `POST /v1/live-streams/:ref/join`. It is detected
  /// from the token (`video.canPublish == false`) or forced with `mode: TitliCallMode.viewer`. Nothing is published,
  /// no permission is needed, and live events arrive through [onLiveEvent] and [liveEvents].
  ///
  /// Gifts: pass the gift list your backend relays from `GET /v1/gifts` as [giftCatalog] (a [TitliGiftCatalog], or
  /// the JSON map or string) and your backend call as [onSendGift]; both can also be set later on [gifts]. In a
  /// 1:1 call [onLiveEvent] gets the `gift` event of every gift this user sent.
  ///
  /// [callId] is kept on the call as [callId] (optional, for your own use). Quick mode (`TitliVideo.startCall`,
  /// `TitliVideo.joinCall`, …) calls this for you.
  static Future<TitliCall> connect({
    required String url,
    required String token,
    bool video = true,
    bool startWithMicrophone = true,
    bool startWithCamera = true,
    TitliCallMode? mode,
    void Function(TitliLiveEvent event)? onLiveEvent,
    Object? giftCatalog,
    TitliSendGiftHandler? onSendGift,
    String? callId,
  }) async {
    final viewer = mode == TitliCallMode.viewer || (mode == null && isTitliViewerToken(token));
    if (viewer) return _connectViewer(url, token, onLiveEvent, giftCatalog, onSendGift, callId);
    final room = lk.Room(
      roomOptions: const lk.RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultCameraCaptureOptions: lk.CameraCaptureOptions(
          params: lk.VideoParametersPresets.h540_169,
        ),
      ),
    );
    final call = TitliCall._(room, video, false, callId);
    call._onLiveEvent = onLiveEvent;
    call._initGifts(giftCatalog, onSendGift);
    call._listen();
    call._listener?.on<lk.DataReceivedEvent>(call._onData); // the `gift` event of a sent gift
    try {
      await room.connect(url, token);
    } catch (_) {
      call._finish(TitliCallEndReason.failedToConnect);
      await room.dispose();
      rethrow;
    }
    call.state.value = TitliCallState.connected;
    try {
      await call.setMicrophoneEnabled(startWithMicrophone);
      if (video) await call.setCameraEnabled(startWithCamera);
    } catch (e) {
      debugPrint('titli_video_sdk: could not start local media: $e');
    }
    call._refreshParticipants();
    return call;
  }

  void _initGifts(Object? catalog, TitliSendGiftHandler? onSendGift) {
    if (catalog != null) gifts.setCatalog(catalog);
    if (onSendGift != null) gifts.onSendGift = onSendGift;
  }

  static Future<TitliCall> _connectViewer(
      String url, String token, void Function(TitliLiveEvent)? onLiveEvent, Object? giftCatalog, TitliSendGiftHandler? onSendGift, String? callId) async {
    final room = lk.Room(roomOptions: const lk.RoomOptions(adaptiveStream: true, dynacast: true));
    final call = TitliCall._(room, false, true, callId);
    call._onLiveEvent = onLiveEvent;
    call._initGifts(giftCatalog, onSendGift);
    call._listen();
    call._listener
      ?..on<lk.DataReceivedEvent>(call._onData)
      ..on<lk.TrackPublishedEvent>((_) => call._refreshParticipants());
    try {
      await room.connect(url, token, connectOptions: const lk.ConnectOptions(autoSubscribe: true));
    } catch (_) {
      call._finish(TitliCallEndReason.failedToConnect);
      await room.dispose();
      rethrow;
    }
    call.state.value = TitliCallState.connected;
    // With no local tracks LiveKit uses its playback audio mode (loudspeaker), so nothing to set here.
    call._refreshParticipants();
    return call;
  }

  void _onData(lk.DataReceivedEvent e) {
    if (e.topic != titliLiveTopic || state.value == TitliCallState.ended) return;
    var ev = TitliLiveEvent.parse(e.data);
    if (ev == null) return;
    // A 1:1 call only takes the gift event; everything else on the topic belongs to viewer mode.
    if (!isViewer && ev is! TitliLiveGiftEvent) return;
    if (ev is TitliLiveGiftEvent && (ev.gift.iconUrl == null || ev.gift.animationUrl == null)) {
      final known = gifts.find(ev.gift.giftId);
      if (known != null) {
        ev = TitliLiveGiftEvent(id: ev.id, at: ev.at, from: ev.from, gift: ev.gift.withArt(iconUrl: known.iconUrl, animationUrl: known.animationUrl));
      }
    }
    switch (ev) {
      case TitliLiveChatEvent():
        final next = [...liveChat.value, ev];
        liveChat.value = List.unmodifiable(next.length > _liveChatKeep ? next.sublist(next.length - _liveChatKeep) : next);
      case TitliLiveViewersEvent():
        liveViewers.value = ev.viewers;
      case TitliLiveHostAwayEvent():
        liveHostAway.value = true;
      case TitliLiveHostBackEvent():
        liveHostAway.value = false;
      case TitliLiveEndedEvent():
      case TitliLiveKickedEvent():
        if (liveEnd.value != null) return;
        gifts.endSession(); // before the notifier: listeners already see that nothing can be sent
        liveEnd.value = ev;
        final reason = ev is TitliLiveKickedEvent ? TitliCallEndReason.removed : TitliCallEndReason.endedByServer;
        _liveEndTimer = Timer(_liveEndLeaveDelay, () => _leaveWith(reason));
      case TitliLiveGiftEvent():
        // In a 1:1 call every gift event is this user's own: a send that was pending has now arrived.
        if (!isViewer) gifts.confirmDelivered(ev.gift.giftId);
    }
    try {
      _onLiveEvent?.call(ev);
    } catch (err) {
      debugPrint('titli_video_sdk: onLiveEvent threw: $err');
    }
    if (!_liveController.isClosed) _liveController.add(ev);
  }

  Future<void> _leaveWith(TitliCallEndReason reason) async {
    if (state.value == TitliCallState.ended) return;
    _forcedReason = reason;
    try {
      await room.disconnect();
    } finally {
      _finish(reason);
    }
  }

  TitliParticipant? _findLiveHost() {
    final ps = room.remoteParticipants.values.toList();
    final p = ps.where((x) => x.identity == titliLiveHostIdentity).firstOrNull ??
        ps.where((x) => x.videoTrackPublications.isNotEmpty).firstOrNull;
    if (p == null) return null;
    final pubs = p.videoTrackPublications.where((t) => t.subscribed && !t.muted && t.track != null);
    final pub = pubs.where((t) => t.source == lk.TrackSource.camera).firstOrNull ?? pubs.firstOrNull;
    return TitliParticipant(
      identity: p.identity,
      name: p.name.isEmpty ? p.identity : p.name,
      isHost: true,
      microphoneEnabled: !p.isMuted,
      videoTrack: pub?.track as lk.VideoTrack?,
    );
  }

  void _listen() {
    final l = room.createListener();
    _listener = l;
    l
      ..on<lk.RoomReconnectingEvent>((_) => state.value = TitliCallState.reconnecting)
      ..on<lk.RoomReconnectedEvent>((_) => state.value = TitliCallState.connected)
      ..on<lk.ParticipantConnectedEvent>((_) => _refreshParticipants())
      ..on<lk.ParticipantDisconnectedEvent>((_) => _refreshParticipants())
      ..on<lk.TrackSubscribedEvent>((_) => _refreshParticipants())
      ..on<lk.TrackUnsubscribedEvent>((_) => _refreshParticipants())
      ..on<lk.TrackMutedEvent>((_) => _refreshParticipants())
      ..on<lk.TrackUnmutedEvent>((_) => _refreshParticipants())
      ..on<lk.LocalTrackPublishedEvent>((_) => _refreshLocal())
      ..on<lk.LocalTrackUnpublishedEvent>((_) => _refreshLocal())
      ..on<lk.RoomDisconnectedEvent>((e) => _finish(_mapReason(e.reason)));
  }

  TitliCallEndReason _mapReason(lk.DisconnectReason? r) {
    final forced = _forcedReason;
    if (forced != null) return forced;
    if (_hangingUp) return TitliCallEndReason.hungUp;
    switch (r) {
      case lk.DisconnectReason.clientInitiated:
        return TitliCallEndReason.hungUp;
      case lk.DisconnectReason.roomDeleted:
      case lk.DisconnectReason.serverShutdown:
        return TitliCallEndReason.endedByServer;
      case lk.DisconnectReason.participantRemoved:
        return TitliCallEndReason.removed;
      case lk.DisconnectReason.duplicateIdentity:
        return TitliCallEndReason.joinedElsewhere;
      default:
        return TitliCallEndReason.connectionLost;
    }
  }

  void _refreshLocal() {
    final lp = room.localParticipant;
    if (lp == null) return;
    microphoneEnabled.value = lp.isMicrophoneEnabled();
    cameraEnabled.value = lp.isCameraEnabled();
    final pub = lp.videoTrackPublications.where((p) => p.source == lk.TrackSource.camera).firstOrNull;
    localVideoTrack.value = pub?.track;
  }

  void _refreshParticipants() {
    final list = <TitliParticipant>[];
    for (final p in room.remoteParticipants.values) {
      final cam = p.videoTrackPublications
          .where((t) => t.source == lk.TrackSource.camera && t.subscribed && !t.muted)
          .firstOrNull;
      list.add(TitliParticipant(
        identity: p.identity,
        name: p.name.isEmpty ? p.identity : p.name,
        isHost: _roleOf(p.metadata) == 'host',
        microphoneEnabled: !p.isMuted,
        videoTrack: cam?.track as lk.VideoTrack?,
      ));
    }
    participants.value = List.unmodifiable(list);
    if (isViewer) liveHost.value = _findLiveHost();
    _refreshLocal();
    if (list.isNotEmpty && _connectedAt == null) {
      _connectedAt = DateTime.now();
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        final at = _connectedAt;
        if (at != null) duration.value = DateTime.now().difference(at);
      });
    }
  }

  static String? _roleOf(String? metadata) {
    if (metadata == null || metadata.isEmpty) return null;
    try {
      final m = jsonDecode(metadata);
      return m is Map ? m['role'] as String? : null;
    } catch (_) {
      return null;
    }
  }

  void _finish(TitliCallEndReason reason) {
    if (state.value == TitliCallState.ended) return;
    _ticker?.cancel();
    gifts.endSession(); // a gift can only be sent during the session
    endReason.value = reason;
    state.value = TitliCallState.ended;
  }

  Future<void> setMicrophoneEnabled(bool enabled) async {
    if (isViewer) return; // viewers never publish
    await room.localParticipant?.setMicrophoneEnabled(enabled);
    _refreshLocal();
  }

  Future<void> toggleMicrophone() => setMicrophoneEnabled(!microphoneEnabled.value);

  Future<void> setCameraEnabled(bool enabled) async {
    if (isViewer) return; // viewers never publish
    if (!video && enabled) {
      throw StateError('This is an audio call; the camera cannot be turned on.');
    }
    await room.localParticipant?.setCameraEnabled(
      enabled,
      cameraCaptureOptions: lk.CameraCaptureOptions(
        cameraPosition: _cameraPosition,
        params: lk.VideoParametersPresets.h540_169,
      ),
    );
    _refreshLocal();
  }

  Future<void> toggleCamera() => setCameraEnabled(!cameraEnabled.value);

  /// Switches between the front and back camera.
  Future<void> switchCamera() async {
    final track = localVideoTrack.value;
    if (track is! lk.LocalVideoTrack) return;
    _cameraPosition = _cameraPosition.switched();
    await track.setCameraPosition(_cameraPosition);
  }

  /// Leaves the call. Your backend should also call `POST /v1/calls/{id}/end`
  /// when the call is over for everyone; the server ends it on its own once
  /// the last participant leaves.
  Future<void> hangUp() async {
    _hangingUp = true;
    await room.disconnect();
    _finish(TitliCallEndReason.hungUp);
  }

  /// Releases everything. Call after the call has ended and the UI is gone.
  Future<void> dispose() async {
    _ticker?.cancel();
    _liveEndTimer?.cancel();
    await _listener?.dispose();
    if (state.value != TitliCallState.ended) await hangUp();
    await room.dispose();
    for (final n in <ChangeNotifier>[
      state, participants, microphoneEnabled, cameraEnabled, localVideoTrack, duration, endReason, //
      liveHost, liveViewers, liveHostAway, liveChat, liveEnd, gifts,
    ]) {
      n.dispose();
    }
    await _liveController.close();
  }
}
