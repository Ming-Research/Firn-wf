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

The network cases on main that took long: `firn_rewrite_keeps_concurrent_non_idempotent_writes_exactly_once`
55 to 60 s, `server_log::loglevel_warning_keeps_only_warning_lines` 36 s
(readings 3.9, 0.3 and 104.3 s), `zset_ranges::sorted_set_reads_across_many_nodes_answer_as_redis_does`
31 s, `streams::stream_ranges_across_nodes_answer_as_redis_does` 20 s,
`firn_serves_every_client_over_one_keyspace` 19 s. The cases `blocking_lists::*`
and `command_flags::denyoom_refusal_of_every_command_follows_redis_flags`, which
the item names, are not in `tests/` on main: their readings come from works not
merged.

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

- `ci.fast.budget = "40s"` in the declaration. The engine refuses a request
  whose named tests' medians together are over 40 s, and lists each test's
  median.
- `fast.yml` builds what the named tests run in a step before the tests, which
  the budget does not count and whose failure stops nothing: the test makes the
  program again and reports the compiler's diagnostic as its own failure.
- The words that tell agents how to name a test say that the whole targets
  belong to the full check and how to name one case or one small unit.

## Criterion, written before the measurement after the merge

Over the first 30 fast requests of Firn after the merge, the change is wrong,
and the item goes back to the owner, if any of these holds:

a. a test the budget stopped has a median, over the readings since the merge,
   under 30 s (something other than the test took the time past the line);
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
