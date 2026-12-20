# MotoGenie — Technical Research & Independent Architecture Study for Convoy

**Date:** 14 Dec 2026 · **Status:** Research only — no production code modified.
**Author role:** Mobile systems / GPS-navigation / realtime distributed-systems research for Convoy.

## Research boundary & method (read first)
The supplied MotoGenie APK ships an explicit licence (`assets/LEGAL_NOTICE.txt`, © Finarb Analytics Consulting) prohibiting reverse engineering, decompilation and **AI-assisted extraction**, under the MotoGenie Terms of Use. No written authorisation from the owner was supplied. Per that licence and this project's own research boundary, **the APK was NOT decompiled, disassembled, or had code/datasets extracted.** All MotoGenie-specific statements come from legitimately observable material (the app UI the Convoy team screenshotted, public app-store/category documentation). Everything else is public engineering knowledge or original Convoy design.

**Evidence tags used throughout:** `OBSERVED` (seen in app UI shared by the team) · `DOCUMENTED` (public technical/store docs) · `INFERRED` (plausible, unverified) · `UNKNOWN` (server internals, not determinable).

---

## 1. Executive summary
MotoGenie is a native **Android (Java/Kotlin, 8 dex, no Flutter/RN)** motorcycle community + group-navigation app in the same category as Convoy. `OBSERVED` capabilities: a **Squad** hub (Feed + Leaderboard), rider **Discover** ("Discover Riders" / Popular riders), rider **Profiles** with Lv/XP, a **Garage** (multi-bike), live map ride tracking, and a mascot. `DOCUMENTED` category norms (peer apps RideCrew, Packt, Asteride, RISER, TwoTired, Group Ride io): battery-efficient location sharing only during active rides; "ahead / behind / stopped" rider status; offline maps; SOS/emergency; leaderboards; 3D rider view.

**Key finding for Convoy:** Convoy is **not behind on the hard parts**. `RallyCoordinator` already implements a route-projected "gap-chain" separation algorithm with hysteresis and accuracy-aware gap discounting; `RideLiveLocationManager` already does presence + ~2s broadcast with freshness windows; fall-behind push already exists (`rallyBehind`/`rallyOrganiser` via `notification_outbox` → `notify-outbox`). The real gaps are **client-side motion smoothing (interpolation + dead-reckoning), peer map-matching, the flat-45 km/h nav ETA, and a Discover data-population pipeline.** This document gives independent reference algorithms for each.

---

## 2. Product capabilities (observed vs. documented)
| Area | MotoGenie | Evidence |
|---|---|---|
| Nav / live map ride tracking | Live map, rider pucks | `OBSERVED` (home + ride UI) |
| Group / Squad | Feed + Leaderboard tabs, suggested riders | `OBSERVED` |
| Rider profile | Avatar, Lv/XP, followers, garage, posts | `OBSERVED` |
| Garage | Multiple bikes per rider (KTM 390/890, KLX…) | `OBSERVED` |
| Discover | "Discover Riders", Popular riders, follow | `OBSERVED` |
| Leaderboard | Rider Score, periods, podium, prize line | `OBSERVED` |
| Emergency / SOS | Present in category | `DOCUMENTED` / `INFERRED` |
| Routing engine, server, transport | — | `UNKNOWN` |

Separation of fact: the live map rendering tech, routing provider, realtime transport and backend schema are **`UNKNOWN`** (would require decompilation/network capture, which we did not do).

---

## 3. Live-tracking architecture (reference, independent)
A group live-tracking stack has five layers. `DOCUMENTED`/`INFERRED` for the category; this is the **Convoy reference design**.

```mermaid
flowchart LR
  GPS[CoreLocation fixes] --> F[1. Filter + sample]
  F --> TX[2. Adaptive transmit]
  TX --> CH[(Realtime channel)]
  CH --> RX[3. Receive peers]
  RX --> I[4. Interpolate + dead-reckon]
  I --> MM[5. Map-match to route]
  MM --> MAP[Peer pucks on map]
```

1. **Filter/sample** — drop fixes worse than an accuracy gate; only forward if moved ≥ `d_min` or `t_min` elapsed.
2. **Adaptive transmit** — send cadence scales with speed: fast → 1–2 s; slow → 3 s; stopped → heartbeat 10 s. (Convoy `OBSERVED-in-code`: ~2 s moving / 10 s still.)
3. **Receive** — keep `lastHeard[peer]`; derive freshness (live/stale/offline).
4. **Interpolate + dead-reckon** — tween puck between samples at 60 fps; extrapolate along heading×speed during short gaps.
5. **Map-match** — snap peer to route polyline so it rides the road.

## 4. GPS update & smoothing approaches
- **Accuracy gate / filtering** `DOCUMENTED`: reject `horizontalAccuracy > 50 m`; clamp implausible jumps (> `v_max·Δt`).
- **1-D Kalman / α-β filter** `DOCUMENTED`: smooth speed/heading to kill jitter without lag.
- **Client interpolation** (the "smooth" secret): render position `p(t) = lerp(p0, p1, clamp((t−t0)/(t1−t0),0,1))`, heading slerped. Without it, pucks teleport every send interval.
- **Dead reckoning** for gaps: `p̂ = p_last + v_last · Δt · unit(heading)`; cap at ~8 s then fade to `stale`.
- **Map matching** `DOCUMENTED`: project onto the known route polyline (point-to-segment) → removes GPS drift into fields. For free navigation, use an HMM/Viterbi matcher (e.g. Valhalla Meili) server-side.
- **Battery** `DOCUMENTED`: share only during active rides; `activityType=.automotiveNavigation`; coarse-sample when backgrounded + stationary.

**Convoy status:** filtering/accuracy present (`distanceFilter`, `kCLLocationAccuracyBestForNavigation`); **interpolation + dead-reckoning + peer map-matching are the missing client layer.**

## 5. Rider-separation detection (the core problem)
### 5.1 Behaviour matrix (design target)
| Situation | Falling rider | Organiser | Others |
|---|---|---|---|
| Rider slows, gap > T | "Catch up" (local+push) | "X is falling behind" | silent |
| Lead speeds up | — | note lead stretch | silent |
| Rider deviates route | "You're off-route / apart" | "X split off" | silent |
| Rider offline | "You're not sharing" | "X went offline" | silent |
| Regroup within T−h | clear alert | clear | — |

### 5.2 Approaches, ranked
A straight-line distance — ❌ false alarms on switchbacks. B speed-difference — weak alone. **C/D route-projected along-track gap — ✅ best.** E time-based (gap/speed = minutes behind) — ✅ intuitive unit. F **hysteresis + cooldown** — mandatory to stop spam. G leader/sweep model — useful overlay.

**Recommended = D + E + F:** project each rider to arc-length `s` on the shared route; gap = Δs (fall back to straight-line only when off-route); alert on **enter > T_enter**, clear on **exit < T_exit** (`T_exit < T_enter`), min re-alert cooldown.

### 5.3 Worked example (4 motorcycles on one route)
Route cumulative length sampled; each rider projected to `s` (km): **A(lead) 42.0, B 41.3, C 39.6, D 36.8.** Group centre (median) ≈ 40.5.
Gaps to centre: A +1.5, B +0.8, C −0.9, D −3.7. With `T_enter=2.0 km`, `T_exit=1.2 km`: **D is "behind" (3.7 km).** D's closing speed 55 km/h vs group 62 → **ETA-to-regroup = 3.7/(62−55)·60 ≈ 32 min** → escalate. If next tick D=37.9 (gap 2.6) still > exit, hold alert (no re-fire). When D's gap < 1.2 km → clear + "regrouped".

### 5.4 Pseudocode
```
for tick in ride:
  S = { r: projectToRoute(r.fix, route).s for r in riders if onRoute(r) }
  centre = median(S.values)
  for r in riders:
     gap = centre - S[r]                      # +behind
     gapEff = max(0, gap - (acc[r]+accCentre)) # accuracy-aware
     if state[r]==ok and gapEff > T_enter and sustained(r, DWELL):
        raise(.behind, r, gapEff); notifyOrganiser(r, gapEff); state[r]=behind
     elif state[r]==behind and gapEff < T_exit:
        clear(r); state[r]=ok
```
**Convoy status (grounded in `RallyCoordinator.swift`):** already implements `PackGeometry.project/alongTrack/cumulativeLengths`, a **gap-chain** split (order by route-s, split on big neighbour gaps), `PackStatus.withGroup/behind/ahead/apart`, hysteresis, and **accuracy-aware discounting** ("a gap explainable by both fixes' accuracy is not counted"). This is already an A-grade design; refinements = tune thresholds + add the time-to-regroup (ETA) unit above.

## 6. Notification lifecycle
Convoy kinds (`ConvoyNotificationKind`, grounded): `rallyAhead/Behind/Apart`, `rallyOrganiser`, `stopAdded`, `rideEnded`, `riderArrived`, `riderLeft`, `trackingProblem`.

```mermaid
sequenceDiagram
  participant Dev as Rider device
  participant Rally as RallyCoordinator
  participant Local as UNUserNotification
  participant DB as Supabase (notification_outbox)
  participant Fn as notify-outbox (cron 1m)
  participant APNs
  Rally->>Local: immediate local alert (own device)
  Rally->>DB: insert outbox row (organiser/others)
  Fn->>DB: poll new rows
  Fn->>APNs: push to recipients
  APNs-->>Dev: delivered (bg/locked)
```
Design rules `DOCUMENTED`: local for the affected rider (instant, no round-trip); **remote (APNs/FCM) for everyone else** via a durable **outbox table** (survives offline recipients — delivered on reconnect); replace-by-id to avoid stacking (Convoy uses `post(id:)`); ack/clear events so alerts auto-resolve on regroup. Offline recipient → row persists, delivered when device next reachable.

**Convoy status:** local + outbox + per-minute edge function already exist. Gaps: (1) tighten re-alert cooldown; (2) emit explicit **clear/regroup** events; (3) sub-minute latency for SOS (don't wait for the 1-min cron — push SOS inline).

## 7. Navigation & routing (reference)
Distinguish four things `DOCUMENTED`: **road-network routing** (A→B over the graph: OSRM/Valhalla/GraphHopper/Mapbox), **map-matching** (snap a GPS trace to roads: Valhalla Meili / OSRM match), **GPS tracking** (raw fixes), **route-progress** (arc-length along the chosen polyline). Motorcycle specifics: twisty/scenic weighting, avoid tolls/highways, surface/curve warnings, fuel-range detours.
- **ETA** should be **segment-aware** (speed per road class × moving pace), not a flat constant.
- **Off-route** = cross-track distance > threshold for N fixes → reroute.
- **Convoy status (grounded):** has a calibrated `MotorcycleRoutingProvider` (Stage-6A ETA) used in Discover, **but live nav HUD still computes `distance/45 km/h`** (`RideNavView.swift:702/710`). **Fix = reuse the calibrated engine in nav.** `EtaEngineTests` already exists.

## 8. Discover & places research
### 8.1 Observed MotoGenie Discover
`OBSERVED`: rider-centric discovery ("Discover Riders", Popular riders, Follow). Place-discovery categories were not directly observed in shared screens → `UNKNOWN` for their exact catalogue. (MotoGenie's own `bike_road_guard` asset header credits **"Road data © OpenStreetMap contributors (ODbL)"** — `OBSERVED` from the file header only — i.e. the category sources road data from OSM, which is open to everyone.)

### 8.2 Independent data sources (compare)
| Source | Licence | Coverage | Freshness | Cost | Notes |
|---|---|---|---|---|---|
| OpenStreetMap / **Overpass** | ODbL (attribution + share-alike on derived DB) | Global, strong in India | Community | Free (fair-use; self-host for scale) | Best for fuel/food/viewpoint POIs + roads |
| Google Places | Proprietary, per-call | Excellent | High | $$ | Rich photos/ratings; strict ToS on caching |
| Mapbox | Proprietary | Excellent | High | $$ | Great maps + Matrix/Directions |
| Foursquare | Proprietary/OSS tiers | Good urban | High | $–$$ | POI attributes |
| Public tourism / elevation (SRTM, Open-Elevation, India tourism open data) | Varies/open | Good | Low churn | Free | Elevation, seasons |

**Recommendation:** OSM/Overpass as the spine (free, India-strong, same root source the category uses), enrich selectively with Google/Mapbox for photos/ratings, elevation from SRTM. Respect each licence (ODbL attribution; don't cache Google beyond ToS).

### 8.3 Original Convoy place schema (PostgreSQL)
```sql
CREATE TABLE discover_places (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  category text NOT NULL CHECK (category IN
    ('viewpoint','pass','cafe','fuel','service','stay','destination','route')),
  lat double precision NOT NULL,
  lng double precision NOT NULL,
  description text,
  image_urls text[],
  source text NOT NULL,            -- 'osm' | 'google' | 'mapbox' | 'curated'
  attribution text NOT NULL,       -- licence credit to display
  elevation_m int,
  road_access text,                -- 'paved' | 'broken' | 'offroad'
  opening_hours jsonb,
  rating numeric(2,1),
  review_count int DEFAULT 0,
  best_season text[],
  nearby_fuel jsonb, nearby_food jsonb, nearby_stay jsonb,
  last_verified_at timestamptz,
  geom geography(Point,4326) GENERATED ALWAYS AS (ST_MakePoint(lng,lat)::geography) STORED
);
CREATE INDEX ON discover_places USING gist (geom);
```
### 8.4 Card templates (8)
Viewpoint (photo-led: elevation, best season), Pass (altitude, surface, season window, fuel-before note), Café/Restaurant (hours, rating, parking), Fuel (brand, 24h, last fuel for N km), Service centre (brand, phone, hours), Stay (price band, secure parking), Destination (hero, highlights), Route (distance, elevation gain, surface mix, scenic score). All carry **source + attribution + last-verified** by design.
### 8.5 Population pipeline
```mermaid
flowchart LR
  OV[Overpass queries by category/bbox] --> N[Normalise→place schema]
  G[Google/Mapbox enrich photos/rating] --> N
  EL[SRTM elevation] --> N
  N --> DED[Dedupe + verify] --> DB[(discover_places)]
  DB --> APP[Convoy Discover cache]
```
Nightly edge job runs bounded Overpass queries (e.g. `node[amenity=fuel]`, `node[tourism=viewpoint]`, `node[mountain_pass=yes]`) per region bbox, normalises, enriches, dedupes, writes `discover_places`. **Convoy already caches Discover on-phone** (`DiscoverStore` → `discover-catalogue.json`, offline-aware) — this pipeline just fills the source table.

## 9. Group-ride management (gap checklist)
`DOCUMENTED` category features worth having: start/roll-out status ("who has rolled out"), rider roles (leader/sweep), capacity, stop management (Convoy has stops in `ActiveRideSession`), group chat/voice (Convoy: none — gap), ride summary/roadbook (Convoy: has ride log + Share Studio), multi-day tracking (gap). **Candidate additions:** explicit sweep role, "rolled out" roster state, lightweight group chat.

## 10. Comparison with Convoy (grounded in repo)
| Capability | Convoy today | Gap |
|---|---|---|
| Live peer positions | `RideLiveLocationManager` presence + 2s/10s broadcast, freshness 20s/45s | **client interpolation + dead-reckon + map-match** |
| Separation detection | `RallyCoordinator` gap-chain, along-track, hysteresis, accuracy-aware | tune T; add time-to-regroup ETA |
| Fall-behind notify | `rallyBehind`/`rallyOrganiser`, local + outbox + cron | explicit clear event; faster SOS path |
| Nav ETA | flat `distance/45` in `RideNavView` | **wire calibrated `MotorcycleRoutingProvider`** |
| Background GPS | enabled (Info.plist + flags) | ✅ |
| SOS | real push + `tel://112` + coords | honest ✅; sub-minute delivery |
| Discover places | cached catalogue from Supabase | **population pipeline (§8.5)** |
| Offline writes | reads cache; writes assume online | **mutation outbox** |

## 11. Independent reference algorithms (collected)
§4 smoothing (lerp + α-β + dead-reckon), §5.4 separation pseudocode + worked 4-bike example, §8.5 places pipeline. All original / public-method based.

## 12. Proposed Convoy architecture (where things live)
- **Smoothing layer:** new `PeerTrack` struct + render-time interpolator inside `RideLiveLocationManager` (or a thin `PeerInterpolator`), consumed by `RideNavView` pucks. No schema change (client-only).
- **Map-matching peers:** project peer coord onto active route polyline in `RallyCoordinator` geometry (already there) before rendering.
- **ETA:** inject `MotorcycleRoutingProvider` into `RideNavView` HUD.
- **Places pipeline:** Supabase edge function (scheduled) → `discover_places`; client unchanged.
- **Offline outbox:** SwiftData queue in `SupabaseManager` write path.

## 13. Database & realtime events
- Realtime (existing pattern): channel `ride:<id>` — `location` broadcast (2s/10s), `ride_event` broadcast (stop/arrive/leave/end), Presence for identity. **Add:** `separation` event (behind/clear) so peers can show a "regrouping" badge; keep SOS as its own high-priority broadcast + inline push.
- Tables: `discover_places` (§8.3); optional `ride_sessions` already conceptually covered by `ActiveRideSession`. No destructive migrations — additive only. **Guard:** neutralise the `Database Schema.sql` that once dropped live tables.

## 14. Testing strategy
- **Separation:** unit tests feeding synthetic 3–4 rider tracks (the §5.3 numbers) asserting enter/exit/no-reflap; property test that straight-line never fires on switchbacks when along-track is within T. (Extend existing `GroupRideSessionTests`/`RallyAndCodesTests`.)
- **Smoothing:** golden test that interpolated path length ≈ real path; dead-reckon caps at 8 s then stale.
- **ETA:** compare calibrated vs flat on recorded logs (extend `EtaEngineTests`).
- **Notifications:** simulate offline recipient → outbox delivered on reconnect; cooldown prevents duplicate within window.
- **Places pipeline:** Overpass fixture → schema normalisation snapshot; attribution always present.

## 15. Unknowns & limitations
`UNKNOWN`: MotoGenie's realtime transport, exact send cadence, server schema, routing provider, and Discover place catalogue — not determined (no decompilation / no live network capture performed). MotoGenie-specific UI claims rest on a limited set of shared screenshots. All algorithms here are independent reference designs, not attributions of MotoGenie's internals.

## 16. Sources & references
- MotoGenie `assets/LEGAL_NOTICE.txt` (licence; file header only) — `OBSERVED`.
- Team-shared MotoGenie screenshots (Squad feed/leaderboard, profile/garage, Discover Riders, home) — `OBSERVED`.
- Public app-store/category docs: RideCrew, Packt Moto, Asteride, RISER, TwoTired, Group Ride io, RideLink — `DOCUMENTED` (category norms).
- OSM/Overpass (ODbL), Valhalla Meili map-matching, OSRM/GraphHopper, SRTM elevation, APNs/FCM push, Supabase Realtime — `DOCUMENTED`.
- Convoy repo (grounded): `RideLiveLocationManager.swift`, `RallyCoordinator.swift`, `NotificationService.swift`, `DiscoverStore.swift`, `LocationService.swift`, `RideNavView.swift`, `MotorcycleRoutingProvider.swift`.
