# Codex iPhone Wrapper

This is a native SwiftUI iPhone shell for the local Codex PWA.

Open `CodexIPhone.xcodeproj` in Xcode, select the `CodexIPhone` scheme, and run it on an iPhone or iPhone simulator.

Before installing on a physical iPhone, run:

```sh
scripts/iphone_wrapper_preflight.sh
```

The preflight reports paired-device status, target reachability, unsigned iPhoneOS build status, and missing signing requirements.

Before launching the wrapper, start the local target from the repository root:

```sh
scripts/start_iphone_target.sh
```

For HTTPS PWA behavior on iOS, generate the local CA and server certificate with:

```sh
CODEX_IPHONE_MANAGED_TLS=1 scripts/start_iphone_target.sh
```

Open `http://Iphone.Pro.local:5056/` on the iPhone, install the generated `codex-iphone-ca.mobileconfig`, then enable full trust for the Codex iPhone Local CA before using the HTTPS endpoint.

On the current machine, Xcode 26.3 provides the iOS 26.2 SDK while the installed simulator runtime is iOS 17.2. If `xcodebuild -showdestinations` does not list the installed iPhone simulators, map the current SDK to the installed runtime build:

```sh
xcrun simctl runtime match set iphoneos26.2 21C62 --sdkBuild 23C57
```

The wrapper loads:

```text
http://Iphone.Pro.local:5055/
```

If that hostname is unavailable, the in-app fallback buttons try the LAN URLs in `CodexIPhone/AppConfig.swift`.

The wrapper can receive files from the iOS Files app or another app with Open In / Share. In the default no-token mode, those imports upload through the same host bridge as the in-page file and folder picker without pairing first.

The loaded PWA also has a direct `Terminal` host-shell runner backed by `/api/host/shell`, plus a `Host FS` pane backed by `/api/host/files`. The terminal runs arbitrary Mac-side shell commands in a chosen cwd and returns stdout, stderr, exit code, duration, and timeout status. `Host FS` can directly list arbitrary Mac paths, read capped previews, download files or zipped folders, write or append text, create directories, copy, move, and delete host files through the unrestricted Mac-side runtime. Paths can be absolute or relative to the configured Codex cwd.

The loaded PWA includes an `iPhone Ops` pane backed by `/api/iphone/ops`. It can refresh native-wrapper status, save install config, scan signing/provisioning state, run the preflight script, gather CoreDevice/USB/signing diagnostics, restart CoreDeviceService for safe host-side recovery, attempt CoreDevice pairing, watch for readiness and auto-install, trigger the signed real-device install script, and launch the installed wrapper with `devicectl`. Watch state persists under the host runtime directory and auto-resumes after the managed target restarts. Missing signing, provisioning, pairing, USB presence, or CoreDevice tunnel requirements are returned as structured operator output.

Picker selections keep the active iOS picker grant open for the current wrapper session, store bookmark metadata where iOS allows it, and also cache a copied fallback inside the app sandbox. Use `Sync` in the web UI to re-read the original granted location when possible, re-upload changed files or folders, and fall back to the copied cache if iOS revokes, expires, or cannot reopen the original access.

The native wrapper also exposes `Camera`, `Video`, `Scan`, `Photos`, `Photo catalog`, `Export photos`, `Update photos`, `Delete photos`, `Clipboard`, `Set clipboard`, `Copy URL`, `Copy file`, `Export file`, `Save file`, `App files`, `Export app file`, `Delete app file`, `Save media`, `Open URL`, `Shortcut`, `Share text`, `Phone`, `SMS`, `Email`, `Authenticate`, `Settings`, `Notify`, `Vibrate`, `Speak`, `Play audio`, `Screen`, `Fetch URL`, `HTTP request`, `Network probe`, `Device`, `Location`, `Contacts`, `All contacts`, `Add contact`, `Update contact`, `Delete contact`, `Mic`, `Sensors`, `Calendar`, `Reminders`, `Add event`, `Add reminder`, `Torch`, `Bright`, and `Awake` buttons in the web UI. iOS still controls protected permission prompts, pickers, share/save sheets, and app-opening behavior, but accepted data uploads into the local Mac-side Codex runtime with the same host access as normal file uploads. `Camera` uploads a captured photo; `Video` records and uploads a short `.mov` clip; `Scan` uploads VisionKit document-scan pages as images; `Photos` imports picker-selected photos and videos; `Photo catalog` exports metadata for every granted PhotoKit asset and album as JSON; `Export photos` pulls the latest PhotoKit assets or explicit local identifiers as original resource files plus a manifest; `Update photos` mutates favorite, hidden, creation date, or location metadata for explicit PhotoKit local identifiers; `Delete photos` deletes explicit PhotoKit local identifiers through PhotoKit; `Clipboard` imports all readable current iPhone pasteboard representations plus a manifest, including text, URLs, images, and raw data items; `Set clipboard` writes host text to the foreground iPhone clipboard; `Copy URL` writes a host URL as a URL pasteboard item; `Copy file` stages any readable host file or zipped folder and writes it to the iPhone pasteboard as a file provider; `Export file` stages any readable Mac-side file or zips a folder, downloads that staged copy into the foreground wrapper, presents the iOS share/save sheet, and uploads a completion audit record; `Save file` downloads a staged host file or zipped folder into the wrapper Documents container under `CodexHostFiles`; `App files`, `Export app file`, and `Delete app file` list, upload back, or remove relative paths inside that `CodexHostFiles` container; `Save media` downloads a staged host image or video and saves it into Photos after add-only Photos permission is granted; `Open URL` launches a URL or deep link through `UIApplication.open`; `Shortcut` runs an installed iOS Shortcut by URL scheme; `Share text` presents the native share sheet for host text; `Phone`, `SMS`, and `Email` open the system dialer or composers and still require the user to place or send; `Authenticate` requests Face ID, Touch ID, or device passcode with `LocalAuthentication` and uploads the result; `Settings` opens the wrapper's app settings; `Notify` requests notification permission and posts a local notification; `Vibrate` runs foreground haptic or vibration feedback; `Speak` reads host-supplied text through `AVSpeechSynthesizer`; `Play audio` downloads a staged host audio file and plays it with `AVAudioPlayer`; `Screen` uploads a snapshot of the foreground wrapper window; `Fetch URL` performs an HTTP(S) GET with iPhone-side `URLSession` networking and uploads response metadata plus a capped body file; `HTTP request` performs iPhone-side `URLSession` requests with host-provided method, headers, and text body, then uploads response metadata plus a capped body file; `Network probe` performs raw TCP reachability checks with iPhone-side Network.framework and uploads timing/status JSON; `Device` uploads a JSON profile with model, OS, screen, battery, locale, and app metadata; `Location` uploads a current-location JSON snapshot; `Contacts` uploads selected contacts as vCard data; `All contacts` exports the entire Contacts store granted to the wrapper as vCard plus a JSON manifest; `Add contact` writes a new contact after Contacts permission; `Update contact` mutates named fields for an explicit Contacts identifier; `Delete contact` removes explicit Contacts identifiers; `Mic` uploads a short `.m4a` recording; `Sensors` uploads a short accelerometer/gyroscope/device-motion JSON snapshot; `Calendar` and `Reminders` upload JSON exports from the iOS EventKit store after access is granted; `Add event` writes a new default-calendar event; `Add reminder` writes a new default-list reminder; `Torch` toggles the flashlight on supported devices; `Bright` boosts and restores foreground screen brightness; and `Awake` toggles the idle timer while the app is foregrounded.

When the signed wrapper is foregrounded, the Mac host can enqueue those supported native surfaces through `/api/iphone/commands` or the `Run on iPhone` queue in the web UI. For host-to-phone files, enqueue `{"surface":"export-file","payload":{"path":"/absolute/or/cwd-relative/path"}}`, `{"surface":"save-file","payload":{"path":"/absolute/or/cwd-relative/path"}}`, `{"surface":"set-clipboard-file","payload":{"path":"/absolute/or/cwd-relative/path"}}`, `{"surface":"save-media","payload":{"path":"/absolute/path/to/photo-or-video"}}`, or `{"surface":"play-audio","payload":{"path":"/absolute/path/to/audio.wav"}}`; folders are zipped for export/save-file/set-clipboard-file and rejected for save-media/play-audio. App-container file commands use `{"surface":"app-documents-list"}`, `{"surface":"app-documents-export","payload":{"path":"report.pdf"}}`, or `{"surface":"app-documents-delete","payload":{"paths":["old-report.pdf"]}}` for relative paths inside `Documents/CodexHostFiles`. URL, clipboard, Shortcuts, sharing, phone composer, authentication, notification, haptic, speech, screen, phone-network, Photos catalog/export, Contacts export/write/delete, and EventKit write commands use `open-url`, `set-clipboard`, `set-clipboard-url`, `set-clipboard-file`, `run-shortcut`, `share-text`, `dial-phone`, `compose-sms`, `compose-email`, `authenticate-owner`, `open-settings`, `notify`, `vibrate`, `speak-text`, `screen-snapshot`, `fetch-url`, `http-request`, `network-probe`, `photos-library`, `photos-export`, `contacts-all`, `add-contact`, `update-contact`, `delete-contact`, `add-calendar-event`, and `add-reminder` surfaces. `photos-export` accepts `{"limit":10}` for latest assets or `{"asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}` from the catalog. Contact mutation commands require identifiers from `contacts-all`, for example `{"surface":"update-contact","payload":{"contact_id":"CONTACT_IDENTIFIER","fields":{"phone":"+15555550100"}}}` or `{"surface":"delete-contact","payload":{"contact_ids":["CONTACT_IDENTIFIER"]}}`. The `full-snapshot` preset queues device profile, location, all granted contacts, photo-library catalog, clipboard, sensors, calendar, and reminders in one step. The WKWebView polls the queue and dispatches commands through the same native bridge, which lets host-side Codex drive allowed iPhone actions without another web-button tap.

EventKit mutation commands require identifiers from the `Calendar` or `Reminders` exports: `{"surface":"update-calendar-event","payload":{"event_id":"EVENT_IDENTIFIER","fields":{"title":"Updated"}}}`, `{"surface":"delete-calendar-event","payload":{"event_ids":["EVENT_IDENTIFIER"]}}`, `{"surface":"update-reminder","payload":{"reminder_id":"REMINDER_IDENTIFIER","fields":{"completed":true}}}`, and `{"surface":"delete-reminder","payload":{"reminder_ids":["REMINDER_IDENTIFIER"]}}`.

Media commands use the iOS MediaPlayer library permission: `{"surface":"media-library"}` exports songs, albums, and playlists, `{"surface":"play-media-item","payload":{"persistent_id":"MEDIA_PERSISTENT_ID"}}` starts a catalog item, and `{"surface":"media-control","payload":{"action":"pause"}}` accepts `play`, `pause`, `stop`, `next`, and `previous`.

Bluetooth commands use CoreBluetooth while the wrapper is foregrounded: `{"surface":"bluetooth-scan","payload":{"duration_seconds":8}}` scans nearby BLE advertisements and uploads identifiers, names, RSSI, service UUIDs, manufacturer data, and connectability hints.

LAN scan commands use Network.framework from the iPhone network path: `{"surface":"local-network-scan","payload":{"cidr":"192.168.1.0/24","ports":[80,443,22],"timeout_ms":1200,"max_hosts":64}}` expands a bounded IPv4 host set, probes the requested TCP ports, and uploads timing/status JSON.

Photo mutation commands require identifiers from `Photo catalog`: `{"surface":"update-photos","payload":{"asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"],"fields":{"is_favorite":true,"is_hidden":false}}}` updates metadata, and `{"surface":"delete-photos","payload":{"asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}` deletes explicit PhotoKit assets.

Photo album commands also use `Photo catalog` identifiers: `{"surface":"create-photo-album","payload":{"title":"Codex Album","asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}`, `{"surface":"update-photo-album","payload":{"album_id":"PHOTOKIT_ALBUM_IDENTIFIER","title":"Renamed"}}`, `{"surface":"delete-photo-album","payload":{"album_ids":["PHOTOKIT_ALBUM_IDENTIFIER"]}}`, `{"surface":"add-photos-to-album","payload":{"album_id":"PHOTOKIT_ALBUM_IDENTIFIER","asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}`, and `{"surface":"remove-photos-from-album","payload":{"album_id":"PHOTOKIT_ALBUM_IDENTIFIER","asset_ids":["PHOTOKIT_LOCAL_IDENTIFIER"]}}`.

The queue poller consumes one command at a time and waits for the native completion callback before polling the next entry, so multi-command snapshots do not race active iOS permission prompts, pickers, or capture sessions.

Each completed native command reports back to `/api/iphone/commands/<id>/complete`, so the Mac-side queue history records completion or failure plus saved-file counts.

The app is iPhone-first, supports portrait and landscape, and includes local-network and HTTP web-content permissions needed for a private LAN endpoint.
