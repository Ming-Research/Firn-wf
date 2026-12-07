# Review checklist

## A. Every change

- [ ] **A1 — No vendored Whitefoot.** Whitefoot enters only through
  `whitefoot.pin`; no Whitefoot source is copied into the repository.

## C. Code and cases — changes to Whitefoot sources or tests

- [ ] **C1 — Reference expectation.** Expected results come from Redis
  7.2.16's replies and files, observed or read from its source, or its own
  test suite.
- [ ] **C2 — Interface fidelity.** Module bodies implement their `.wfm`
  interfaces as written, and no contract or effect row was weakened to let a
  body pass.

## T. Checks and pins — changes to tests, the Makefile, `.github/`, `whitefoot.pin` or a submodule

- [ ] **T1 — The ratchet.** A row leaves `tests/redis-suite/passing.tsv` or
  enters `unstable.tsv` only on `redis-suite-record.yml` evidence or a stated
  technical reason; new passes the ratchet reported are added.
- [ ] **T2 — Gate and CI correspondence.** CI runs the same Makefile targets
  as `make check`, in parallel jobs that `make gate-sync` requires to
  cover them all; changed selection adds no omission or extra check.
  The `aof-sync-fault` job is the one check beside them: it runs the Makefile
  target of the same name on a device only root can make, which gate-sync
  leaves out, and its pass is required for a merge like the gate's.
  The release workflow checks packaging separately, without adding targets to
  `make check`; only pushed release tags may run its publishing job.
- [ ] **T3 — The pins.** The [review items](../whitefoot-kit/downstream.md#review-items)
  of Whitefoot-kit hold for `whitefoot.pin` and the `whitefoot-kit` and
  `design/skill` submodules, and firn's checks pass with them.

## R. Measurements — changes under `research/`, or a performance claim

- [ ] **R1 — firn's comparison.** An attribution compares `make firn-lto`
  builds, as the measurement `redis-bench` on the NUC or on the 14900K.

## D. Documents — changed Markdown

- [ ] **D1 — Roles.** Each changed passage fits its document's
  [role](../AGENTS.md#documents).
