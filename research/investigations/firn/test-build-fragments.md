# Building the test program in function fragments

The network cases run a test program, `build/firn-test`, built with the
compiler's `--par --par-call-grain off` and, until now, as one whole program:
an edit recompiles all of it. The compiler can instead split the program into
functions (`--fragments function`), compile each by itself and cache it by its
content, so that an edit recompiles only the few functions it changes. This
record states the question, what would reject the change, how it is measured,
and what was measured.

## What changed

- `make firn-test` builds fragments when no `FIRN_TEST_BUILD` is set; `make
  check`, check.yml (workflow-level `env`) and the `github` job of fast.yml set
  or select `whole`, which builds the program as before, to a program and a
  cache directory of its own (`build/firn-test-whole`,
  `build/firn-test-whole-cache`). `firn` (the developer build), `firn-lto` (the
  shipped and measured build) and the list-ceiling fixture are unchanged.
- The full check runs the whole program because the program that ships is
  whole. A job whose checkout is new each time (fast.yml's `github` job, which
  runs `aof-sync-fault`) has no cache for fragments to hit, so it builds whole.
- `make gate-sync` reads from `make -n` which compiler commands each build runs
  and which program the network cases use, with `FIRN_TEST_BUILD` unset.

## Question, comparison and rejection, stated before measuring

**Question.** After a one-line edit, how long do the test program's build and
the whole network test run take when the program is built in fragments,
compared with built whole, on the same machine on the same day?

**Comparison.** The same commits, built and run twice: whole (the
`FIRN_TEST_BUILD=whole` default set in a measuring commit) and fragments. Each
case is measured at least three times and reported with its spread. The cases:
(a) the one-line edit of #651's measure, to reproduce its 89.35 s whole and
56.53 s fragments; (b) an edit of `bytes_new` (`firn/bytes/bytes.wf`), a
function called from everywhere, #651's 73.50 s; (c) a build from nothing, the
cache directory renamed in a measuring commit; (d) the size of the fragment
cache directory after ten requests, each with a one-line edit; (e) the
CPU-heavy network case #651 measured, in seconds, in both builds.

**Rejected, or reported to the owner and not adopted, if** after a one-line
edit the build plus the whole `test` target's network cases is not about 57 s
(60 s at most) in fragments on the day whole measures about 89 s; or the
network cases give different results in the two builds; or the CPU-heavy case
is more than 25% slower in fragments than whole (#651 measured 18% to 21%, 1.50
s against 1.81 s and 1.77 s, and the owner took that cost).

**Not decided here.** Whether the test program also takes `-O1` (#651's
report: Firn's build 58.53 s down to 47.91 s) is measured on the same cases and
left to the owner; no flag is added.

## How often main's build is missing

Read from `.github/workflows/fast-state.yml` and `.github/fast-state.sh`:
fast-state.yml builds main's tree on the 14900K after every push to main and
every hour (`make firn firn-test ...`, which selects fragments), and `sweep`
removes every tree but main's, so main's tree and its fragment cache exist
whenever a work's first request copies it. A work's first request that comes
while main's build for the newest push is still running copies main's tree
under `main.lock` taken shared, which waits for the build to finish. A build
from nothing therefore happens only when main's tree has never been built or
has been deleted by hand; a work then builds from the previous main commit's
cache, as it did for the whole build's cache.

## Results

Not measured yet.
