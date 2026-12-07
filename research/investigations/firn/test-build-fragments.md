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

**Criterion after measuring.** The 57 s above was #651's build plus the 27 to 31
s its network cases then took; the suite is 389 cases now and takes 103 to 149 s
without the build, so no build could meet it (see Results). The criterion that
judges the change is the build's saving: rejected, or reported to the owner and
not adopted, if the build after a one-line edit is not 25 s or less with
fragments at the median, or saves less than 25 s against whole at the median,
each measured three times; or the network cases give different results; or the
CPU-heavy case is more than 25% slower. The totals of the `test` target and the
cold build are reported, not judged. Measured: 16.99 s and 34.1 s saved, the same
results, no slowdown: the change is adopted.

**Not decided here.** Whether the test program also takes `-O1` (#651's
report: Firn's build 58.53 s down to 47.91 s) is left to the owner; no flag is
added. It could not be measured here: see Results.

## How often main's build is missing

Read from `.github/workflows/fast-state.yml` (it runs after every push to
main and at minute 17 of every hour) and `.github/fast-state.sh`: it builds
main's tree on the 14900K with `make firn firn-test ...`, which selects
fragments, and `sweep` removes every tree but main's, so main's tree and its
fragment cache exist whenever a work's first request copies it. A work's first
request that comes while main's build for the newest push is still running
copies main's tree under `main.lock` taken shared, which waits for the build to
finish. Each push to main then rebuilds in main's kept tree the way an edit
does (the one-line and `bytes_new` rows of the table below). A build from
nothing therefore happens only when main's tree does not exist (a new home
directory, or a tree removed by hand) or its cache is gone. A whitefootc
upgrade probably misses every entry, since the entries are the compiler's
output (a guess; not measured). The jobs with a new checkout each time (the
GitHub-hosted jobs of check.yml and fast.yml) build from nothing on every run
in either build; they select whole so as not to pay fragments' 2x for it.

## Results

All on the 14900K (32 CPUs, shared with other works' jobs: its one-minute load
average was 3 to 38 when a reading began), with the pinned compiler
`wf-fdb30312b4ce`, on 2026-12-07. Each reading is a run of fast.yml's `test`
target, replaced in a measuring commit by a script that times only what the
text names. Seconds; readings in the order taken; the median in brackets. The
measuring commits were never merged; the GitHub Actions runs, cited by number,
hold their output.

### The build

| build of `firn-test` | fragments | whole |
|---|---|---|
| after a one-line edit of a leaf function (3 each) | 16.63, 16.99, 21.59 (16.99) | 46.19, 55.55, 51.12 (51.12) |
| after an edit of `bytes_new` (3 each) | 17.88, 19.58, 20.66 (19.58) | 52.71, 53.64, 53.51 (53.51) |
| from nothing (3 each) | 158.47, 154.14, 172.62 (158.47) | 63.96, 95.34, 76.66 (76.66) |

- One-line edit: the literal of the first `box_slots_new::<u8>(capacity: N_u64)`
  after `fn reply_killed` in `firn/scripting/entry.wf`, a new N each time
  (47808940897). Fragments save 34.1 s at the median (51.12 - 16.99); #651
  measured 89.35 - 56.53 = 32.8 s.
- `bytes_new` edit: a guard `if length > N_u64 { return an empty Bytes }` put at
  the head of `bytes_new` (`firn/bytes/bytes.wf`) and then its literal changed
  (47808953573); a fourth fragments reading, after the cold build, 19.93 s
  (47808948142). The saving over whole is 33.9 s, that of the leaf edit. #651
  measured 26.75 s for a one-line edit and 44.52 s (73.50 s with the network
  tests) for a `bytes_new` edit, which reran 351 backends; here the edit costs 2.6
  s more than a leaf edit, and the cache gained 351 files for it (below). Why it
  is cheaper than in #651 was not examined.
- From nothing: the cache directory and the program removed, then built
  (47808953573 whole; 47808948142, 47913453406 fragments; 47913471114 whole).
  Fragments cost 2.1 times whole (#651: 197.26 s against about 75 s, 2.6 times).
  The whole readings spread from 64 to 95 s with the machine's load.
- #651's own measure, the build plus the network tests, is in the next table.

### The build plus the whole `test` target after a one-line edit

| `make test` after a one-line edit (3 each) | fragments | whole |
|---|---|---|
| seconds | 128.71, 139.77, 165.47 (139.77) | 159.11, 176.22, 182.65 (176.22) |

Paired by the order of the edits: 30.4, 36.5 and 17.2 s less with fragments. The
runs are 47901549784, 47901560782, 47901578959 (fragments) and 47901542654,
47901565872, 47901572376 (whole). The machine's load moves a reading by more
than the pairs differ, so the build's own rows above carry the figure: the
saving is the one #651 measured, about 33 s.

The `test` target is 3 to 5 times what #651 timed, though: #651's network
cases took 26.94 to 30.82 s, and the `network` test binary now holds 389 cases;
the target, less the build rows above, takes 103 to 149 s here. The 57 s of
#651's measure cannot be reached by any build of the test program: with a build
of zero seconds the target would still take longer. What carries over from #651
is the saving.

These six runs passed. Counting every run of the real `test` target of this
work, fragments passed 13 times and failed twice, both on one commit (the
`bytes_new` measuring commit, run 47804595626 and 47805458217), and whole passed
4 times and failed never. So the claim that the results are the same is for the
six paired runs and the whole's four, not a proof of the two builds' equality:
- 47804595626: `firn_rewrite_keeps_concurrent_non_idempotent_writes_exactly_once`
  failed ('rewrite did not finish') in the fragment build; the case fails at its
  60 s limit in both builds under load (below, 47812254466).
- 47805458217: `rewrite_scan::reconciled_scan_long_history_completes_under_writes_without_duplicate_effects`
  failed ('the continuous writer must observe S1', rewrite_scan.rs:1042) in the
  fragment build, inside the whole `test` target. Its load average was not
  recorded. The cause was not found. Alone it passed in the fragment build on
  that same commit (1.02 s, 47806396870), and 20 of 20 times alone with 32 busy
  loops running (load average 9 to 34), 10 in each build, in 0.61 to 0.98 s
  (47917031670). Whole's observed `test` runs show no such failure, but that is 4
  runs, so it is not shown that fragments do not make this case likelier to fail.
  The failure is reported as observed once in fragments, cause not examined.
(The full check's network job runs the whole program; its own run is on the
merge.)

### The CPU-heavy case

#651's records, as far as they could be read (its conclusion), do not name the
case that was 1.50 s whole against 1.81 and 1.77 s in fragments. Five cases of
over a second were run, each alone in each program, in alternating order
(47812248533, 47901555047). The test's own "finished in" seconds are reported;
`sorted_set_reads_follow_a_deep_tree_reshaped_by_removals_updates_and_pops`
had 1.50 s in its first fragments reading, which makes it the likeliest of the
five to be #651's case (a guess).

| case | fragments | whole |
|---|---|---|
| `sorted_set_reads_follow_a_deep_tree_reshaped_by_removals_updates_and_pops` (the 7 each the logs show) | 1.43, 1.47, 1.50, 1.52, 1.53, 1.57, 1.64 (1.52) | 1.49, 1.54, 1.63, 1.68, 1.69, 1.72, 1.74 (1.68) |
| `zset_algebra_orders_a_great_many_named_sets_in_time_proportional_to_their_number` | 3.27, 3.63, 3.63, 3.80, 3.80, 3.95 and 0.55, 0.60 | 3.49, 3.75, 3.75, 4.31, 4.50, 5.62 and 0.59, 0.68 |

Fragments are not slower on these: the first case is about 9% faster at the
median, against #651's 18% to 21% slower. (The second case's time is in one of two
modes, about 0.6 s or 3.3 to 5.6 s, in both builds; the cause was not
examined.) The other three cases (`reconciled_scan_time_slices_many_keys_per_step_under_writes`,
`a_sparse_table_ends_each_call_at_the_bucket_budget`,
`firn_serves_every_client_over_one_keyspace`) show no difference beyond their
spread in 47812248533. Why #651 saw a slowdown and this does not was not
examined (the compiler pin has moved since).

`firn_rewrite_keeps_concurrent_non_idempotent_writes_exactly_once`, a case with
a 60 s limit, took 43.7 to 64.1 s and failed at its limit in 1 of 4 readings in
fragments and 2 of 4 in whole, with the machine's load average between 33 and 72
(47812254466): at that load the case fails in both builds.

### The cache directory

After a build from nothing the fragment cache is 266,812 KiB in 15,427 files
(266,804 on the second); the whole cache is 211 to 213 MB. Then ten requests,
each a one-line edit and a build (47808948142):

| after | fragment cache, KiB | files |
|---|---|---|
| nothing | 266,812 | 15,427 |
| 1 request | 267,420 | 15,436 |
| 5 requests | 269,852 | 15,472 |
| 10 requests | 272,892 | 15,517 |
| then a `bytes_new` edit | 275,608 | 15,868 |

A one-line request adds 0.6 MB and 9 files; a `bytes_new` edit adds 2.7 MB and
351 files. The whole cache grew 0.5 MB for each of three one-line edits in the
same runs (211,536 to 212,964 KiB, 47808940897). Nothing in the Makefile or
fast-state.sh removes a cache entry, and `sweep` skips main's tree, so main's
cache grows with each push; whether whitefootc prunes was not read here.

### `-O1`

Not measured. The pinned compiler has no option for clang's optimisation level:
its usage line has `--emit-llvm`, `--par` with its refinements, the ledgers,
`--diagnostic-format`, `--check`, `--format`, `--cache` with `--fragments`,
`--full-lto`, `--sanitize`, `--report`, `-o` and `--graph` with its selectors,
and `whitefootc -O1` answers "unknown option: -O1" (47913462871). How #651 made
its `-O1` readings is not in the part of its records that was read.
