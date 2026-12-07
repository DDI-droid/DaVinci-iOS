# DaVinci graphics framework — design

Status: proposal, not started, not committed. v2, written 2026-12-05, superseding
the 2026-11-22 version below section 0 (that version's reasoning is kept — sections
1-4 and 6's rendering choice still hold — but scope grew after a design
conversation on 2026-12-05 and is folded in throughout).

## 0. First principles (new in v2)

- **No artificial time-boxing.** The measure of a decision in this document is
  whether it is the right architecture, never how many hours it costs. Where a
  prototype is called for below (e.g. Rive vs. Skia), that is because the
  decision genuinely cannot be made on paper — it is a technical gate, not a
  hedge against effort.
- **The canvas is a shared co-creation workspace, and that comes first.** The
  user's strokes, sculpts, and typed-nothing voice requests, and the agent's
  generated ink/3D/charts/streamed content are **peers in one scene graph**,
  symmetric from the start — not "the user draws, the agent only displays."
  Section 2's data model already has this property by construction (every
  element has the same base record regardless of who authored it); this
  principle just makes it the reason the model looks that way, not an
  incidental property of it.
- **No patchwork.** Every new capability — live charts, sculpting, streaming
  from a second machine — must be expressible as an instance of the existing
  general mechanisms (an element `type`, a `renderTarget`, a DaVinci
  connection). If a feature seems to need a bespoke pipeline, that is a sign
  the general mechanism is still missing something, not a reason to add a
  one-off.
- **Voice-only applies to talking to the agent, specifically — not to tool
  chrome.** Decided 2026-12-05, refined the same day: there is no keyboard
  and no chat/text input or output anywhere — voice is the only channel to
  the agent. But ordinary tap-driven tool chrome (pick a board, a brush, a
  color, a sculpt mode) stays, copying **Apple Freeform's** bottom toolbar
  pattern as the reference: a Pencil-adjacent bar of icon tools, always
  present, no text. Every adornment (§2) this document proposes — blend-
  shape sliders, a "tap to inspect" affordance, the liquid voice button —
  is this same kind of non-text, tap/gesture chrome, not an exception to
  the voice-only rule.
- **Voice-model R&D is out of scope for this document, deliberately.** The user
  wants to benchmark today's Apple-voices setup against the gap first, and
  will bring a training/architecture effort into scope only if that
  benchmarking finds one. This plan commits to nothing about the voice model
  itself — only to the interface boundary it must meet (§8).
- **Repo naming, settled (2026-12-05), not yet executed.** This clone
  (`DDI-droid/DaVinci`) is **DaVinci iOS** — the client. The orchestrator
  described in §5 is **DaVinci** itself — the bare project name belongs to
  the server side, not to the client. Nothing is renamed or split yet; this
  is the target shape for when that split happens, not a step taken now.
- **"Very very performant" is a number, not an adjective (new 2026-12-05).**
  Confirmed with the user: no artificial ceiling on ambition, but
  performance has to be measured against real targets or "performant" is
  just a vibe. The targets, pinned here so every later phase is checked
  against them rather than against a feeling:
  - **Ink: match ProMotion, not fight it.** iPad Pro/Air ProMotion runs up
    to 120Hz; Apple's own Pencil latency figure (quoted since the 2nd-gen
    Pencil) is **~9ms on supported hardware**, achieved specifically via
    *predictive touch points* — `UITouch`'s `predictedTouches`, rendered
    immediately and reconciled against real samples a frame later — not raw
    throughput alone. §3's renderer must do the same: render the predicted
    point every frame, not just the confirmed one, or native Metal will
    still feel laggier than PencilKit despite doing less work per frame.
    Target: **render at the display's native refresh rate (adaptive up to
    120Hz via `CADisplayLink`'s range API), stroke-to-pixel latency in the
    same ~10-20ms class as first-party apps.**
  - **Sculpting (§6) is the harder version of the same budget.** A voxel
    mesh under a brush is more triangles than an ink polygon; the fast loop
    (brush displacement) must still hit the same per-frame budget as ink —
    if it can't at a given mesh density, that's a real signal to lower the
    density or push remesh frequency down, not a reason to accept dropped
    frames.
  - **Streaming (§9) gets its own, separate budget: glass-to-glass latency,
    not frame rate.** §9 already records the honest claim (LAN should beat
    the public ~50-100ms Moonlight/Sunshine figures, a master→5090 cascade
    hop should be measured once real). Pin the bar explicitly: **sub-50ms
    glass-to-glass on LAN is the target for a streamed element to feel like
    "part of the canvas" rather than "a video call embedded in it."**
    Measured at §11 phase 9, not assumed before then.
  - **The agent's own writes (ink/3D/chart mutations via §10) ride the same
    native path as the user's** — there is no separate, slower "agent
    render" tier. A dream-like co-creation canvas means the agent's stroke
    appears exactly as fast as the user's own.

## 1. Where we actually are today

`ios/Sources/CanvasViewController.swift` is a `WKWebView` wrapper. All
drawing happens in `static/board.js` on two stacked `<canvas>` 2D contexts
(`inkCtx`, `liveCtx`) — plain Canvas2D, no WebGL, no Metal. `claude-layer.js`,
`inksync.js`, `viewer.js`, `snapshot.js` are separate ad-hoc systems bolted
next to it: ink strokes, Claude's drawn overlay, and media each have their
own code path and their own idea of "an element." There is no shared scene
graph, no spatial index, and 3D/host-streamed content doesn't exist at all.
This is exactly the "messy, bolted on top" state you want to leave behind.

The fix isn't a patch to `board.js`. It's one scene graph, rendered by one
native engine, that every content type — ink, image, video, 3D (viewed *and*
sculpted), streamed, live data — is a peer element in, served through one
DaVinci connection regardless of how many workstations sit behind it.

## 1a. A check against premium note apps (GoodNotes, Notability, Concepts, Noteshelf)

Quick research pass to see whether any of these have real technical substance
behind the marketing, and whether anything is worth folding in. Most are
closed-source with App-Store-level claims only — flagged below where that's
the case.

- **GoodNotes** is the one with confirmed real engineering behind it: a
  shared Swift rendering core compiled to WebAssembly for web/Windows, with
  **native Metal on iOS** and WebGL on web, targeting 60fps ink — independent
  validation that native Metal is the right direction, not an unusual one.
  Their "Whiteboard" mode (added Sept 2025) is a real shipping precedent for
  "infinite canvas, but with a content ceiling" (ink/images/shapes all count
  against one limit) — worth keeping in mind for section 2's spatial index:
  the index needs to scale, but the product can still choose to cap total
  element count rather than promise unbounded growth. Their live shape
  recognition (draw a rough shape, it snaps to a clean one, shapes can
  connect into diagrams) is a plausible future peer element type, but
  incremental — not something that changes the architecture.
- **Notability**'s Audio Notes is genuinely worth adopting: it timestamps
  every stroke/word against a synced audio recording, and tapping a word or
  stroke in playback jumps the recording to that moment. This maps directly
  onto the element model already proposed here (and onto `snapshot.js`'s
  existing timeline concept) — an audio element plus per-stroke timestamps
  is a natural extension, not new rendering work. Now doubly relevant given
  the full-duplex-voice direction in §8: the same timestamp alignment is what
  a future voice transcript would hang off of.
- **Concepts** (TopHatch) validates the vector/perfect-freehand choice from
  the other direction: it keeps every stroke editable/scalable forever
  rather than rasterizing, and ships a genuine infinite canvas with layers.
  Its reported ~30k-stroke ceiling before things degrade is a concrete,
  real-world data point for how hard the spatial-index/scene-graph scaling
  problem actually gets — a useful cautionary number, not a target to beat
  blindly.
- **Nomad Sculpt** ([App Store](https://apps.apple.com/app/id1519508653)) is
  the precedent that matters most now that §6 below commits to real
  sculpting, not just viewing: a shipping iPadOS 16+ app that does real-time
  3D authoring on exactly this hardware class. Its own release notes describe
  the shape it actually ships — primarily polygon brush sculpting, with a
  secondary voxel-remesh pass used periodically (not every frame) to
  re-tessellate the mesh to a uniform density, and its December 2025 release
  specifically tunes "a relax pass for voxels." That two-part shape — a fast
  always-on brush/displacement loop, plus an occasional background remesh for
  topology health — is the validated precedent §6 copies, rather than
  inventing a sculpting engine from first principles.
- **Noteshelf**: nothing structurally distinct from the above; skip.

Net effect on the design above: no architectural changes to §2-4, but three
additions worth making when the relevant phase arrives — (1) per-stroke/
element timestamps wired to an optional audio/voice element, (2) a documented
element-count ceiling for the spatial index to be tested against, informed by
Concepts' reported ~30k-stroke degradation point, and (3) the brush+periodic-
remesh shape for real 3D sculpting (§6), validated by Nomad rather than
assumed.

## 2. The core data model: one scene graph, pluggable element types

Every serious prior-art system (Apple's own **PaperKit**, which is what
Freeform/Notes/Preview markup actually run on — [WWDC26 session
372](https://developer.apple.com/videos/play/wwdc2026/372); tldraw; Excalidraw)
converges on the same shape, so this isn't a risky choice:

- One base record: position, size/transform, rotation, a stable id, z-order,
  a capability mask (can it be moved/resized/rotated/deleted/edited), an
  **author** (user or agent — recorded, never gated; see §0's co-creation
  principle), and an opaque `props` payload.
- A `type` string selects a renderer and a props schema. Adding a new element
  kind (ink, image, video, 3D-viewed, 3D-sculpted, streamed-remote, chart)
  means registering a new type, not touching a switch statement buried in
  the engine. §6's sculpting and §7's charts are both just new `type`s under
  this same rule — that is the whole point of building it this way.
- Z-order uses a **fractional index** (tldraw's approach), not an integer, so
  inserting/reordering never requires renumbering siblings.
- Heavy payloads (image bytes, video, a streamed session handle, a sculpt
  mesh's voxel buffer) are never inlined in the element — the element holds a
  reference (file id, URL, session id). Excalidraw does exactly this
  (`fileId` → separate `files` map); it's the right precedent for a streamed
  or sculpted element too, since their props are a handle, not pixels or
  geometry.
- Hit-testing/selection at scale uses a spatial index over element bounds —
  tldraw wraps **RBush** (R-tree) for this and reports it turned O(n) scans
  into O(log n) queries. Worth doing from day one rather than retrofitting.

PaperKit also has a useful idea worth lifting directly: **adornments** —
canvas-anchored UI chrome (buttons, handles) that are rendered with the
canvas but explicitly excluded from the persisted/exported content. That's
the right home for things like a "tap to inspect" affordance on a 3D
element, a blend-shape slider (§6), and it's also the natural home for the
single liquid voice button: one adornment, not a separate UI layer bolted
beside the canvas.

## 3. Ink: natural "paperish" strokes

Use the **perfect-freehand** algorithm
([github.com/steveruizok/perfect-freehand](https://github.com/steveruizok/perfect-freehand)),
which is already the engine behind tldraw's and Excalidraw's pencil tools:

1. Raw `[x, y, pressure]` samples from the Pencil → `getStrokePoints` resamples/
   smooths them into a centerline.
2. The centerline is offset left/right by a pressure-, size- and
   `thinning`-derived radius → two outline rails.
3. The outline is filled as one polygon, with the rendering pass drawing
   smooth quadratic Béziers through the *midpoints* of consecutive outline
   points — that midpoint-Bézier step is specifically what gives the soft
   ink look rather than a faceted polygon.

Feed it real Pencil pressure (`UITouch.force`/altitude/azimuth), not
`simulatePressure`. Render the resulting polygon with the native engine
(below), not Canvas2D — this is cheap triangulated-polygon fill and is a
good first real workload for the new renderer.

Apple's own `PKStroke`/`PKStrokePath` model (a cubic B-spline over sampled
points with pressure/altitude/azimuth per point) is worth matching the
*shape* of, even if we don't adopt PencilKit itself — it keeps the raw
geometry available for custom rendering, which is the documented workaround
apps use to get non-default ink styles.

**Pencil Pro hardware, used in full — confirmed 2026-12-05.** Beyond
pressure/tilt, Pencil Pro adds three inputs this app should treat as first-
class, not skipped:

- **Squeeze** (`UIPencilInteraction`'s squeeze gesture) opens the tool
  picker — the Freeform-style bottom toolbar (§0) gets a squeeze shortcut
  on top of its tap target, not a replacement for it.
- **Barrel roll** (reported via `UITouch.rollAngle`/azimuth on supported
  Pencils) drives brush angle/orientation live while drawing — calligraphy-
  style nibs and the sculpt brushes (§6) both read this the same way ink's
  outline-rail generation (§3 step 2) already reads pressure and tilt; it's
  another per-sample input into the same stroke pipeline, not a separate
  system.
- **Haptics** (`CoreHaptics`/`UIPencilInteraction`'s haptic feedback on
  supported Pencil+iPad pairs) confirm tool/mode switches, and — once §6's
  sculpt brush exists — a subtle haptic on brush-mesh contact is the same
  kind of tactile confirmation, worth prototyping there rather than
  designing blind now.

These are additive to §3's existing pressure/altitude/azimuth pipeline and
to §0's adornment-based toolbar — no new engine, no new element type, just
more per-sample input and one more adornment-triggered affordance.

## 4. The rendering engine itself

This is the one real open architectural question, and the one with the most
long-term leverage. Three candidates, in recommended evaluation order:

**A. Rive Renderer** (MIT, Metal/Vulkan/D3D/GL backends,
[rive.app/renderer](https://rive.app/blog/rive-renderer-now-open-source-and-available-on-all-platforms)).
Explicitly built to draw vector, raster, *and* 3D through one abstraction —
the closest existing match to "one engine, every content type as a peer."
Notably it used to sit on top of Skia/HTML Canvas and was later rebuilt as
its own renderer for performance — i.e. there's a real precedent for
starting cheap and graduating. Recommend prototyping ink rendering on this
first.

**B. Skia (Metal backend, via Graphite) + a 3D layer composited as a texture.**
Mature, battle-tested (Chrome, Flutter), has a real Swift embedding path
(`cskia`, ships prebuilt Metal-enabled XCFrameworks; or Swift/C++ interop
directly). But Skia alone is strictly 2D — a 3D element (RealityKit scene,
see below) would be rendered to an offscreen texture and composited in as
an image, which is a perfectly normal pattern (it's how video frames get
into Skia too, via `SkImage::MakeFromTexture` over a `CVPixelBuffer`-backed
`MTLTexture`) but means 3D content never gets true depth-correct compositing
with 2D ink drawn "in front of" or "behind" it — it's always a flat layer.

**C. Hand-rolled Metal scene graph.** Full control, most work, no
third-party dependency risk. Only worth it if A and B both fail on a real
workload.

Recommendation: build real ink + image on **A** (Rive) before committing,
because it's the only option that doesn't need a texture-compositing seam
between 2D and 3D content — and §6 now adds a sculpting workload (real-time
mesh displacement) that is a second, harder real test of the same choice.
This is a decision that must be settled by building, not reasoned about on
paper; that is not time-boxing, it is the nature of the question.

For **interactive 3D specifically**: load it as **USDZ** (Apple's own
preferred interchange format) via **RealityKit**, not SceneKit (Apple is
actively moving developers off SceneKit — there's a WWDC25 migration
session for it). `RealityView` is an ordinary SwiftUI view, so "a 3D object
as one element among many" is already a supported composition pattern, not
a fight against the framework. Whichever rendering engine wins in the
Rive/Skia decision, a RealityKit-rendered 3D element composites in as a
texture the same way a streamed-host element does (§5/§9) — which is a
nice property, because it means the engine only needs one "externally
rendered texture" element type, not a separate one for 3D vs. streaming.
RealityKit also natively supports **blend shapes and skeletal animation** on
loaded models — directly relevant to §6's "blend-shape skinning" ask: that
is additive to this plan, not a new engine.

## 5. The DaVinci Cluster: a star of identical nodes, one master, one iPad connection

**New in v2, revised a second time on 2026-12-05 — and explicitly deferred.**
The first pass of this section split the world into "DaVinci" (one
orchestrator) versus "backends" (dumb workers) — two different kinds of
software. The user corrected this twice over:

1. **DaVinci is the same software on every workstation.** You install
   DaVinci on a workstation the same way regardless of what role it ends up
   playing. Role is configuration, not a different binary.
2. **The network these nodes form has its own name: a DaVinci Cluster.**
   This is real, dedicated orchestration software — built with the
   seriousness of something like Herder, not a thin link bolted on the
   side. **It is built after the graphics framework (§1-4, §6-7, §9-10)
   ships, not alongside it.** Nothing in the near-term phase list (§11)
   depends on the cluster existing; §11's phases assume DaVinci is a single
   node (today's laptop) throughout, exactly as it is today. This section
   documents the target shape so later phasing (§11's final steps) has
   somewhere to go — it is not itself scheduled yet.

**The topology, once built, is a star.** Every workstation that opts in
runs its own DaVinci node (this laptop, the Tailscale-reachable RTX 5090
workspace, future machines — with CPU or GPU rendering depending on what
that workstation actually has). These nodes connect to each other, and
exactly one of them is **master** (the user's own word: also **root**) at
any time. A board is connected to exactly one master — never to more than
one — and there is no case here for more than one master in one star; a
second master *within the same star* is not a use case this needs to
support.

- **The iPad can be linked to more than one DaVinci Cluster — clarified
  2026-12-05.** "One connection, not four" (§5's original framing) is about
  any single board/session, not a lifetime limit on how many clusters the
  client knows about. Concretely: you can have a laptop-only cluster and a
  separate laptop+5090 cluster, and work different boards in each. What
  stays fixed, confirmed explicitly by the user: **a board belongs to
  exactly one cluster, and a cluster's master never sees another cluster's
  boards** — no cross-cluster board registry, no cross-cluster board
  access. At any moment, working on a given board still means exactly one
  active connection — to that board's own cluster's master — never two
  clusters serving one board, and never one connection spanning clusters.
  Switching which board you're on can mean switching which cluster you're
  talking to; that's a deliberate reconnect, same as switching master
  within one cluster already was.

- **"Distribute different graphs to different nodes" is already the board
  model, not a new mechanism.** A board *is* a scene graph (§2). The
  cluster's headline capability — ask DaVinci to spread different boards
  across different nodes, with the master splitting the burden across its
  cluster — is exactly the `board_id → node` registry entry this section
  already needs for any other reason (serving one board's rendering/compute
  from whichever machine is best suited). No separate "job distribution"
  system is required on top of the board/scene-graph model; distributing
  graphs *is* assigning boards to nodes.
- **The iPad's one connection is to the master node, specifically.** This is
  a real simplification: only the master needs to be reachable the way
  today's single laptop server already is (the Cloudflare quick tunnel).
  Any other node only ever needs to reach the master — which Tailscale
  already does for the 5090 today — so non-master nodes never need their
  own public exposure at all.
- **The master is the source of truth.** Every board's registry entry and
  persisted state lives at the master. Another node can serve a board's
  rendering/compute for a session, but the real saved copy is the master's.
  Wipe a non-master node's disk and the board survives; wipe the master's
  disk and it doesn't — the tradeoff the user already named as correct
  ("if the one machine... gets wiped, then yes, your board gets wiped").
- **One board, one node, at a time.** Reassigning a board to a different
  node (e.g. moving a training-viz board from the laptop to the 5090) is a
  deliberate change in the master's registry — never simultaneous
  multi-node serving of the same board, and never a single element sharded
  across machines (that is a distinct, much harder problem — GPU-cluster
  rendering — out of scope unless a real need appears).
- **Every node — master or not — runs its own Claude Code instance,
  directly reachable.** You can hand any node's own Claude bash commands or
  requests straight up; it is not funneled exclusively through one master
  agent. In practice the master's Claude is the natural one to talk to for
  anything cross-board, because it owns the registry (the bullet above) —
  but talking to another node's own Claude directly, for something local to
  that machine, is just as legitimate, not a workaround.
- **This is still the SFU shape underneath.** The master plays the role of
  a **WebRTC SFU** (Selective Forwarding Unit): the iPad holds one
  connection to it; it decides which node's stream the iPad receives
  ([Cloudflare's SFU architecture](https://developers.cloudflare.com/realtime/sfu/concepts/architecture/);
  [LiveKit's SFU concepts](https://docs.livekit.io/concepts/livekit-sfu/);
  [SFU explained](https://bloggeek.me/webrtcglossary/sfu/)). When the master
  and another node are physically far apart (master on the laptop, a node
  the 5090 over Tailscale), that is ordinary **SFU cascading** — a
  documented pattern for exactly this case
  ([Stream's architecture notes](https://getstream.io/video/docs/api/architecture-and-benchmark.md)).
- **A node's own internals are its own business.** If a node wants to
  dispatch onto its own cluster (the mimo GB10 case, or "train a model on a
  cluster of workstations"), the master only ever sees "this board's node is
  X"; X can fan out internally however it likes. The master's protocol
  stays fixed-shape no matter how exotic a node becomes later.
- **Promoting/demoting the master is a first-class operation, not an edge
  case.** Because the master owns the canonical data, moving mastership to a
  different workstation later (e.g. off this laptop onto a dedicated
  always-on box, if that's ever wanted) has exactly one correct shape:
  replicate the current master's registry and board data to the new node,
  cut the iPad's connection over to it, then demote the old master to an
  ordinary node. This needs building, but there's no real design choice
  buried in it — every master handoff has this shape.
- **Open question: what a node does while the master is unreachable.** An
  ordinary laptop sleeps overnight; another node (the 5090) might be
  mid-way through a long job (a training run) when that happens. The job
  itself is unaffected either way — the open question is only whether the
  *board* (the live visualization of it) queues/buffers its updates so the
  master catches up automatically once it wakes, or whether the board just
  shows nothing until then. Worth a real decision once the cluster is
  actually being built, not before.
- **Auth, resolved by the topology.** A node joining the star needs a
  credential from the master — the existing `?k=` link flow generalizes
  cleanly into the master issuing a per-node join credential when a node is
  added, rather than one secret shared by everything. The star shape makes
  this the obviously-fitting answer, not a close call.
- **What the master actually runs, concretely, today.** This generalizes
  (does not replace) the existing `supervisor.py` / `server.py` / Cloudflare
  tunnel shape from `HANDOFF.md`: the process that today *is* "the server"
  becomes the first DaVinci node, and it is master by default because it is
  the only node that exists yet. The existing `/davinci:connect` and
  `/davinci:link` flow is unchanged from the iPad's point of view by
  construction — it already only ever talks to one node; that node simply
  gets a name (master) once a second node can exist.
- **Repo shape this implies** (not executed — see §0): the same DaVinci
  codebase runs on every node regardless of role, which if anything makes
  the eventual split cleaner — one `DaVinci` repo (the node/cluster
  software, master or not), one `DaVinci iOS` repo (the client), rather than
  a third kind of "orchestrator-only" code to maintain.

## 6. 3D: from viewing to full co-creation authoring

**Expanded in v2.** The 2026-11-22 version scoped 3D as *viewing*
agent-authored USDZ content. The user was explicit: that's a floor, not the
ceiling — the Pencil itself should be able to sculpt and model real 3D
geometry on the iPad, with blend-shape/skeletal controls on top, and the
agent should be able to co-author the same mesh, not a separate one.

**The validated shape (Nomad Sculpt, §1a):** two loops, not one.

1. **The fast loop: brush-based mesh displacement.** Every Pencil stroke
   displaces the mesh under the brush along its surface normal (sculpting's
   universal primitive — push/pull/smooth/pinch brushes are all variations
   of this). This has to run every frame, so it is the same kind of
   "cheap, triangulated-polygon" workload §3 already puts on the chosen
   native renderer (§4) — sculpting is not a separate engine, it's ink's
   sibling workload on the same renderer, operating on a 3D mesh instead of
   a 2D polygon.
2. **The slow loop: periodic voxel remesh.** Repeated brushing thins and
   tears a fixed-topology mesh (triangles stretch, density becomes uneven
   near heavily-sculpted regions). Nomad's validated fix is a voxel-based
   remesh pass run periodically — not every frame — that rebuilds a
   uniform-density mesh from the current surface. This runs on whatever
   node is serving the board (§5 — today, that's simply the laptop; a real
   choice of node only exists once the DaVinci Cluster is built): cheap
   enough to run locally on most workstations, but it is exactly the kind
   of bounded, triggerable job that model already has to support for
   anything else heavy.

**Co-creation, concretely:** because the sculpt element lives in the same
scene graph as everything else (§2), the agent can modify the same mesh
programmatically — generate a base form, nudge geometry in response to a
spoken instruction, or run the voxel-remesh job on request — while the user
sculpts, with both writes landing on the one shared element. There is no
"agent's 3D" and "user's 3D"; there is one mesh, one `author` field per edit
for provenance, same as ink.

**Blend shapes and skinning** ("I should be able to have blend skimming"):
once a mesh exists — sculpted, agent-authored, or both — it can carry named
blend-shape channels and a skeleton. RealityKit already supports loading and
driving both (§4), so exposing per-channel sliders is an **adornment** (§2):
a small UI chrome layer anchored to the element, excluded from export,
driving the same RealityKit model that a viewed (non-sculpted) 3D element
already uses. This is additive to §4's existing RealityKit plan, not a new
engine or a new element type.

**For purely viewed (not sculpted) 3D**, §4's original plan stands unchanged:
USDZ via RealityKit, composited as a texture like a streamed element.

## 7. Live/telemetry data: not a new pipeline

**New in v2, and deliberately not a new subsystem** — per the user's
explicit instruction not to patchwork a special case for "loss curves, GPU
stats." Every live-data need resolves into one of exactly the two general
mechanisms this document already has:

1. **A native, data-driven element** (a `type: "chart"`, or a gauge, or any
   future structured-data view) whose `props` hold a small time-series
   buffer. It is fed the same way anything else on a board is fed — a
   generic per-board data channel (the same channel class that already
   carries ink deltas and board-state sync) — with any process able to push
   `{element_id, series, value, t}` tuples down it: a local script, a
   training run on a §5 node, a benchmark on CyberGym. The chart renders
   natively and cheaply; there is nothing here that needs streaming.
2. **A streamed-texture element** (§5/§9, already specified) for anything
   that is *already rendered* somewhere and isn't worth re-implementing
   natively — a live TensorBoard page, a dashboard someone already has
   running, literally anything on a node's screen. This is pixels, same
   as the host-streaming case already planned.

Nothing new is designed here: §2's element-type registration plus §5's
per-board data channel plus the existing streamed-texture path already cover
every version of "I want to see live numbers from something running
elsewhere." A third, bespoke "metrics" pipeline would be exactly the
patchwork this document is written to avoid.

## 8. Voice: interface boundary only (deliberately deferred)

Per the 2026-12-05 conversation: training or architecting a real-time
duplex voice model is explicitly **not** part of this plan right now. The
user wants to benchmark today's Apple-voices setup against the gap first,
and bring a dedicated effort into scope only if that finds one — tracked
separately in `docs/voice-model-research.md`, not here.

The one thing this plan does commit to: whatever the voice path ends up
being, it plugs into DaVinci (§5) as just another full-duplex, low-latency
channel alongside board-state sync and render streams — not a separate app,
not a separate connection from the iPad's point of view. No model,
architecture, or training approach is specified in this document.

## 9. Render-location routing: an API, not an algorithm

Per your explicit instruction: the engine does not decide where an element
renders. Every element is created with a `renderTarget`, chosen by whoever
is authoring it (you, or the agent writing to the library):

```
renderTarget: .native            // Metal, on-device
            | .streamed(nodeID)  // encoded on a DaVinci node (§5), decoded on iPad
            | .auto              // library picks, using size/cost hints the author gives it
```

`.auto` is allowed to exist — but it's a convenience the author opts into
per element, not a routing layer the engine imposes on everyone. `nodeID`
names one of possibly several workstations in the DaVinci Cluster (§5) —
today, before that exists, it's always this laptop.

**The streamed path**, grounded in the protocol research:

- **Transport:** WebRTC. Not Moonlight/Sunshine's custom UDP protocol (built
  for a dedicated low-latency client/server pair, no iOS SDK) and not
  Parsec's BUD (proprietary, no SDK at all). WebRTC is the one path with a
  usable iOS story today: **Stasel/WebRTC**
  ([github.com/stasel/WebRTC](https://github.com/stasel/WebRTC)) ships a
  prebuilt xcframework (Google's official `GoogleWebRTC` pod is
  deprecated), installable via SPM, giving video receive + a data channel
  in one framework. The master node (§5) is the SFU this terminates
  against — the iPad's Stasel/WebRTC connection is to the master, never
  directly to another node.
- **Reference architecture:** closer to **CloudRetro**
  ([github.com/giongto35/cloud-game](https://github.com/giongto35/cloud-game))
  than to Unreal's Pixel Streaming for any single node's capture/encode
  shape — "one process captures, encodes, and streams" is the right size per
  node — with the master's SFU/cascading role (§5) as the layer that then
  lets several such nodes share one iPad-facing identity, which neither
  CloudRetro nor Unreal's stack needed to solve on their own.
- **Encode/decode:** hardware H264 via `VideoToolbox` on both ends (a
  node's own availability varies; the iPad side is confirmed
  hardware-accelerated — libWebRTC's own iOS H264 decoder wraps
  `VTDecompressionSession` directly). Stick to H264 for now; HEVC-in-WebRTC
  on iOS is thin/unclear even as of iOS 18.
- **Compositing:** the received video frame is decoded straight into a
  `CVPixelBuffer`-backed `MTLTexture` and composited into the scene exactly
  like any other texture-backed element (ink layer in front of it, pinch-
  zoom affects it like anything else) — this is what makes "stream a whole
  game, or a live dashboard, or a remote 3D render" not a separate full-screen
  mode. It's just an element whose pixels happen to arrive over the network
  instead of being drawn locally. No lightbox, no modal.
- **Latency expectations, honestly:** Parsec explicitly found that neither
  raw UDP nor stock WebRTC alone gives game-grade latency without custom
  congestion control; Sunshine/Moonlight anecdotally land near ~50-100ms
  glass-to-glass depending on config. WebRTC-over-LAN (the common case here)
  should do meaningfully better than those public numbers, which are mostly
  measured over the internet — a master-to-5090-over-Tailscale hop (§5
  cascading, once the cluster exists) is the one path likely to resemble
  the public numbers more than the LAN ones, and should be measured for
  real once built, not assumed.

## 10. The agent-facing library (the layer Claude writes to)

The current event vocabulary (`draw`, `draw_remove`, `draw_move`,
`draw_clear`, `card_data`, `ink`) already treats canvas content as
discrete, addressable things — that shape doesn't need to be thrown away,
it needs to grow into the full element model above. Concretely, the library
surface becomes verbs over the same scene graph the engine owns:

```
canvas.addInk(points, style)
canvas.addImage(source, frame)
canvas.addVideo(source, frame)
canvas.add3D(usdzSource, frame, renderTarget: .native)
canvas.addSculpt(frame, baseMesh?)                       // §6: brush+remesh element
canvas.setBlendShape(id, channel, value)                 // §6: adornment-driven
canvas.addChart(frame, series)                           // §7: native data-driven element
canvas.pushData(elementId, series, value, t)             // §7: generic per-board data channel
canvas.addStream(nodeID, frame, renderTarget: .streamed(nodeID))  // §5/§9
canvas.move(id, frame)
canvas.remove(id)
```

Every one of these creates/mutates one element in the shared graph. There
is no special-cased "embed" vs. "drawing" vs. "video" vs. "metrics" pipeline
underneath — only different `type`s and `renderTarget`s on the same record,
which is the whole point of doing this as one system instead of layering
features on top of each other again.

## 11. Phasing

Not a schedule — a dependency order, so each piece is validated by the one
before it rather than guessed at. No step here is "skip because it's slow";
a step is skipped only if a later one makes it unnecessary.

**Part A: the graphics framework.** Single node throughout — DaVinci is
simply this laptop, exactly as it is today. None of these phases depend on
the DaVinci Cluster (§5) existing; it doesn't, yet, on purpose (§5).

**Reordering reverted, 2026-12-05 (same day).** The streamed element was
briefly moved first on pure risk-reduction grounds ("prove the hardest
unknown before investing elsewhere"). That's a real engineering
consideration, but it is not the same question as "what is the
framework's foundation" — the user caught this directly: streaming is a
leaf element type that *plugs into* the framework later (§9); it builds no
scene graph, no element model, no native rendering engine, and it is
remote-rendered video, the literal opposite of "native graphics
experience." The actual foundation — the scene graph and the native Metal
rendering engine ink is the first real workload for (§2-§4) — is restored
as phase 1 below. §12's streaming spike remains fully valid and worth
doing, but explicitly as a parallel, non-blocking experiment (it still
needs no scene graph to run standalone, per §12) — not the first stone.

1. **Scene graph + native ink** — **in progress, started 2026-12-05.**
   Replace `board.js`'s Canvas2D ink layer with a native Metal view
   (`MTKView`) rendering perfect-freehand polygons from the new element
   model. Everything else (claude-layer, viewer, snapshot, the web shell
   for menus/voice button) keeps working against the web client meanwhile
   — this phase only touches drawing. Built so far, in `ios/Sources/
   Graphics/` (not yet replacing `inkCtx` — reachable standalone via Canvas
   ▸ Native Ink (Test), ⌘⇧M, over the real page, per this phase's own
   "prove standalone first" pattern):
   - `SceneGraph.swift` — §2's base element record + author field, as a
     Swift enum-per-type (`ElementProps`) rather than a runtime registry,
     while there is exactly one real type.
   - `StrokeOutline.swift` — runs the *exact* vendored
     `perfect-freehand.mjs` through JavaScriptCore rather than a hand-port,
     so the native stroke shape is guaranteed identical to the web
     client's rather than risking an invisible transcription bug in a
     dense, minified, pressure/taper/cap-heavy routine with no device here
     to test it against.
   - `StrokeTessellator.swift` — the Metal-side equivalent of board.js's
     `outlinePath`: the same midpoint-quadratic-Bézier smoothing, flattened
     and fan-triangulated.
   - `InkRenderer.metal` / `InkMetalView.swift` — the pipeline and the
     `MTKView` itself; real `UITouch.force` pressure, coalesced-touch
     sampling, immediate redraw on each input batch (§0's latency budget).
   - **Not yet done:** syncing board.js's camera (pan/zoom) into this
     view's `cameraTransform` so native ink stays locked to the web
     content while panning/zooming; porting palette.js's real colors;
     actually replacing `inkCtx` (this view is additive and hidden by
     default so far, not a swap); Pencil Pro barrel-roll/squeeze wiring
     (deferred until there's a brush/toolbar for them to drive, per §3).
   - **Not yet verified at all:** none of this has been built on a real
     device — there's no local Xcode toolchain (Windows laptop); it needs
     a CI build (`build-ipa`) and an actual iPad to confirm it even
     compiles, let alone renders correctly.
2. **Image/video as scene-graph elements**, same engine, replacing
   `viewer.js`'s separate media stage. No full-screen mode — confirms the
   pinch-zoom-only requirement end to end before anything harder gets
   added.
3. **Rive-vs-Skia decision** (§4), built with a real ink+image workload, not
   guessed at on paper.
4. **3D viewing**: USDZ via RealityKit, composited as a texture-backed
   element (§4), agent-authored content only.
5. **3D authoring**: the sculpt element (§6) — brush displacement every
   frame, periodic voxel remesh as a local job — then blend-shape/
   skeletal adornments on top, reusing RealityKit's native support.
6. **Live/telemetry elements** (§7): the native chart type, and the generic
   per-board data channel any local process can push numbers down.
7. **The single-node agent-facing library** (§10) exposed once native
   rendering, media, sculpting, charts, and the streamed element all share
   one engine — every verb in §10 is a real, working call against the one
   node that exists, not a promise.

**Running in parallel, not blocking any of the above: the streaming spike
(§12).** It's a framework primitive (§9) that plugs in later and needs no
scene graph to prove itself standalone — it can be picked up before,
after, or alongside phases 1-7 above without changing any of their order.

Only after Part A lands does "how Claude itself draws, sculpts, and charts"
become answerable in full on a single machine — by then it's just another
author calling the same library, which was the point of building it this
way.

**Part B: the DaVinci Cluster** (§5) — its own later initiative, begun only
once Part A has shipped, not interleaved with it:

8. **The existing node, formalized as master-of-one.** Today's laptop
   server re-expressed behind the `board_id → node` registry and
   SFU-shaped connection from §5, with a registry of exactly one entry
   (itself), proving the iPad-facing protocol is unchanged before any
   second node exists.
9. **A second node, for real**: the 5090 workspace, wired in through the
   same registry/SFU path — the first real test of cascading (§5, §9) and
   of a board being reassigned to a different node. The open question in
   §5 (what a node does while the master is unreachable) gets decided here,
   against a real second node, not on paper.
10. **The multi-node agent-facing library**: §10's verbs gain a real
    `nodeID`/cluster dimension once a second node exists to route to.
11. **Voice full-duplex integration** (§8) — revisited, not designed here,
    only once the user's own benchmarking of the current setup finds a
    real gap to close.

## 12. Spike 1 plan: streaming, written down so it stays anchored to §1-11

**Added 2026-12-05, before any code is written.** The user's explicit concern:
building one piece without the whole picture in view is exactly how mistakes
creep in. This section exists so Spike 1 can be picked up, resumed, or
handed off without re-deriving why it's shaped this way.

**What this spike is, in one sentence:** prove that this laptop can capture
its own screen (a real running game), hardware-encode it, send it over
WebRTC to the iPad, decode and display it there, and take touch input back
into the game — fast enough to actually play — as one isolated experiment
that needs no scene graph, no ink, and nothing else from Part A to exist
first. **Not first, and not the framework's foundation** (corrected
2026-12-05, same day it was briefly reordered that way) — the scene graph
+ native ink (§11 phase 1) is the actual foundation every other element
type, including this one, composes into. This spike runs in parallel
alongside Part A whenever picked up, not before it.

**Exactly where this sits in the whole design — what it is and isn't:**

- It is **one framework primitive** (§9's `renderTarget: .streamed(nodeID)`
  element), built and proven in isolation, the same way §4 insists
  Rive-vs-Skia be settled by building rather than reasoned about on paper.
  It is not "building the app early" — it produces no scene graph, no ink,
  no agent library call. Those still start at Part A phase 2 onward,
  unchanged.
- It **extends §9, it does not re-decide anything above it.** §9 already
  specifies the transport (WebRTC), the iOS receive side (Stasel/WebRTC),
  the encode codec (H264 via VideoToolbox/hardware), and the compositing
  target (`CVPixelBuffer`-backed `MTLTexture`, no lightbox). None of that is
  open again here. What §9 never specified, and this spike exists to settle:
  1. **The host (Windows) side's capture + hardware-encode + WebRTC-send
     implementation** — §9 only ever specified the iOS *receive* side.
  2. **A round-trip input channel** (iPad touch/gesture → laptop → injected
     into the game) — needed for "playable," never specified anywhere yet.
- It **does not touch §5 (the Cluster).** Streaming from *this* laptop to
  the iPad needs no master/node registry, no SFU cascading — there's only
  one node today, so it's streaming to self. The Cluster becomes relevant
  only once a *second* machine needs to be the stream's source (Part B
  phase 10, the 5090) — that is a later, separate step, not this one.
- It **is measured against §0's already-agreed number**, not a vibe:
  sub-50ms glass-to-glass on LAN, with a real game, is pass/fail here.
- **The only decision still open is implementation shape for #1 above** —
  what language/process the host-side capture+encode+WebRTC-send code runs
  in. That is scoped to this spike alone; it doesn't reopen anything in
  §1-11. Candidates to pick from: (a) a separate native helper process
  (C++/C#) that the existing Python `supervisor.py`/`server.py` launches and
  controls over local IPC, keeping the fast hardware path out of Python
  entirely; (b) staying in Python throughout (e.g. `aiortc` for the WebRTC
  peer), simpler but with thinner hardware-encode support; (c) proving
  capture+hardware-encode alone first (e.g. an FFmpeg subprocess writing to
  a local file, no WebRTC yet), deciding the WebRTC/language question only
  once that half is confirmed working.
