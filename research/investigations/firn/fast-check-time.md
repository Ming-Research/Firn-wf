# The time of Firn's fast check

A request of `run_tests` runs the fast workflow (`fast.yml`) on the 14900k for the
tests it names. This record states why the check took minutes, what changes it
to seconds, what would show the change wrong, and what was measured.

## Before the change (engine records, 2026-12-07)

Firn's fast runs in the engine's records: 338 runs of `fast.yml`.

The `tests (14900k)` job, in deciles (the upper end of each tenth of the runs):

```
9 / 12 / 18 / 68 / 110 / 161 / 219 / 294 / 367 / 1389 seconds
```

so the median is between 110 and 118 s, the ninth decile 367 s, the longest 1389
s. The mean is 180.5 s and the mean wait for a runner 20.3 s. The job of
`aof-sync-fault` (`tests (ubuntu-24.04)`) took 459 s on average over 22 runs.

```sql
select b, round(min(s),1) lo, round(max(s),1) hi, count(*) n
from (select ntile(10) over (order by tj.millis) b, tj.millis/1000.0 s
      from timed_jobs tj
      join timed t on t.work=tj.work and t.at=tj.at
      join works w on w.number=t.work
      join items i on i.number=w.item
      where i.project like '%irn%' and t.workflow='fast.yml' and tj.name='tests (14900k)')
group by b
```

The whole targets and the gate's steps named as tests (mean seconds, runs):
`redis-suite` 412 s (22), `aof-sync-fault` 366 s (22), `test` 176 s (169),
`firn` 46 s (46), `safety-witnesses` 23 s (40), `list-ceiling` 11 s (7); and
units of the Redis suite: `redis-suite/unit/tracking` 242 s, `redis-suite/unit/type/list`
168 s, `redis-suite/unit/type/zset` 118 s.

```sql
select n.unit, n.name, count(*) runs, round(avg(tt.millis)/1000.0,1) avg_s,
       round(max(tt.millis)/1000.0,1) max_s, sum(tt.passed) passed
from timed_tests tt
join test_names n on n.test=tt.test
join timed t on t.work=tt.work and t.at=tt.at
join works w on w.number=t.work
join items i on i.number=w.item
where i.project like '%irn%' and t.workflow='fast.yml'
group by n.unit, n.name having avg(tt.millis)>8000 order by avg(tt.millis) desc
```

The network cases on main that took long, by their readings in the records:
`firn_rewrite_keeps_concurrent_non_idempotent_writes_exactly_once` 55 to 60 s
(of its own, measured below); `server_log::loglevel_warning_keeps_only_warning_lines`
(readings 3.9, 0.3 and 104.3 s); `zset_ranges::sorted_set_reads_across_many_nodes_answer_as_redis_does`
(readings 1.7, 44.8, 45.1, 46.4 and 46.8 s); `streams::stream_ranges_across_nodes_answer_as_redis_does`
(0.5, 0.5, 0.7, 49.0 and 49.4 s); `ranges_adversarial::*` (0.3 to 5.2 s, and
42.5, 46.0, 47.1 and 48.1 s). The item reads the 20 to 37 s of these as cases
that wait for real time. They are not: the readings under 2 s are the cases
themselves, and the readings of 42 to 49 s are the first test after an edit,
which made the program before it ran. The cases `blocking_lists::*` and
`command_flags::denyoom_refusal_of_every_command_follows_redis_flags`, which
the item names too, are not in `tests/` on main: their readings come from works
not merged.

```sql
select n.name, tt.work, tt.passed, round(tt.millis/1000.0,1) s
from timed_tests tt join test_names n on n.test=tt.test
where n.name like 'network::zset_ranges::%' or n.name like 'network::streams::stream_ranges_across%'
   or n.name like 'network::ranges_adversarial::%' or n.name like 'network::server_log::loglevel%'
order by n.name, tt.work
```

The medians of the readings of the passed tests over 40 s, as the engine takes
them (the passed tests' readings; a failed test has none, and so
`redis-suite/unit/tracking`, which failed three times in 242 s, is never refused):
`redis-suite` 760 s, `aof-sync-fault` 342 s, `redis-suite/unit/type/list` 131
s, `test` 129 s, `redis-suite/unit/type/zset` 118 s, `firn` 68 s (a build, which
`fast.yml` now makes before the test), `zset_ranges::sorted_set_reads_across_many_nodes_answer_as_redis_does`
45 s, and from works not merged `blocking_lists::*` 58 s and `denyoom_refusal_of_every_command_follows_redis_flags`
54 s. Between 15 and 40 s: `redis-suite/unit/type/list-3` 36 s,
`safety-witnesses` 23 s, `firn_serves_every_client_over_one_keyspace` 17 s,
`redis-suite/unit/dump` 16 s.

```sql
with r as (select n.name, tt.millis m,
                  row_number() over (partition by n.name order by tt.millis) rn,
                  count(*) over (partition by n.name) c
           from timed_tests tt join test_names n on n.test=tt.test
           join timed t on t.work=tt.work and t.at=tt.at
           join works w on w.number=t.work join items i on i.number=w.item
           where i.project like '%irn%' and t.workflow='fast.yml' and tt.passed=1 and tt.millis is not null)
select name, c readings, round(m/1000.0,1) median_s from r where rn=(c+1)/2 and m>40000 order by m desc
```

## Why it took minutes

1. The engine's budget for a request of `run_tests` was the engine's own, 10
   minutes, which Firn's declaration did not override. The engine refuses a
   request only where the sum of the medians of the named tests' earlier times
   is over the budget, so the whole targets (medians of 11 s to 6 minutes) all ran.
2. The time that the workflow gives each test, and stops at the budget, is that
   of `make <target>` as a whole (whitefoot-kit `ci/run-tests.py`, `run_one`), and
   `network-case` and `redis-suite-unit` build the programs they run first
   (Makefile prerequisites `firn-test` and `$(BUILD)/firn`). The first test
   named after an edit of the code takes the build's 17 to 21 s with it
   (`test-build-fragments.md`), a cold build 154 to 173 s. The engine counts the
   times of stopped tests in the medians, which all works share.
3. A few cases wait for real time.

## What is changed

- `ci.fast.budget = "50s"` in the declaration. The engine refuses a request
  whose named tests' medians together are over 50 s, and lists each test's
  median. The value is above the 44.8 s median of the many-node sorted-set case
  (its own time is 1.7 s; the other readings hold a build). A refused test runs
  no more, so it gets no new reading: a median over the budget would keep that
  case out of the fast check for good. It is below the 55 to 60 s medians of the
  rewrite case before it was cut and the 60 and 70 s of the two pub/sub soft
  output cases.
- `fast.yml` builds what the named tests run in a step before the tests, which
  the budget does not count and whose failure stops nothing: the test makes the
  program again and reports the compiler's diagnostic as its own failure.
  `list-ceiling` is not built there: `make` names its program by an absolute
  path, and its median is 11 s.
- The words that tell agents how to name a test say that the whole targets
  belong to the full check and how to name one case or one small unit.
- The rewrite case is cut (below). The two pub/sub soft output cases are left as
  they are: Redis's interval is its default and firn's CONFIG does not change
  it, so the time cannot be cut, and the budget keeps them to the check before a
  merge.

## Criterion, written before the measurement after the merge

Over the first 30 fast requests of Firn after the merge, the change is wrong,
and the item goes back to the owner, if any of these holds:

a. a test the budget stopped has passed in under 20 s in another request since
   the merge (something other than the test took the time past the line);
b. more than 10% of the requests are stopped by the budget or refused;
c. a case that is cheap (a median under 20 s since the merge) is refused.

Read from the engine's `short_of_time`, `short_tests` and `timed_tests`. The
distribution of the `tests (14900k)` job's time is reported and judges nothing:
the budget bounds it by itself, so a wrong result would not fail it.

## The case that waits 60 s

Question: where do the 55 to 60 s of `firn_rewrite_keeps_concurrent_non_idempotent_writes_exactly_once`
go, and is the time a parameter that can be cut without changing what the
case checks?

Comparison: the case run with the time of each phase kept (fixture, first
server ready, rewrite from start to end, workers joined, second server ready,
verification) on the 14900k.

Rejected as a parameter, and left to the full check, if the time is not in the
scan (the rewrite's start to its end), or if a fixture that makes the rewrite
last at least what 100 operations of each of the three workers need no longer
keeps the rewrite in progress at the moment the case asserts it.

Measurements are added below.

### Measured (2026-12-07, the 14900k, through `run_tests`)

The case before the change, with its phases kept (commit 9e352e53, 16000 seeds;
the case failed on purpose at its end so that the phases came back in its
message): fixture 0.01 s, first server ready 0.2 s, rewrite from start to end
54.2 s, workers joined at 54.4 s, second server ready at 66.4 s, end at 66.5 s.
The three workers sent 521898, 535260 and 522717 statements during the
rewrite: the scan costs 3.4 ms a seed with them running (the rewrite sleeps 100
microseconds a key and goes a position at a time), and the restart replays
all their statements, 12 s. So the time is the scan's: it is the seeds that set
how long the rewrite lasts, and the statements the workers get in follow from it.

The case with 2000 seeds (commit 37bfce77): passed. Five more runs on the commit
that follows it, which the work's tree had built, took 11.1, 9.2, 12.2, 10.5
and 14.2 s (the runs shared the machine). The two other cases that use the
fixture keep 16000 seeds and passed: `firn_shutdown_cancels_scan_before_rotation`
in 0.5 s and `firn_simultaneous_rewrites_in_one_directory_keep_independent_datasets`
in 7.9 s.

The case still fails on a wrong result. In a commit that was never merged
(f76ddbc8; the image of a key written during the scan, which clears the key
first, no longer does) the case with 2000 seeds failed at its list length after
the restart, 62839 against 57479 expected: the pushed elements came back
twice. That is the failure the case is for.

The step of `fast.yml` that builds before the tests cannot run on this work's
commit: the engine runs `fast.yml` as main holds it. Its choice of what to build
was run with `make` and `cargo` replaced by stand-ins that print their
arguments: a name of a network case or `test` gives `make firn-test` and `cargo
test --manifest-path tests/Cargo.toml --locked --test network --no-run`; `firn`,
`redis-suite` or `redis-suite/<unit>` gives `make firn`; a check of the design
gives nothing; a failing `make` leaves the step succeeding.
