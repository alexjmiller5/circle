# Circle

Native SwiftUI iOS and macOS relationship explorer. The explorer is a
full-screen graph (Constellation, Pathways, Orbits) with profile photos on
nodes, a floating search/focus bar, details beside it when wide (760 pt+) or in
a half-height sheet otherwise, and one bottom-right menu per tab (layout,
grouping and display options, then Refresh and Connection). It supports focus
history, group selection, base/current city distinctions, finger-tracking pan
with momentum, zoom down to 1%, Fit graph for the full layout, pointer-only
node dragging (macOS) and saved display preferences. Normal launch offers
native People enrollment; `--preview-graph` explicitly opens synthetic data.
The tabs are Explorer and Map.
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
Its `--bindings` JSON names the user's people table (id, name, deleted), read
only to name the friend in an alert. Other tables in an installed bindings
file, a people `hangoutCadence` field, unknown `--name value` arguments and
extra keys in `state.json` are accepted and ignored. The service persists
evaluation state before sending pushes; a failed save leaves the previous
state in memory for retry.

The app makes no writes to the service.
The Map tab pins each person with exactly one current base (city-level,
geocoded on device) with their photo; one pin per city, merged with nearby
cities while they would overlap on screen (Mercator distance at the settled
camera), and a multi-person pin opens a photo chooser. The shared bottom-right
menu shows or hides Map Details. The panel starts closed and opens below the
map on narrow screens or beside it on wide screens. The panel filters pins by
circle, lists met-where groups and opens person details: circles, base history,
hometown (Unknown: no granted column carries it), presence (Unknown until the
collector feed is connected) and the newest photo per platform. Current presence is not implemented. Never imply preview data is live.

## Build and verification

`project.yml` is the source of truth. XcodeGen produces the ignored
`Circle.xcodeproj`. Requires Xcode and XcodeGen on macOS. No external Swift
packages. Deployment targets: iOS 17 and macOS 14. Debug bundle ID
`com.example.circle` (local builds and UI tests, so they never share the signed
app's container or Keychain); Release bundle ID `com.alexmiller.circle`, the
shipped identity, never renamed.

- `just gen`: regenerate the Xcode project.
- `just check`: locally signed native build; no installation or deployment.
- `just test`: cloud admin and Worker tests, the tile compiler, pure Swift
  graph/state and push-service tests and the signing helper/workflow regressions.
- `just test-ui`: XCUITest flows on `CIRCLE_DESTINATION` (default macOS; the
  mini's locked console cannot enable macOS UI automation, so run the iOS
  simulator there).
- `just run --preview-graph`: launch synthetic Mac preview.
- `just run`: launch unconnected Mac app.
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
the shared Apple Distribution certificate and Circle's dedicated Ad Hoc
profile with production push enabled. Keep the profile reference in Xcode
build setting syntax so generation cannot capture the shell's default profile.
The device is `Circle ENV/IOS_DEVICE_ID`, checked
against the source and exported profiles.

Each dispatch takes a per-dispatch public age recipient and uploads only the
encrypted `App.ipa.age` (one-day retention). Download, decrypt and verify it
locally, keep the IPA out of synced folders, then install through the paired Mac
or `just ota <ipa>`. `scripts/sign-ios.py` and its tests are the template's;
keep them in sync with it. Never print signing values or device identifiers.

## Source map

- `nudge/nudge/Graph/`: graph values, layouts, preferences, native enrollment, bounded HTTP reads,
  secure Keychain storage and private cache. `PeopleProjection.swift`: the
  profile bindings, their exact grants and the graph projection. `PeopleMap.swift`: map pins and
  clusters, geocode cache, photo choice, thumbnails and the content-addressed photo
  cache. `NearbyAlerts.swift`: collector records, city-only area rule, freshness
  and alert text over `NearbyVisits.swift`.
- `nudge/nudge/`: native views and explicit synthetic development fixture.
  `CircleChrome.swift` (shared avatar thumbnails and the bottom-right menu),
  `NearbyAlertsView.swift` (alerts server setting, APNs token registration,
  app delegate and the notification delegate that shows an alert while Circle
  is open). `PreviewGraph.swift` serves
  generated portraits to the explicit preview only.
- `push/`: the nearby-alert push service (see above); `nix/`: its package and
  nix-darwin module.
- `GraphTests/`: Swift Testing, including large graphs and invalid preferences.
- `nudge/nudgeUITests/`: real native interactions through XCTest.
- `cloud/`: the Worker sender and its tests; `scripts/`: operator, signing,
  install-page and map-asset tools; `tests/`: project and secrets checks.
  `flake.nix` packages `circle-push`.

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

Circle is a dedicated Soma consumer through its supported API and only reads.
The service owns the `circle-editor-v2` profile and its `circle.reader` table/column
bindings; personal schema and values never ship in this repo. The reader
requires exactly the grants `CirclePeopleBindings.scopes` derives: projected
columns for people, relations, locations and the optional photos binding, the
optional relations `introducer` field, plus one `files:read:<prefix>` per
photo binding `files` prefix. The enrolled profile also binds tables and
grants Circle does not use: `summaries`, `imports`, `contacts`, `hangouts`,
the `hangoutLog` create policy and the people `hangoutCadence`, `updated` and
`hub` fields (a `tables:patch` grant on the cadence column). Circle never
reads those tables or writes, but `CirclePeopleBindings` must keep decoding,
validating and deriving exactly those grants, or the exact-grant check against
the enrolled profile fails and the connection is refused. Drop them from the
bindings only together with enrolling a leaner profile. The people read still
requests every bound people column. Photos are requested only for keys under a granted prefix;
other keys show as stored outside Circle's access without a request. No broad
token, schema pull, replica sync or streams follow from that grant. Each device enrolls its own credential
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
the two stream grants and the people columns named by CIRCLE_CONFIG (other
bindings, `zone` and extra saved-state keys there are ignored). No
provider credential goes to the phone.

The control row starts in shadow mode. A shadow evaluation may store its
own visit state but cannot send alerts. A single explicitly requested
test targets one registered device. Keep the Mac sender active until the
phone test is confirmed. Never enable two live senders. Preserve the Mac
snapshot and verify the imported visits before activating cloud delivery.
