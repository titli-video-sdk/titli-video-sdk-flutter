/// Titli Video SDK for Flutter.
///
/// Quick mode: `TitliVideo.init(appKey: 'tak_…', userId: ...)`, then `TitliVideo.startCall()` /
/// `TitliVideo.joinCall(callId)`. No backend needed.
///
/// Secure mode: your backend creates a call and mints a participant token with the Titli Video SDK REST API; the
/// app joins with [TitliCall.connect]. Both modes can show the prebuilt [TitliCallScreen].
library;

export 'src/titli_call.dart';
export 'src/titli_call_screen.dart';
export 'src/titli_gifts.dart';
export 'src/titli_live.dart';
export 'src/titli_video.dart';
export 'src/quick/titli_video_error.dart';
export 'src/quick/identity.dart' show TitliClientIdentity;
export 'src/quick/quick_client.dart' show TitliQuickClient, titliVideoSdkVersion, titliDefaultApiBase, isValidTitliUserId;
export 'package:livekit_client/livekit_client.dart' show VideoTrack, VideoTrackRenderer, VideoViewFit;
