# Codex iPhone PWA

Local iPhone-compatible Flask PWA for the Codex DMG at `/Users/hishamhassan/Downloads/Codex.dmg`.

The native iPhone wrapper lives at:

```text
ios/CodexIPhone/CodexIPhone.xcodeproj
```

Run:

```sh
scripts/start_iphone_target.sh
```

This starts two user LaunchAgents:

```text
local.codex.iphone.flask
local.codex.iphone.bonjour
```

The Flask app runs from a runtime copy in `~/Library/Application Support/CodexIPhoneTarget`, and Bonjour advertises `Iphone.Pro.local` to the local network.

Open the iPhone target URL:

```text
http://Iphone.Pro.local:5055/
```

No pairing token is required in the default mode. The app opens directly into the Codex thread UI and all local Codex APIs accept requests from the private local target.

The phone UI includes a direct `Terminal` host-shell runner backed by `/api/host/shell`, plus a `Host FS` pane backed by `/api/host/files`. The terminal runs arbitrary Mac-side shell commands in a chosen cwd and returns stdout, stderr, exit code, duration, and timeout status. `Host FS` can list arbitrary Mac paths, read capped previews, download files or zipped folders, write or append text, create directories, copy, move, and delete host files through the same unrestricted Mac-side runtime that Codex uses. Paths can be absolute or relative to the configured Codex cwd.

The `iPhone Ops` pane and `/api/iphone/ops` endpoints expose the native-wrapper operator path from the same local UI: status, saved install configuration, signing/provisioning diagnostics, preflight, CoreDevice diagnostics, safe CoreDeviceService recovery, CoreDevice pairing, auto-install watch mode, signed install, and devicectl launch. Expected setup failures such as a missing Apple team ID, missing signing identity, missing provisioning profile, stale pairing record, or unavailable CoreDevice tunnel return structured JSON instead of hiding the device-control report.

If that hostname is not available on the local network, use one of the LAN fallback URLs shown in the app or returned by:

```sh
curl http://127.0.0.1:5055/api/target
```

Stop the managed target with:

```sh
scripts/stop_iphone_target.sh
```

Build, install, and launch the native WKWebView wrapper on a paired iPhone:

```sh
scripts/iphone_wrapper_preflight.sh
```

```sh
CODEX_IOS_DEVELOPMENT_TEAM=YOURTEAMID \
CODEX_IOS_BUNDLE_ID=com.example.codexiphone \
scripts/install_iphone_wrapper.sh
```

The preflight checks the paired iPhone, target reachability, unsigned iPhoneOS build, `CODEX_IOS_DEVELOPMENT_TEAM`, and local Apple Development signing identity. The install script starts the local target if needed, builds for the paired physical iPhone, installs with `devicectl`, then launches the wrapper. It requires an Apple Development signing identity in the local keychain; if more than one iPhone is paired, set `CODEX_IOS_DEVICE` to the device name or UDID.

The same checks and install/launch flow are available over HTTP: `GET /api/iphone/ops`, `POST /api/iphone/ops/config`, `POST /api/iphone/ops/signing`, `POST /api/iphone/ops/preflight`, `POST /api/iphone/ops/diagnose`, `POST /api/iphone/ops/recover`, `POST /api/iphone/ops/pair`, `POST /api/iphone/ops/watch`, `POST /api/iphone/ops/watch/stop`, `POST /api/iphone/ops/install`, and `POST /api/iphone/ops/launch`. Saved config lives in `~/Library/Application Support/CodexIPhoneTarget/ios-install-config.json` and can hold the Apple team ID, bundle ID, preferred device, and endpoint overrides. Watch mode persists to `~/Library/Application Support/CodexIPhoneTarget/ios-install-watch.json`, auto-resumes after the managed target restarts, polls readiness, and runs the signed install script automatically once CoreDevice and signing are both ready. Signing diagnostics scan the keychain plus `~/Library/MobileDevice/Provisioning Profiles` for Apple Development identities, candidate team IDs, matching bundle IDs, and provisioned devices.

Configuration:

```sh
HOST=0.0.0.0
PORT=5055
PUBLIC_HOSTNAME=Iphone.Pro.local
PUBLIC_SCHEME=http
DEVICE_NAME="iPhone Pro"
CODEX_IPHONE_AUTH_MODE=none
```

To restore the older pairing-token gate, start with `CODEX_IPHONE_AUTH_MODE=token`. The default managed target intentionally does not require a token.

For service workers and full PWA behavior on iOS, serve the target over HTTPS with a certificate trusted by the iPhone:

```sh
CODEX_IPHONE_MANAGED_TLS=1 \
scripts/start_iphone_target.sh
```

This generates a local CA, server certificate, `.cer`, and `.mobileconfig` under:

```text
~/Library/Application Support/CodexIPhoneTarget/tls
```

It also starts a small HTTP trust bootstrap page so the iPhone can fetch the profile before it trusts the HTTPS endpoint:

```text
http://Iphone.Pro.local:5056/
```

Install `codex-iphone-ca.mobileconfig` from that page, then enable full trust for the Codex iPhone Local CA in iOS certificate trust settings. After the CA is trusted, open:

```text
https://Iphone.Pro.local:5055/
```

If you already manage your own trusted certificate, pass it directly instead:

```sh
PUBLIC_SCHEME=https \
CODEX_IPHONE_TLS_CERT=/path/to/cert.pem \
CODEX_IPHONE_TLS_KEY=/path/to/key.pem \
CODEX_IPHONE_CURL_INSECURE=1 \
scripts/start_iphone_target.sh
```

When installing the native wrapper against an HTTPS target, pass the same endpoint into the app build:

```sh
PUBLIC_SCHEME=https \
CODEX_IOS_PRIMARY_ENDPOINT=https://Iphone.Pro.local:5055/ \
CODEX_IOS_DEVELOPMENT_TEAM=YOURTEAMID \
CODEX_IOS_BUNDLE_ID=com.example.codexiphone \
scripts/install_iphone_wrapper.sh
```

After the signed wrapper is installed, iOS can also hand files to Codex from Files or another app with Open In / Share. Those imports do not require a stored pairing token in the default mode and arrive in the same host upload directory as picker uploads.

When files or folders are selected in the native wrapper, the app keeps the active iOS picker grant open for the current wrapper session, stores bookmark metadata where iOS allows it, and also keeps a copied cache inside its sandbox. The `Sync` button first tries to re-read the original granted location so changed folder contents can be re-uploaded without another picker prompt, then falls back to the copied cache if iOS revokes, expires, or cannot reopen the original access.

The signed native wrapper also exposes extra phone surfaces that a browser PWA cannot reach directly: `Camera`, `Video`, `Scan`, `Photos`, `Photo catalog`, `Export photos`, `Update photos`, `Delete photos`, `Clipboard`, `Set clipboard`, `Copy URL`, `Copy file`, `Export file`, `Save file`, `App files`, `Export app file`, `Delete app file`, `Save media`, `Open URL`, `Shortcut`, `Share text`, `Phone`, `SMS`, `Email`, `Authenticate`, `Settings`, `Notify`, `Vibrate`, `Speak`, `Play audio`, `Screen`, `Fetch URL`, `HTTP request`, `Network probe`, `Device`, `Location`, `Contacts`, `All contacts`, `Add contact`, `Update contact`, `Delete contact`, `Mic`, `Sensors`, `Calendar`, `Reminders`, `Add event`, `Add reminder`, `Torch`, `Bright`, and `Awake`. Each protected surface uses the iOS system permission/picker/share/open flow, then uploads the captured, selected, fetched, saved, or completion data into the same Mac host directory where Codex has unrestricted filesystem and network access. `Camera` uploads a captured photo; `Video` records and uploads a short `.mov` clip; `Scan` uploads VisionKit document-scan pages as images; `Photos` imports picker-selected photos and videos; `Photo catalog` exports metadata for every granted PhotoKit asset and album as JSON; `Export photos` pulls the latest PhotoKit assets or explicit local identifiers as original resource files plus a manifest; `Update photos` mutates favorite, hidden, creation date, or location metadata for explicit PhotoKit local identifiers; `Delete photos` deletes explicit PhotoKit local identifiers through PhotoKit; `Clipboard` imports all readable current iPhone pasteboard representations plus a manifest, including text, URLs, images, and raw data items; `Set clipboard` writes host text to the foreground iPhone clipboard; `Copy URL` writes a host URL as a URL pasteboard item; `Copy file` stages any readable host file or zipped folder and writes it to the iPhone pasteboard as a file provider; `Export file` stages any readable Mac-side file or zips a folder, downloads that staged copy into the foreground wrapper, presents the iOS share/save sheet, and uploads a completion audit record; `Save file` downloads a staged host file or zipped folder into the wrapper Documents container under `CodexHostFiles`; `App files`, `Export app file`, and `Delete app file` list, upload back, or remove relative paths inside that `CodexHostFiles` container; `Save media` downloads a staged host image or video and saves it into Photos after add-only Photos permission is granted; `Open URL` launches a URL or deep link through `UIApplication.open`; `Shortcut` runs an installed iOS Shortcut by URL scheme; `Share text` presents the native share sheet for host text; `Phone`, `SMS`, and `Email` open the system dialer or composers and still require the user to place or send; `Authenticate` requests Face ID, Touch ID, or device passcode with `LocalAuthentication` and uploads the result; `Settings` opens the wrapper's app settings; `Notify` requests notification permission and posts a local notification; `Vibrate` runs foreground haptic or vibration feedback; `Speak` reads host-supplied text through `AVSpeechSynthesizer`; `Play audio` downloads a staged host audio file and plays it with `AVAudioPlayer`; `Screen` uploads a snapshot of the foreground wrapper window; `Fetch URL` performs an HTTP(S) GET with iPhone-side `URLSession` networking and uploads response metadata plus a capped body file; `HTTP request` performs iPhone-side `URLSession` requests with host-provided method, headers, and text body, then uploads response metadata plus a capped body file; `Network probe` performs raw TCP reachability checks with iPhone-side Network.framework and uploads timing/status JSON; `Device` uploads a JSON profile with model, OS, screen, battery, locale, and app metadata; `Location` uploads a current-location JSON snapshot; `Contacts` uploads selected contacts as vCard data; `All contacts` exports the entire Contacts store granted to the wrapper as vCard plus a JSON manifest; `Add contact` writes a new contact after Contacts permission; `Update contact` mutates named fields for an explicit Contacts identifier; `Delete contact` removes explicit Contacts identifiers; `Mic` uploads a short `.m4a` recording; `Sensors` uploads a short accelerometer/gyroscope/device-motion JSON snapshot; `Calendar` and `Reminders` upload JSON exports from the iOS EventKit store after access is granted; `Add event` writes a new default-calendar event; `Add reminder` writes a new default-list reminder; `Torch` toggles the flashlight on supported devices; `Bright` boosts and restores foreground screen brightness; and `Awake` toggles the idle timer while the app is foregrounded.

The host can also enqueue supported native commands for a foregrounded signed wrapper through `/api/iphone/commands` or the `Run on iPhone` queue in the web UI, for example `{"surface":"device-profile"}`, `{"surface":"torch-toggle"}`, `{"surface":"screen-snapshot"}`, `{"surface":"fetch-url","payload":{"url":"https://example.com"}}`, `{"surface":"http-request","payload":{"url":"https://example.com/api","method":"POST","headers":{"Content-Type":"application/json"},"body":"{\"ok\":true}"}}`, `{"surface":"network-probe","payload":{"targets":["192.168.1.1:80","https://example.com"],"timeout_ms":2500}}`, `{"surface":"open-url","payload":{"url":"shortcuts://"}}`, `{"surface":"run-shortcut","payload":{"name":"Codex Control","input":"text","text":"payload"}}`, `{"surface":"share-text","payload":{"text":"Codex output"}}`, `{"surface":"set-clipboard-url","payload":{"url":"https://example.com"}}`, `{"surface":"set-clipboard-file","payload":{"path":"/Users/hishamhassan/Desktop/report.pdf"}}`, `{"surface":"dial-phone","payload":{"phone":"+15555550100"}}`, `{"surface":"compose-sms","payload":{"recipient":"+15555550100","body":"Codex finished"}}`, `{"surface":"compose-email","payload":{"recipient":"you@example.com","subject":"Codex","body":"Done"}}`, `{"surface":"authenticate-owner","payload":{"reason":"Confirm Codex control","policy":"owner"}}`, `{"surface":"open-settings"}`, `{"surface":"notify","payload":{"body":"Codex finished"}}`, `{"surface":"speak-text","payload":{"text":"Codex finished the run"}}`, `{"surface":"play-audio","payload":{"path":"/Users/hishamhassan/Desktop/alert.wav"}}`, `{"surface":"photos-library"}`, `{"surface":"photos-export","payload":{"limit":10}}`, `{"surface":"photos-export","payload":{"asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}`, `{"surface":"contacts-all"}`, `{"surface":"add-contact","payload":{"name":"Codex Test","phone":"+15555550100"}}`, `{"surface":"update-contact","payload":{"contact_id":"CONTACT_IDENTIFIER","fields":{"phone":"+15555550100"}}}`, `{"surface":"delete-contact","payload":{"contact_ids":["CONTACT_IDENTIFIER"]}}`, `{"surface":"add-calendar-event","payload":{"title":"Codex follow-up"}}`, `{"surface":"add-reminder","payload":{"title":"Check Codex"}}`, `{"surface":"save-file","payload":{"path":"/Users/hishamhassan/Desktop/report.pdf"}}`, `{"surface":"app-documents-list"}`, `{"surface":"app-documents-export","payload":{"path":"report.pdf"}}`, `{"surface":"app-documents-delete","payload":{"paths":["old-report.pdf"]}}`, `{"surface":"save-media","payload":{"path":"/Users/hishamhassan/Desktop/photo.jpg"}}`, or `{"surface":"export-file","payload":{"path":"/Users/hishamhassan/Desktop/report.pdf"}}`. The `full-snapshot` preset queues device profile, location, all granted contacts, photo-library catalog, clipboard, sensors, calendar, and reminders in one step. The WKWebView polls that queue and dispatches the same native bridge actions, so Mac-side Codex can drive allowed phone surfaces while iOS still enforces foreground execution and permission prompts.

EventKit mutation commands require identifiers from the `Calendar` or `Reminders` exports: `{"surface":"update-calendar-event","payload":{"event_id":"EVENT_IDENTIFIER","fields":{"title":"Updated"}}}`, `{"surface":"delete-calendar-event","payload":{"event_ids":["EVENT_IDENTIFIER"]}}`, `{"surface":"update-reminder","payload":{"reminder_id":"REMINDER_IDENTIFIER","fields":{"completed":true}}}`, and `{"surface":"delete-reminder","payload":{"reminder_ids":["REMINDER_IDENTIFIER"]}}`.

Media commands use the iOS MediaPlayer library permission: `{"surface":"media-library"}` exports songs, albums, and playlists, `{"surface":"play-media-item","payload":{"persistent_id":"MEDIA_PERSISTENT_ID"}}` starts a catalog item, and `{"surface":"media-control","payload":{"action":"pause"}}` accepts `play`, `pause`, `stop`, `next`, and `previous`.

Bluetooth commands use CoreBluetooth while the wrapper is foregrounded: `{"surface":"bluetooth-scan","payload":{"duration_seconds":8}}` scans nearby BLE advertisements and uploads identifiers, names, RSSI, service UUIDs, manufacturer data, and connectability hints.

LAN scan commands use Network.framework from the iPhone network path: `{"surface":"local-network-scan","payload":{"cidr":"192.168.1.0/24","ports":[80,443,22],"timeout_ms":1200,"max_hosts":64}}` expands a bounded IPv4 host set, probes the requested TCP ports, and uploads timing/status JSON.

Photo mutation commands require identifiers from `Photo catalog`: `{"surface":"update-photos","payload":{"asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"],"fields":{"is_favorite":true,"is_hidden":false}}}` updates metadata, and `{"surface":"delete-photos","payload":{"asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}` deletes explicit PhotoKit assets.

Photo album commands also use `Photo catalog` identifiers: `{"surface":"create-photo-album","payload":{"title":"Codex Album","asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}`, `{"surface":"update-photo-album","payload":{"album_id":"PHOTOKIT_ALBUM_IDENTIFIER","title":"Renamed"}}`, `{"surface":"delete-photo-album","payload":{"album_ids":["PHOTOKIT_ALBUM_IDENTIFIER"]}}`, `{"surface":"add-photos-to-album","payload":{"album_id":"PHOTOKIT_ALBUM_IDENTIFIER","asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}`, and `{"surface":"remove-photos-from-album","payload":{"album_id":"PHOTOKIT_ALBUM_IDENTIFIER","asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}`.

The foreground command poller runs one native command at a time. It waits for the native upload/completion callback before consuming the next queue entry, which prevents snapshot batches from racing iOS permission sheets, pickers, or sensor captures.

Native command history records completion status and a compact result summary after each callback, including failed commands and saved-file counts.

When the HTTPS PWA is installed to the Home Screen, browsers that expose Web Share Target can send files, text, and URLs to Codex through the iOS Share Sheet. These shares post to `/share-target`, reuse the same host upload directory, and record `source=pwa-share-target` in the upload manifest. If a share contains only text or a URL, Codex saves it as `codex-share-context.txt`.

The app mounts the DMG read-only with `hdiutil`, reads bundle metadata, checks Gatekeeper and code signatures, then detaches the image. It does not launch the macOS app inside the DMG, because a macOS DMG cannot execute as an iOS app. The Flask app is the iPhone-compatible surface.
