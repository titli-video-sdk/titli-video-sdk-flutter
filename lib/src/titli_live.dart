import 'dart:convert';

import 'package:flutter/foundation.dart';

/// LiveKit data topic carrying live events (viewer mode, and the `gift` event of a 1:1 call).
const String titliLiveTopic = 'titli.live';

/// Identity of the relayed host in a live room (`ls_<id>`).
const String titliLiveHostIdentity = 'ls_host';

/// `call` (1:1 call, publishes microphone and camera) or `viewer` (live stream, subscribe-only).
enum TitliCallMode { call, viewer }

/// True when [token] is a subscribe-only viewer token (LiveKit grant `video.canPublish == false`), as minted by
/// `POST /v1/live-streams/:ref/join`. False for anything that is not a JWT.
bool isTitliViewerToken(String token) {
  try {
    final parts = token.trim().split('.');
    if (parts.length != 3) return false;
    final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    if (payload is! Map) return false;
    final video = payload['video'];
    return video is Map && video['canPublish'] == false;
  } catch (_) {
    return false;
  }
}

/// Who sent a chat line or a gift. [role] is `host`, `viewer` or `partner` (your own users), or null.
@immutable
class TitliLiveSender {
  const TitliLiveSender({required this.name, this.role, this.endUserId});
  final String name;
  final String? role;

  /// Your `end_user_id` of the sender. Present only for your own users.
  final String? endUserId;

  static TitliLiveSender _from(Object? v) {
    if (v is String) return TitliLiveSender(name: v);
    if (v is Map) {
      final eu = _str(v['end_user_id'] ?? v['endUserId']);
      return TitliLiveSender(name: _str(v['name']), role: v['role'] is String ? v['role'] as String : null, endUserId: eu.isEmpty ? null : eu);
    }
    return const TitliLiveSender(name: '');
  }
}

/// A gift as shown in a [TitliLiveGiftEvent].
@immutable
class TitliLiveGift {
  const TitliLiveGift({
    required this.giftId,
    required this.name,
    this.iconUrl,
    this.animationUrl,
    required this.count,
    @Deprecated('Removed: it is ignored. Do not pass it.') int coins = 0,
  });
  final String giftId;
  final String name;
  final String? iconUrl;

  /// The animation to play, when the event or the gift list of `call.gifts` has one.
  final String? animationUrl;
  final int count;

  /// Removed from the gift model: always 0. Kept only so that existing code still compiles.
  @Deprecated('Removed, always 0. Do not use.')
  int get coins => 0;

  /// The same gift with a missing icon or animation taken from the gift list.
  TitliLiveGift withArt({String? iconUrl, String? animationUrl}) => TitliLiveGift(
        giftId: giftId,
        name: name,
        iconUrl: this.iconUrl ?? iconUrl,
        animationUrl: this.animationUrl ?? animationUrl,
        count: count,
      );
}

String _str(Object? v) => v is String ? v : (v is num ? v.toString() : '');
int _int(Object? v, int d) {
  if (v is num && v.isFinite) return v.toInt();
  if (v is String) return int.tryParse(v) ?? double.tryParse(v)?.toInt() ?? d;
  return d;
}

Object? _at(Object? v) => v is String || v is num ? v : null;

/// One event from the live (LiveKit data, topic `titli.live`). Unknown types and malformed messages are
/// dropped by [TitliLiveEvent.parse], never thrown.
@immutable
sealed class TitliLiveEvent {
  const TitliLiveEvent();

  /// The wire type: `chat`, `gift`, `host_away`, `host_back`, `viewers`, `ended` or `kicked`.
  String get type;

  /// Parses one data message (UTF-8 bytes or a string). Returns null for malformed JSON or an unknown type.
  static TitliLiveEvent? parse(Object data) {
    Object? decoded;
    try {
      final text = data is String ? data : utf8.decode(data as List<int>, allowMalformed: true);
      decoded = jsonDecode(text);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final o = decoded;
    switch (o['type']) {
      case 'chat':
        final text = _str(o['text']);
        if (text.isEmpty) return null;
        return TitliLiveChatEvent(id: _str(o['id']), at: _at(o['at']), from: TitliLiveSender._from(o['from']), text: text);
      case 'gift':
        final g = o['gift'];
        if (g is! Map) return null;
        final icon = g['icon_url'] ?? g['iconUrl'];
        final anim = g['animation_url'] ?? g['animationUrl'];
        final count = _int(g['count'], 1);
        return TitliLiveGiftEvent(
          id: o['id'] == null ? null : _str(o['id']),
          at: _at(o['at']),
          from: TitliLiveSender._from(o['from']),
          gift: TitliLiveGift(
            giftId: _str(g['gift_id'] ?? g['giftId']),
            name: _str(g['name']),
            iconUrl: icon is String && icon.isNotEmpty ? icon : null,
            animationUrl: anim is String && anim.isNotEmpty ? anim : null,
            count: count < 1 ? 1 : count,
          ),
        );
      case 'host_away':
        return const TitliLiveHostAwayEvent();
      case 'host_back':
        return const TitliLiveHostBackEvent();
      case 'viewers':
        final n = _int(o['count'] ?? o['viewers'], 0);
        return TitliLiveViewersEvent(n < 0 ? 0 : n);
      case 'ended':
        return TitliLiveEndedEvent(o['reason'] is String ? o['reason'] as String : null);
      case 'kicked':
        return TitliLiveKickedEvent(o['reason'] is String ? o['reason'] as String : null);
      default:
        return null;
    }
  }
}

/// A chat line in the live.
class TitliLiveChatEvent extends TitliLiveEvent {
  const TitliLiveChatEvent({required this.id, required this.at, required this.from, required this.text});
  final String id;

  /// As sent by the server (ISO string or epoch), or null.
  final Object? at;
  final TitliLiveSender from;
  final String text;
  @override
  String get type => 'chat';
}

/// Someone sent the host a gift ("name sent N x Gift"). In a 1:1 call it is this user's own gift, once it was sent:
/// play the animation.
class TitliLiveGiftEvent extends TitliLiveEvent {
  const TitliLiveGiftEvent({required this.id, required this.at, required this.from, required this.gift});
  final String? id;
  final Object? at;
  final TitliLiveSender from;
  final TitliLiveGift gift;
  @override
  String get type => 'gift';
}

/// The host stepped away (no video for a while). Cleared by [TitliLiveHostBackEvent].
class TitliLiveHostAwayEvent extends TitliLiveEvent {
  const TitliLiveHostAwayEvent();
  @override
  String get type => 'host_away';
}

class TitliLiveHostBackEvent extends TitliLiveEvent {
  const TitliLiveHostBackEvent();
  @override
  String get type => 'host_back';
}

/// The live's viewer count changed.
class TitliLiveViewersEvent extends TitliLiveEvent {
  const TitliLiveViewersEvent(this.viewers);
  final int viewers;
  @override
  String get type => 'viewers';
}

/// The live ended. The SDK shows the end message and leaves a moment later.
class TitliLiveEndedEvent extends TitliLiveEvent {
  const TitliLiveEndedEvent(this.reason);
  final String? reason;
  @override
  String get type => 'ended';
}

/// This viewer was removed from the live. The SDK leaves a moment later.
class TitliLiveKickedEvent extends TitliLiveEvent {
  const TitliLiveKickedEvent(this.reason);
  final String? reason;
  @override
  String get type => 'kicked';
}

/// Texts on the viewer screen. Pass your own values to the constructor to override any of them.
@immutable
class TitliLiveStrings {
  const TitliLiveStrings({
    this.live = 'LIVE',
    this.watermark = 'Titli',
    this.waitingForHost = 'Waiting for the live…',
    this.hostAway = 'The host stepped away. She will be back soon.',
    this.ended = 'The live has ended',
    this.kicked = 'You were removed from this live',
    this.leave = 'Leave',
    this.viewers = _viewers,
    this.giftSent = _giftSent,
  });
  final String live;
  final String watermark;
  final String waitingForHost;
  final String hostAway;
  final String ended;
  final String kicked;
  final String leave;
  final String Function(int count) viewers;
  final String Function(String name, int count, String gift) giftSent;

  static String _viewers(int n) => n == 1 ? '1 watching' : '$n watching';
  static String _giftSent(String name, int count, String gift) =>
      '${name.isEmpty ? 'Someone' : name} sent $count x ${gift.isEmpty ? 'Gift' : gift}';
}
