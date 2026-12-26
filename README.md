# Circle

A native iOS and macOS app for exploring your people and staying in touch.

The current native explorer has three layouts: **Constellation**, **Pathways**
and **Orbits**, drawn full screen with profile photos on the people. Search for a
person, focus a group, follow recorded introductions, return to a previous
selection, swipe to pan (a flick keeps gliding), pinch or use zoom buttons, and
drag nodes with a pointer on the Mac. The small menu in the bottom-right corner
holds layout, grouping and display options, plus Refresh and Connection.
Display preferences persist locally. Reduced Motion is respected. Track people
locally for the reach-out list, set separate contact and hangout cadences,
priority, qualifying interactions, reminder preferences and snooze. Unknown
history stays explicit. Preview preferences are isolated from connected data.

Normal launch offers a read-only People connection through browser-approved
Soma enrollment. A complete refresh replaces the graph; failed refreshes
preserve its private offline copy. The **Map** tab pins people at their single
current base with their photo, groups everyone in one city (and in cities that
would overlap at the current zoom) under one pin that opens a chooser, filters
by circle and groups circles as where you met. A person
sheet shows circles, base history, hometown, presence and the newest profile
photo per platform, then the person's reach-out history and settings. **Current
presence and hometown are not connected yet.** The development preview
contains only explicitly labeled synthetic people, locations and contact history. Shared circle
membership does not imply friendship; residence and current presence are shown
separately, with missing facts marked Unknown.

## Development

Requires macOS, Xcode, XcodeGen, Swift, uv and just. No external Swift packages.
The app targets iOS 17 and macOS 14 or later.

```sh
just test                    # graph logic and call-reader fixtures
just check                   # Mac build
just run --preview-graph     # synthetic Mac explorer
just run                     # normal connection screen
just test-ui                 # Mac UI tests
CIRCLE_DESTINATION='platform=iOS Simulator,name=iPhone 17' just test-ui
```

`project.yml` generates `Circle.xcodeproj`; open the generated project for
interactive development. `CIRCLE_DERIVED_DATA` overrides the build cache,
which defaults to `~/Library/Developer/Xcode/DerivedData/Circle`.
`--reset-explorer-preferences` resets only preview display preferences.
`--reduce-motion` disables preview animation for deterministic interaction tests.

Debug builds use the development bundle ID `com.example.circle`; Release
builds use `com.alexmiller.circle`. These commands build local development
artifacts. XCUITest may request the Mac user's approval to enable UI Automation.
Secure enrollment needs a correctly signed build and the device's unlocked
Keychain. Replacement devices enroll independently; credentials are never
exported or recovered from another app. No iCloud sync is bundled.

## Local Mac signing

Ad hoc Mac builds support the preview and UI checks. Secure People enrollment
also requires a valid Mac provisioning profile and a matching Developer ID
Application identity. An iPhone profile cannot authorize this Mac Keychain.
Embed the Mac profile at `Contents/embedded.provisionprofile`, claim only this
app's identifier, team and private default Keychain group, and keep sandboxing
and outgoing network access enabled. Use a disposable signing keychain.

When signing a Debug artifact, sign its embedded debug libraries with the same
identity before signing the app. Remove UI-test exceptions from the normal app.
Verify the signature, certificate/profile match and exact entitlements before
launching it. This local check does not notarize, release or deploy the app.
Never replace native Keychain storage with a plaintext credential file.

## iPhone install

The iPhone build is an Ad Hoc IPA signed on GitHub Actions for the devices
registered in the Apple Developer account; nothing is published.

```sh
umask 077
age-keygen -o <private-identity>            # per dispatch, kept locally
age-keygen -y <private-identity>            # public recipient
gh workflow run build-ios.yml -f artifact_recipient=<public-recipient>
gh run watch <run-id> --exit-status
gh run download <run-id> --dir <private-dir>
age --decrypt -i <private-identity> -o <private-dir>/Circle.ipa <private-dir>/<artifact>/App.ipa.age
just ota <private-dir>/Circle.ipa
```

`just ota` adds the build to this Mac's shared install page,
`https://<tailnet name>/install/` (one entry per app, a newer build replaces
it, entries expire after `OTA_TTL_HOURS`, default 48), and prints that URL.
Open it in Safari on the iPhone with Tailscale connected and tap Install. The CI service account
and its GitHub secret come from `op-project-bootstrap .env.tpl --repo <owner>/circle`.

## Connect People

Enter your Soma hub's HTTPS origin and choose **Connect to People**.
Open the approval link and verify its code and read-only grants. Circle keeps
its generated device credential in the native Keychain. The operator configures
`circle-editor-v2`; customers never enter table names or an operator token.

The service-owned `circle.reader` configuration binds the logical people,
relations, locations and optional photos fields documented in
`CirclePeopleBindings`. Its column grants cover identity, display name,
circles, directed relationships, residence claims, photo records and
tombstones; photo bytes come only from the configured file prefixes. It grants
no writes, messages, streams, schema or replica synchronization. Circle checks the canonical Life
Core enrollment policy, exact grants and profile revision before reading.

Choose **My person record** to anchor your graph without guessing identity.
Tracking, cadence and graph preferences are local to the connected profile.
Residence is separate from presence; conflicting current residence claims stay
unknown. Same-named cities in different countries remain separate.

The private graph cache lives in the app's Application Support directory with
restricted file permissions. Cached presence is never reused. **Refresh** scans
all authorized pages before publishing; independent table reads are not an
atomic snapshot. **Disconnect and remove cached people** revokes the device
credential and clears the offline graph. Unconfirmed revocation retains the
credential for retry and displays the remaining action. A cancelled or expired
unapproved link is not proof of server revocation; check service devices if it
was approved afterward.

The bundled pure policy is pinned by `scripts/bundle_life_core.py`. Rebuild it
from the script's pinned clean Soma revision with `--source <checkout>`;
networking and secure storage remain native. Synthetic fixtures never contact
or modify the real service.

## Map

Bases are city and country text, geocoded on the device one at a time and
cached privately per connection, so pins are city-level: everyone sharing a
base shares a pin, and nearby cities merge while their pins would overlap. People with no current base, or with
conflicting current bases, stay unpinned and are counted. Circles describe how
and where you met, so the map never plots them as homes. Presence stays
Unknown until a source with a freshness policy is connected. Photos load
through the connection's own credential, verified against their SHA-256 and
cached by it; a photo stored outside the granted folders is labelled rather
than requested. A flat map cannot frame people on opposite sides of the world
at once; pan to see the rest.

## Reach out

The **Reach out** tab reads the service's maintained per-person, per-channel
communication summaries (iMessage, SMS, RCS, phone, FaceTime audio and video,
WhatsApp) and the import runs behind them. For each person it takes the newest
sent message, answered call and received message across channels. By default
a sent direct message, an answered direct call or a logged hangout resets the
clock; received messages are shown and reset it only if you choose. People are
grouped as Due now, Not contacted in 1 month, Not contacted in 3 weeks, History
unknown, Snoozed and In touch, each with the reason: time since the last
qualifying contact, cadence and due date, priority, snooze, and any newer
incoming message. No qualifying event in the known history is shown as
unknown, never as "never contacted", with each import's coverage (complete or
partial, and why) and the last refresh time.

Message, Call, WhatsApp and FaceTime open that app. The phone number or email
comes from this device's Contacts when you tap: the person's linked address
card first, otherwise a name match you choose from. Nothing is stored, and
opening a conversation never counts as contact. When an app is missing, Circle
tries its fallback (WhatsApp's web link, FaceTime audio for calls on the Mac)
and otherwise says so.

Reminders are local notifications, off until you enable them for a person.
Quiet hours delay them, an option hides names on the lock screen, and Snooze
for a week works from the notification. A fresh qualifying contact replaces a
pending reminder; a delivered one is not repeated. Hangouts have no recorded
source yet, so the hangout cadence has no due date.

## City-only arrival confirmation

The prepared visit engine confirms arrival after two fresh source checks at
least five minutes apart and alerts once per visit. Confirmed departure also
requires two fresh checks before a later visit can alert. Missing, stale or
paused readings cannot prove departure. Saved device/profile state prevents a
restart from repeating an alert. Collection time is not a measured location
fix. The alert core reads one collector record, matches it city-only against
this device's geocoded city (or district) with region and country agreeing when
both show one, and applies the measured freshness cutoff (not paused, displayed
age at most 10 minutes, check at most 15 minutes old); the notification shows
the observed place and says distance unknown. Live source enrollment, this
device's location and notification delivery remain unconnected. The prepared stream reader supports
the service's bounded original-body pages with opaque cursor encoding and
exact read-only enrollment checks. It creates no profile or credential and
does not treat a whole-stream append as a latest-per-person position.

## Nearby alert push service

`circle-push` runs on the Mac that collects Find My checks. It evaluates the
approved visit rules every two minutes and pushes "Sam is nearby" straight to
APNs, so alerts arrive with the phone asleep. Install it with the flake's
`darwinModules.default`:

```nix
services.circle-push = {
  enable = true;
  user = "alice";
  hubUrl = "https://soma.example.workers.dev";
  hubTokenCommand = "/usr/bin/security find-generic-password -s circle-push -a soma-hub -w";
  apnsKeyCommand = "/usr/bin/security find-generic-password -s circle-push -a apns-key -w";
  teamId = "ABCDE12345"; keyId = "KEY1234567";
  checksStream = "friend_city_checks"; locationStream = "location";
  bindings = {   # your table and column names
    people = { table = "people"; fields = { id = "id"; name = "name"; deleted = "deleted_at"; hangoutCadence = "hangout_cadence"; }; };
    locations = { table = "person_locations"; fields = { id = "id"; person = "person_id"; city = "city"; country = "country"; end = "end"; deleted = "deleted_at"; }; };
    hangouts = { table = "hangouts"; fields = { id = "id"; date = "date"; people = "person_ids"; deleted = "deleted_at"; }; };
  };
  # allowTailnetOwner = true;                # this Mac's tailnet owner may register a phone (default)
  # allowedLogins = [ "bob@example.com" ];    # anyone else on the tailnet
  tailscaleHttpsPort = 8445;                  # phones register at https://<mac>.<tailnet>.ts.net:8445
};
```

The hub token needs exactly `streams:read:<checks>`, `streams:read:<location>`
and read on every column named in `bindings`. With the cadence, locations and
hangouts bindings it also sends same-city hangout reminders: every 30 minutes,
between 10:00 and 20:00, a person whose cadence has passed since the newest
logged hangout and whose single current base is the city you are in, at most
once per cadence period. For a separate saved-city arrival list, add a binding such as:

```nix
services.circle-push = {
  findMyRosterFile = "/path/to/current-find-my-roster.json";
  bindings.arrivalReminders = {
    table = "circle_arrival_reminders";
    fields = { id = "id"; person = "person_id"; city = "override_city";
               country = "override_country"; deleted = "deleted_at"; };
  };
};
```

Each active row opts one person in. An empty city uses their single current
People base. The roster file is a JSON object mapping source keys to People
IDs. The service re-reads it and skips arrival reminders if it cannot load
the roster. A confirmed entry sends once per city visit, independently of
hangout cadence. The hub credential needs read access to the five arrival
columns in the binding.

The APNs key is a Circle-only
.p8 key (stored as base64 or PEM). Then, in the iPhone app: Connection, enter the
alerts server address, choose whether to receive Find My nearby alerts and
set the minimum time apart in days, then tap **Save nearby alert settings**.
The default is seven days. Being detected in the same city resets the timer.
Circle needs an observation to measure the time apart, and will send at most
one alert per confirmed visit. Preferences apply to this phone.
`circle-push test ...` (same flags) sends a labeled test push.

## Call history utility

The read-only macOS SQLite utility is available via `just calls` and as an
installable `circle-calls` package (`nix build .#circle-calls`).
See [its usage and Full Disk Access requirements](scripts/README.md).
Its output contains private contact metadata and must stay outside git.

## Verification

Pure Swift tests cover the summary reader (tombstones, identity, coverage),
reset rules, unknown coverage, groups and reasons, calendar cadence, reminder
planning with a fixed clock, quiet hours, deep links, preference isolation, relationship direction, overlapping groups, unknown
locations, focus restoration, cyclic/disconnected graphs, 1,500-person layouts,
validated preferences and camera bounds. UI tests cover normal/preview launch,
search, layouts, back navigation, city modes, preference restoration, tracking,
reach-out groups, reasons and settings, and gestures on macOS and iOS. An
opt-in iOS simulator smoke opens each deep link through a synthetic contact
card and captures a delivered reminder.

## Offline city lookup for the cloud sender

The cloud lookup works from a local copy of public maps. It makes no geocoding
requests. The installed Mac sender continues to use Core Location until cutover.

1. Get the US Census Bureau's [2024 national Places file at 1:500,000](https://www2.census.gov/geo/tiger/GENZ2024/shp/cb_2024_us_place_500k.zip) and [county subdivisions](https://www2.census.gov/geo/tiger/GENZ2024/shp/cb_2024_us_cousub_500k.zip).
2. Download every Parquet part under `theme=divisions/type=division_area/`
   from one [Overture Maps release](https://docs.overturemaps.org/getting-data/).
   Use a separate input directory outside the checkout. The US uses Census
   places because some US cities only appear as counties in Overture.
3. Build into a fresh directory. Only use the output after a successful build.

```sh
uv run scripts/city_tiles.py "$ASSET_DIR/cities" "$INPUT_DIR/cb_2024_us_place_500k.zip" "$INPUT_DIR/cb_2024_us_cousub_500k.zip" "$INPUT_DIR"/*.parquet
```

Pass the Worker's static asset binding rooted at `$ASSET_DIR` and the own
location record to `cityAt(assets, {lat, lon, acc})` in `cloud/city.js`.
Accuracy is in meters. The lookup reads one two-degree tile and decompresses
only polygons whose bounds contain the fix. Missing coverage, overlapping
places and uncertain edges return null. Treat that as unknown for both arrivals
and departures. Asset errors must leave visit state untouched.

These maps approximate boundaries. They do not guarantee worldwide city or
district coverage. Local names may differ from the phone's display language.
Do not substitute a nearest city. Refresh the assets together from a single
release and repeat representative city and border checks before deployment.

US source: [US Census Bureau cartographic boundaries](https://www.census.gov/geographies/mapping-files/time-series/geo/cartographic-boundary.html).
Other localities: © OpenStreetMap contributors, Overture Maps Foundation.
See [Overture attribution and source licenses](https://docs.overturemaps.org/attribution/)
and the [Open Database License](https://opendatacommons.org/licenses/odbl/1-0/).
Generated data stays outside source control.

## Cloud alerts and iPhone enrollment

Set the GitHub repository variables CIRCLE_PUSH_HOST (the bare HTTPS Worker
hostname) and CIRCLE_D1_ID (the UUID printed by `just cf-setup`). Set
CF_PROVISION_TOKEN for operator setup. The setup command creates the database
and a non-sending Worker when absent and applies the idempotent schema. The
project provisioner creates a deployment token scoped to the existing Worker
and a separate Soma reader using CIRCLE_CONFIG (hub, checks, location, zone,
topic, optional hideNames, and the same bindings as the Mac). The workflow
builds public map assets including Census county subdivisions for New England
towns and deploys in shadow mode by default. Set CIRCLE_PUSH_HOST in the
build environment for local signed builds too.

On iPhone open your short-lived Circle invitation. Allow alerts when asked.
The link supplies only a one-time code. The installed app chooses the server,
posts the Apple device token and alert preferences, then saves the returned
credential in this phone's Keychain. The server stores a hash for authentication.
For a replacement device or expired link request a fresh invitation. Use
Connection to change your settings. Existing tailnet registration remains
available on the Mac during testing.

Cloud delivery requires an APNS secret containing the Apple key ID (keyId),
team ID (teamId) and base64 PKCS#8 DER key (privateKey). Keep the control
row in shadow mode while verifying the signed app. If the collector stops,
the last complete roster remains in effect. Only fresh friend observations
can confirm nearby events. Saved-city arrivals also require fresh phone fixes.

Use `uv run scripts/cloud_admin.py status` with operator access to inspect
delivery mode, last evaluation and device count. Pipe the `invite` command
directly to a trusted clipboard and open the link on the phone within ten
minutes. With one registered phone in shadow mode, `test` queues one labeled
notification for the next scheduled run. Confirm receipt on the phone.

For cutover, stop the old sender and pass its protected state file to
`stage --old-sender-stopped --snapshot PATH`. This converts the Swift timestamps,
keeps the confirmed visits and reminder history, and verifies a read-back with
cloud delivery paused. Use `activate` with the same arguments only after checking
the staged result. The cloud reader uses an overlapping 30-minute window and
per-person check IDs rather than continuing a provider cursor indefinitely.
To roll back, pause the cloud sender first and reconcile intervening visits
before enabling the old sender. Never copy the old device token file into CI.
