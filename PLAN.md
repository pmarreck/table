# PLAN

- [ ] Add HTML conversion and scoped IR color metadata across all CLIs and the web app, including ANSI color preservation and shared error tests (context: docs/plan_context/html-color.md).
- [x] Add NDJSON/JSONL input and keyed/compact-array output across all CLIs and browser engines, with 165 shared acceptance vectors and 1,095 exact parity cases (context: docs/ndjson.md; done 2026-11-28 19:04 EST; commit d252b4b).
- [x] Qualify all four Linux ARM64 CLIs under emulation with the same 12 CLI tests, shared acceptance checks and 858 parity cases in ./test (context: docs/plan_context/platform-qualification.md; done 2026-11-25 18:43 EST; commit 8cdc321).
- [ ] Qualify Windows for Zig, Roc and LuaJIT, including the missing Roc Windows host/CRT support (context: docs/plan_context/platform-qualification.md).
- [ ] Make Roc the default implementation after compatibility and platform qualification, preserving explicit implementation selection.
- [ ] Qualify native Linux ARM64 and Windows x86-64/ARM64 runtime behavior, including the ARM64 UCRT mapping; native ARM64 is deferred by the owner while only emulators are available (context: docs/plan_context/platform-qualification.md).
- [x] Add independently reviewed allocation-growth, zero-residual and performance-inventory controls to ./test on Linux amd64 and macOS ARM64 (context: docs/performance.md; done 2026-11-20 14:08 EST; commit 37f7618).
- [ ] Complete independently reviewed growth, cold-start and memory gates and integrate required checks into ./test (context: docs/performance.md).
