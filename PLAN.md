# PLAN

- [x] Add HTML conversion and scoped IR colors in all four CLIs and both WASM guests, verified by 31 shared fixtures, 1,200 CLI parity cases, and 64 browser routes (context: docs/plan_context/html-color.md; done 2026-11-30 20:10 EST; commit 4948f45).
- [x] Add NDJSON/JSONL input and keyed/compact-array output across all CLIs and browser engines, with 165 shared acceptance vectors and 1,095 exact parity cases (context: docs/ndjson.md; done 2026-11-28 19:04 EST; commit d252b4b).
- [x] Qualify all four Linux ARM64 CLIs under emulation with the same 12 CLI tests, shared acceptance checks and 858 parity cases in ./test (context: docs/plan_context/platform-qualification.md; done 2026-11-25 18:43 EST; commit 8cdc321).
- [ ] Qualify Windows for Zig, Roc and LuaJIT, including the missing Roc Windows host/CRT support (context: docs/plan_context/platform-qualification.md).
- [ ] Make Roc the default implementation after compatibility and platform qualification, preserving explicit implementation selection.
- [ ] Qualify native Linux ARM64 and Windows x86-64/ARM64 runtime behavior, including the ARM64 UCRT mapping; native ARM64 is deferred by the owner while only emulators are available (context: docs/plan_context/platform-qualification.md).
- [ ] Complete independently reviewed growth, cold-start and memory gates and integrate required checks into ./test (context: docs/performance.md).
- [x] Publish and verify an interactive README on Pages with editable examples, local WASM and a matching GitHub introduction. Verified 24 assets and mobile and desktop conversion at d0450a3, with the README link published in 875c053. (impact: 5, exposure: 10, upfront: 5, carrying: 3, id: 01a293c9c5ab7c19bbdb88d2654a2842, done: 2026-12-20T12:30:29.622199098-05:00)
- [ ] Share seeded CLI examples, automatic conversion, rendered Markdown, color previews and printable native IR across both Pages tools. (impact: 5, exposure: 10, upfront: 4, carrying: 2, id: 01a294478c177ae9a957fcc03d0a7440)
- [ ] Provide a documented C library interface with length-delimited input and output and a compiled C conformance check after the Pages changes. (impact: 5, exposure: 5, upfront: 4, carrying: 3, id: 01a2944ff3e4772fb6c05e66aab0c32e)
