# Circle

Native SwiftUI iOS and macOS relationship explorer. The explorer is a
full-screen graph (Constellation, Pathways, Orbits) with profile photos on
nodes, a floating search/focus bar, details beside it when wide (760 pt+) or in
a half-height sheet otherwise, and one bottom-right menu per tab (layout,
grouping and display options, then Refresh and Connection). It supports focus
history, group selection, base/current city distinctions, finger-tracking pan
with momentum, zoom down to 1%, Fit graph for the full layout, pointer-only
node dragging (macOS) and saved display preferences. Circle-local tracking and per-person reach-out settings persist
by profile. Normal launch offers native read-only People enrollment; `--preview-graph`
explicitly opens synthetic data, including synthetic contact history.
The Reach out tab reads the service's maintained communication summaries and
import coverage (never streams or source apps): per person, best-of across
channels for last sent message, last answered call and last received message.
The default clock resets on a sent direct message, an answered direct call or
a logged hangout (the optional `hangouts` binding: newest past day per person,
counted at local noon; same-city hangout reminders come from `circle-push`); incoming-only activity is
shown but resets only when enabled per person. Groups: Due now (elapsed past
cadence), Not contacted in 1 month, Not contacted in 3 weeks, History unknown,
Snoozed, In touch, each row with its reason. Missing history or no qualifying
event in coverage is Unknown, never "never contacted"; partial import coverage
and separate latest history summary and app fetch times are shown. Message,
Call, WhatsApp and FaceTime open the app's own scheme with fallbacks (macOS `imessage:` then `sms:`, `tel:`
then `facetime-audio:`; WhatsApp `whatsapp://` then `https://wa.me/`); the
number or email is read from this device's Contacts at tap time (confirmed
address-book link first, else a name match with a chooser), never stored.
Opening a compose view never counts as contact. Reminders are local
notifications, off by default and enabled per person, with quiet hours,
lock-screen name hiding, a Snooze action and no push server; a request id
names the person and its due or snooze moment, and a ledger keeps a delivered
reminder from repeating.
City-only visit logic requires two fresh checks at least five minutes apart
for arrival and departure, and emits one candidate per confirmed visit. It
persists per person/profile, including the most recent fresh, confirmed
same-city observation. Unknown or paused readings never prove departure.
The push service checks the time from that observation to the start of the
next visit. For a first visit, the earliest fresh observation in a different
city can start the timer. If that timer cannot satisfy an enabled device's
threshold and there is no saved same-city visit, Circle Push checks bounded
Soma stream history using its existing stream grants. It compares each fresh
friend observation with a contemporaneous own location fix and uses the newest
same-city sighting, or the earliest corroborated away sighting if none is known.
Unpaired locations and unavailable archive reads cannot extend the interval.
`NearbyAlerts.swift` parses one `findmy_ax` collector record, matches it
city-only (same city or this device's district, region/country agreeing when
both show one; no metro or distance inference) and defaults to the measured
freshness (not paused, displayed age <= 600 s, check <= 900 s old).

Nearby alerts are delivered by `circle-push` (SwiftPM `push/`: library
`CirclePush`, executable `circle-push`, tests `push/Tests`), a service on the
Mac that runs the Find My collector, never the phone. Each run it walks
`friend_city_checks` pages from its saved cursor (re-reading the last page),
geocodes the latest fix of the location stream with Apple's geocoder, applies
`NearbyWatch`, and sends straight to APNs with Circle's own key (ES256 provider
token, production or sandbox per device). Its state (`state.json` cursor +
visits, `devices.json` tokens) lives in its state dir, 0600. Phones register at
`POST /devices {token, environment}` on a loopback port exposed by
`tailscale serve`; only the Mac's own tailnet owner (`--allow-tailnet-owner`, read
from `tailscale status`; a tagged Mac has no owner, so its tailnet's single human
user stands in, and several humans means nobody) and `--allowed-login` users are
accepted, so no login or email is ever written into config. Secrets
arrive only through `--hub-token-cmd` / `--apns-key-cmd`. The iOS app's
Connection sheet has the alerts server, enabled toggle and 1-365 day
minimum time apart. The server saves them per device token, defaults to
seven days where no preferences are saved, and preserves preferences from
registration requests without those fields. These controls apply to the
Find My city alert. Release iOS
builds carry `aps-environment` (needs Circle's own Ad Hoc profile with Push,
never the wildcard). `nix/push-package.nix` builds it with Swift 6 from this
flake's own nixpkgs; `nix/darwin-module.nix` is `services.circle-push`.
`circle-push test` sends a labeled test notification to every registered phone.
Its `--bindings` JSON names the user's tables (people with optional
`hangoutCadence`, locations, hangouts); with all three it also sends same-city
hangout reminders (`Hangouts.swift`: every 30 min, 10:00-20:00, cadence passed
since the newest logged hangout, single current base equal to your city, once
per cadence period; state `hangoutReminded` is optional so older state files load).
The optional `arrivalReminders` projection (id, person, city, country, deleted)
provides a separate opt-in list. A null city uses a single current People base;
an explicit city and optional country override the reminder destination only.
`--find-my-roster` supplies the current Find My IDs and excludes them from this
path. Missing or unreadable roster input suppresses arrival reminders.
Two distinct fresh own-location fixes five minutes apart confirm a city visit.
The service persists evaluation state before sending pushes. A failed save
leaves the previous state in memory for retry. The confirmed city persists
across restarts, and only a confirmed different city rearms the visit. Arrival
text describes saved bases and respects name hiding.

Writes from the app (profile `circle-editor-v2`): the person's `hangoutCadence`
through a revision-checked `tables:patch` (needs `updated`/`hub` beside it) and
logged hangouts through the create-only `hangoutLog` policy (`Editor.swift`;
target id = UUIDv5(namespace, ["v1", sourceKind, sourceId, 0]), one source id
per tap so a retry settles as existing). A people table with an enforced
invariant that reads another table makes the hub refuse every narrow patch on
it ("insufficient scope"); creates on `hangouts` are unaffected.
The Map tab pins each person with exactly one current base (city-level,
geocoded on device) with their photo; one pin per city, merged with nearby
cities while they would overlap on screen (Mercator distance at the settled
camera), and a multi-person pin opens a photo chooser. The shared bottom-right
menu shows or hides Map Details. The panel starts closed and opens below the
map on narrow screens or beside it on wide screens. The panel filters pins by
circle, lists met-where groups and opens person details: circles, base history,
hometown (Unknown: no granted column carries it), presence (Unknown until the
collector feed is connected) and the newest photo per platform, followed by
the person's reach-out sections. Current presence is not implemented. Never imply preview data is live.

## Build and verification

`project.yml` is the source of truth. XcodeGen produces the ignored
`Circle.xcodeproj`. Requires Xcode and XcodeGen on macOS. No external Swift
packages. Deployment targets: iOS 17 and macOS 14. Debug bundle ID
`com.example.circle` (local builds and UI tests, so they never share the signed
app's container or Keychain); Release bundle ID `com.alexmiller.circle`, the
shipped identity, never renamed.

- `just gen`: regenerate the Xcode project.
- `just check`: locally signed native build; no installation or deployment.
- `just test`: pure Swift graph/state tests, Python call-reader tests and the
  signing helper/workflow regressions.
- `just test-ui`: XCUITest flows on `CIRCLE_DESTINATION` (default macOS; the
  mini's locked console cannot enable macOS UI automation, so run the iOS
  simulator there).
  `ReachOutSmokeUITests` is an opt-in iOS simulator smoke
  (`TEST_RUNNER_CIRCLE_SMOKE=1`, after `xcrun simctl privacy <udid> grant
  contacts` for `com.example.circle` and its `.uitests.xctrunner`): it creates
  and removes one synthetic contact card, opens each deep link, checks the
  fallbacks and screenshots a delivered reminder. XCUITest cannot query system
  banners; the attached screen captures show them.
- `just run --preview-graph`: launch synthetic Mac preview.
- `just run`: launch unconnected Mac app.
- `just calls --help`: existing call-history CLI.
- `just ota <ipa>`: add a verified Ad Hoc IPA to this Mac's shared tailnet
  install page (`https://<tailnet name>/install/`, listed `OTA_TTL_HOURS`,
  default 48; a newer build replaces the app's entry). `scripts/ota-install.py`
  is the ios-app template's; keep it in sync.

Secure Mac enrollment needs a matching Developer ID identity and Mac profile,
embedded at `Contents/embedded.provisionprofile`, authorizing the app's private
Keychain group. Ad hoc Mac signing is for preview/UI checks. Sign embedded Debug
libraries with the same identity, remove test exceptions from the normal app,
and use a disposable signing keychain. No plaintext credential fallback.

Set `CIRCLE_DESTINATION` to an explicit available iOS Simulator destination
for build/UI tests. `CIRCLE_DERIVED_DATA` overrides the cache location; keep it
outside cloud-synced folders. UI automation permissions are native user state.

## iPhone Ad Hoc (CI)

`.github/workflows/build-ios.yml` is manual dispatch only, from the ios-app
template. It reads `OP_SERVICE_ACCOUNT_TOKEN` (the `circle-ci` service account:
read on the Circle vault and the approved shared Apple Signing vault). The
`.env.tpl` and workflow `op://` refs are the bootstrap manifests. Signing uses
the shared Apple Distribution certificate and Wildcard Ad Hoc Profile: the iOS
app claims only its application identifier, team and default Keychain group. A
capability a wildcard profile cannot carry (App Groups, push, iCloud) needs an
app-specific profile first. The device is `Circle ENV/IOS_DEVICE_ID`, checked
against the source and exported profiles.

Each dispatch takes a per-dispatch public age recipient and uploads only the
encrypted `App.ipa.age` (one-day retention). Download, decrypt and verify it
locally, keep the IPA out of synced folders, then install through the paired Mac
or `just ota <ipa>`. `scripts/sign-ios.py` and its tests are the template's;
keep them in sync with it. Never print signing values or device identifiers.

## Source map

- `nudge/nudge/Graph/`: graph values, layouts, preferences, native enrollment, bounded HTTP reads,
  secure Keychain storage and private cache. `CommunicationHistory.swift`:
  summary/import/address-book-link reader; `ReachOut.swift`: assessment,
  groups and reasons; `ReachOutReminders.swift`: reminder plan, quiet hours and
  ledger reconciliation; `ContactLinks.swift`: Contacts matching and URLs. `PeopleMap.swift`: map pins and
  clusters, geocode cache, photo choice, thumbnails and the content-addressed photo
  cache. `NearbyAlerts.swift`: collector records, city-only area rule, freshness
  and alert text over `NearbyVisits.swift`.
- `nudge/nudge/`: native views and explicit synthetic development fixture.
  `ReachOutModel.swift` (per-profile settings, notification scheduling and the
  Snooze action), `ReachOutView.swift`, `ContactActions.swift` (Contacts
  access and URL opening), `CircleChrome.swift` (shared avatar thumbnails and
  the bottom-right menu), `NearbyAlertsView.swift` (alerts server setting,
  APNs token registration, app delegate). `PreviewGraph.swift` serves
  generated portraits to the explicit preview only.
- `push/`: the nearby-alert push service (see above); `nix/`: its package and
  nix-darwin module.
- `GraphTests/`: Swift Testing, including large graphs and invalid preferences.
- `nudge/nudgeUITests/`: real native interactions through XCTest.
- `scripts/call_log.py`, `tests/`: read-only call reader, scoped event identity,
  observed coverage and synthetic SQLite/WAL fixtures. `flake.nix` packages
  `circle-calls` without requiring a checkout at runtime. Unknown source flags
  stay unknown; local inventory is not proof of complete history.

Keep canonical identity and recorded direction. Shared circles never imply
friendship. Explorer’s Family grouping derives connected components from parent,
child and stepparent edges, retaining unlinked people in their own group. Edges: met_through is the directed arrow; `introduced` (dashed,
details name the introducer from the optional relations `introducer` field) and
`knows` (hairline) are undirected, one edge per pair, strongest kind drawn. Base city is not current presence. Unknown is explicit. Views
cache layout positions; no all-pairs force layout per animation frame. The
constellation shelf-packs each group as a disk sized by its own members. A
gesture offsets or scales the already rendered graph layer (twice the
viewport) and commits to the camera in steps; graph nodes are tap gestures,
not Buttons, so a swipe never selects.
An optional service-bound `circleDefinitions` registry adds stable metadata IDs,
reviewed names/kinds, period wording and exact dates, parent and linked-person
references. Membership comes from a people `circleIDs` field (registry row IDs,
mapped to each row's `sourceLabel`; the registry binding is then required and a
failed registry read fails the refresh) or, in older profiles, a `circles`
field of exact labels. A binding carries exactly one of the two. Registry label, ID and reference matching uses
exact UTF-8 bytes; display strings are preserved. Malformed optional cached
metadata is isolated from the strictly decoded People/cache envelope.
Mapped Explorer groups use the registry display name. Unmapped labels keep their original
wording and legacy group IDs. New connections enroll with the registry profile. An existing
connection can upgrade from Connection. Circle verifies the replacement registry read before
switching credentials, preserves the preference and offline-cache namespace, then retires the old token. Registry reads use the bounded projected reader;
duplicate labels, dangling references, cycles and invalid dates invalidate the
metadata, never the People graph. Failed optional refreshes retain valid previous
metadata marked unavailable; cached metadata is validated before use. No timeline
UI or automatic semantic classification follows from this binding.

Circles are met-where labels and are never plotted as residence; they carry
no place flag, so the map does not geocode circle names. Hometown stays
Unknown unless a granted column carries it. There is no preferred-photo flag:
show the newest `fetched_at` per platform and let the user pick.

All personal records, credentials, transcripts, contact exports and raw task
snapshots stay outside git. Ignored `designs/` may contain private snapshots;
never force-add it. Build/test artifacts are ignored scratch. Synthetic
preview preferences use a separate key from connected profiles.

## People service boundary

Circle is a dedicated Soma consumer through its supported API (reads, plus the
two narrow writes above).
The service owns the `circle-editor-v2` profile and its `circle.reader` table/column
bindings; personal schema and values never ship in this repo. The reader
requires exactly the grants `CirclePeopleBindings.scopes` derives: projected
columns for people, relations, locations and the optional photos binding, the
optional history bindings (`summaries` and `imports` together, `contacts` for
address-book links, `hangouts` for logged hangouts), the optional relations
`introducer` field, plus one `files:read:<prefix>` per photo binding `files`
prefix (live: 56 columns, `photos/people/` and `photos/records/`, 58 grants). History reads are
the full summary table, imports by equality on source (newest live run per
source decides its coverage) and links by equality on the address-book
platform; tombstones are dropped. A failed history read keeps the last
history beside a fresh People graph. Photos are requested only for keys under a granted prefix;
other keys show as stored outside Circle's access without a request. No broad
token, schema pull, replica sync, other writes or streams follow from that grant. Each device enrolls its own credential
and keeps it in native Keychain storage. Service rotation/revision changes
require explicit reenrollment, never a wider fallback.

The bundled policy supports exact stream enrollment separately from People
access. `CircleStreamReader` reads one bounded original-body page, preserving
opaque cursors and rejecting duplicate IDs; it makes no current-presence or
full-coverage claim. Only stream records accept bounded query parameters. No
stream enrollment UI or live credential is connected.

Use canonical Soma core policy via the pinned bundled JavaScript resource;
`scripts/bundle_life_core.py` rebuilds it. File grants need a pin whose scope
grammar accepts `files:` (the current pin does); an older pin rejects such a
profile at approval and revokes the candidate. Never duplicate its validation policy
in Swift. Publish only complete validated reads. Failed refreshes preserve the
last graph and show an error; independent table pages are not a snapshot.
Cache lives under Application Support with private permissions and never
revives current presence. Per profile: `<key>.json` graph, `<key>.places.json`
geocode results (misses retried after 7 days, failures never cached) and
`<key>.photos/<sha256>` bytes verified on every read. Disconnect clears it after confirmed revocation;
401 alone is not proof an unapproved candidate cannot be approved later, but a
401 for the stored, approved credential means the service already revoked it.

Use `just gen`, which resolves XcodeGen's real binary so its bundled settings
presets are found. Direct invocation through the Nix profile symlink omits them.

## Cloud city lookup

`cloud/city.js` resolves own-location fixes using static boundary assets built
by `scripts/city_tiles.py` (see README). A null result is unknown, never evidence
of being away. Keep coordinate lookups offline. `just test` exercises the tile
compiler and Worker reader together and runs the Bun geometry tests.

## Circle cloud sender

The cloud workflow deploys the Circle Worker, its static map assets and two-minute
trigger on main. Circle owns the D1 database and the Worker. Run `just cf-setup`
under operator access to initialize the schema. CI has Individual Workers Editor
for Circle only. Soma is accessed through a dedicated read-only client with
the two stream grants and the projected columns named by CIRCLE_CONFIG. No
provider credential goes to the phone.

The control row starts in shadow mode. A shadow evaluation may store its
own visit state but cannot send reminders. A single explicitly requested
test targets one registered device. Keep the Mac sender active until the
phone test is confirmed. Never enable two live senders. Preserve the Mac
snapshot and verify the imported visits before activating cloud delivery.
