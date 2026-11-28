# titli_video_sdk example

Fetches a call token from your backend (or lets you paste one) and opens the prebuilt `TitliCallScreen`.

```sh
cd example
flutter run
```

Set `yourBackend` in `lib/main.dart` to an endpoint of YOUR backend that returns `{ token, livekit_url, type }` for
the signed-in user. Your backend creates the call and mints the token with its Titli API key
(`POST /v1/calls`, then `POST /v1/calls/{call_id}/tokens`); the key never goes into the app. Without a backend,
paste a `livekit_url` and a `token` into the form.

Docs: https://videosdk.titliapp.com/docs/quickstart
