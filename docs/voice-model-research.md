# Open voice models for DaVinci — research, 2026-11-25

Question: is there an open-weights speech model that converses full-duplex,
reasons, and calls tools — self-hostable on the workstation's RTX 5090 (32 GB)?
Video doesn't matter. Benchmarks are the authors' own unless marked
independent (Artificial Analysis = AA, or another lab).

## Short answer

No open model does duplex + real reasoning + tool calls + good conversation
in one. The systems that do (OpenAI GPT-Live, Thinking Machines'
interaction model, StepAudio 3, Qwen3.5-Omni Realtime) are all closed, and
all of them pair a fast talker with a separate background thinker.

That is the architecture DaVinci already has (voice talker + Claude main
agent). So the plan is: an open duplex model as the talker on the 5090,
handing heavy work to Claude asynchronously.

## Models that credibly beat PersonaPlex (open weights)

| Model | License | Size / 5090 | Duplex | Reasoning | Tools | Evidence |
|---|---|---|---|---|---|---|
| **MiniCPM-o 4.5** (OpenBMB, Feb–Apr 2026) | Apache-2.0 | 9B; 19 GB bf16, 11 GB int4 — fits | Yes ("Omni-Flow", one timeline) | `enable_thinking` (off in speech demos) | Not documented | Beats PersonaPlex on Full-Duplex-Bench v2 in Krafton's independent eval; VoiceBench 76.1 |
| **Realtime-Venus-Audio** (Ant Group/Tsinghua, Sep 2026) | Apache-2.0 | 9B (MiniCPM-o 4.5 base); demo says A100, 5090 plausible, unverified | Yes | Via delegation | **Hidden `<delegate>` requests to a background "Harness"** (demo backend: Codex) while it keeps talking | Self-reported only (FDB v1.5) |
| **NemotronLabs VoiceChat 11B** (NVIDIA, Aug 2026) | OpenMDW-1.1, but NGC page says "research purposes only" | ~22 GB bf16 weights, 43.7 GB download; 5090 unverified | Yes | No | **Native parallel function-call stream**; 5 tools max, can't be interrupted mid-tool | VoiceBench 55.1 vs PersonaPlex 30.6 (NVIDIA); FDB v3 tools: selection 82.5%, args 42%; AA BBA 27.0% |
| **personaplex-rl-seamless** (Kyutai, Jun 2026) | CC BY-NC | 7B | Yes | No | No | RL post-training of PersonaPlex: turn latency 0.219 → 0.086 s |
| SteerDuplex (Scale/UMD, Sep 2026) | weights not released | — | Yes | — | — | FDB v2 4.17 vs 2.65 |

Reference points: **PersonaPlex-7B** (NVIDIA, Jan 2026, commercial OK, fits
16 GB+): best conversational dynamics of open models (AA 91.0%) but
BBA 19.1%, chit-chat only. **Raon-SpeechChat-9B** (Krafton, CC BY-NC): best
independent reasoning/duplex balance (AA BBA 57.5%, dynamics 86.2%), no tools.

## Reasoning / tool models that are NOT duplex

Qwen3-Omni-30B-A3B (Apache-2.0; Thinking variant is text-out; ~17 GB AWQ),
Step-Audio-R1.1 (Apache-2.0, 33B; the real-time speech version looks
API-only), Step-Audio 2 mini (8B, web-search tool), Fun-Audio-Chat-8B
(function calling, duplex variant unreleased), LFM3-Audio-2B (`<think>` +
`<tool_call>`, turn-based). Useful as thinkers, not as the live talker.

## "Think while talking" plumbing that's actually released

- **Realtime-Venus** `<delegate>` channel (above) — closest to drop-in.
- **Kyutai MoshiRAG** (CC-BY-4.0, ~24 GB): Moshi emits a trigger token, any
  OpenAI-compatible text model answers in the background (~2 s budget,
  degrades past 3 s), result is streamed back in.
- Research without released weights: STITCH, SHANKS, Mind-Paced Speaking,
  DuplexOmni (Meituan; BBA 22.2 → 77.2 with a thinker), Heartbeat Thinking,
  KAME (Sakana; Moshi + Claude/GPT oracle stream, MT-Bench 2.05 → 6.43).

## If we train our own

- Tooling: `kyutai-labs/moshi-finetune` (LoRA or full). Its published LoRA
  config peaks at 39.6 GB on an H100 — must shrink batch/duration or use
  gradient checkpointing for 32 GB (no public 5090 report). PersonaPlex
  ships inference code only; training it needs porting (paper: ~48 A100-h).
- Pitfall: the text stream is one token per 80 ms, tied to speech, so a
  50-token JSON call costs ~4 s and chain-of-thought doesn't fit. Tool
  arguments are where duplex models fail (Nemotron: 42%).
- Cheapest credible path:
  1. **No training:** duplex talker + side transcript to Claude.
  2. **LoRA on the 5090 (weeks):** teach only "emit a delegate token with a
     short filler" and "speak injected thinker text". Claude writes every
     tool call and argument. ~10–20k synthetic canvas-domain dialogs mixed
     1:1 with natural conversation (estimate).
  3. **Rented GPUs:** full fine-tune or interactivity RL (Kyutai used
     32×H100; no code released).

## Recommendation

1. Try **Realtime-Venus-Audio** first, with Claude as its harness backend.
2. Fall back to **MiniCPM-o 4.5** + our own delegation if Venus doesn't fit
   or feel right.
3. Keep **MoshiRAG** in mind as the Moshi-lineage option, and NemotronLabs
   VoiceChat as a research comparison (license blocks shipping it).

Commercial-safe licenses here: Apache-2.0 (MiniCPM-o 4.5, Realtime-Venus,
Qwen3-Omni), CC-BY (Moshi, MoshiRAG), NVIDIA Open Model License
(PersonaPlex). Not: anything CC BY-NC, NemotronLabs VoiceChat (per NGC).

Note: running the voice on the 5090 replaces the Apple Premium voices in that
mode, and needs continuous two-way audio between iPad and workstation. That
can share the same WebRTC connection as streamed graphics (audio + video +
data channel), which fits the "one connected system" design in
`graphics-framework-design.md`.
