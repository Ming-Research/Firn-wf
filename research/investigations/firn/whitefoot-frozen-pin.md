# Moving firn to the frozen Whitefoot release wf-fdb30312b4ce

Item: #453. firn moves from the Whitefoot release `wf-63b7cbb03820`
(specification v0.165) to `wf-fdb30312b4ce` (specification v0.176, commit
`fdb30312b4ce58362454e8f72cf9c5b684a221af`), the release of Whitefoot's tag
`pre-spec-redesign`, and stays on it while Whitefoot's specification is
redesigned. This record states what moved, what the new compiler required of
the source, and the 14900K comparison of the two builds with the criteria
written before any measurement.

## What moved

- `whitefoot.pin`: `wf-63b7cbb03820` to `wf-fdb30312b4ce`. The release's
  manifest names LLVM major 22, the major of the old release, so the
  workflows' toolchain steps did not change. `whitefoot-kit` was already at
  its newest `main` commit and did not move; `deps/halo-wf` did not move and
  compiles under the new pin.
- `std::collections::ordered_map` made `OrderedNode`, `OrderedEntry` and the
  map's `root` private and added cursors (`ordered_map_first`, `_last`,
  `_seek`, `_step`, `_read`, `_rank`). The three places that read the node
  tree's fields now read through cursors: the sorted set's ranges and ranks
  (`firn/commands/ranges.wf`, `sorted.wf`) and the stream's node walks
  (`firn/commands/streams.wf`).
  - A cursor callback receives one environment, and a reference cannot be
    stored in it, so a walk that needs its own state and the client's reply
    buffer reads each position twice: once with the walk's state as the
    environment, which decides whether the rank or the entries are taken, and
    once with the client as the environment, which writes them. A stream node's
    entries taken are a contiguous span, `span_from` up to `span_to`, among
    which only deleted entries are not taken; the second read writes each
    entry of the span, its place passed in the client's `number`, which the
    walk restores.
  - A sorted-set walk that can find its start by comparison (`prune`) seeks
    the first rank past the start; one that cannot starts from the first or
    last rank and takes each through the phases.
- `std::process::Inputs` gained the field `exit`; `main` destructures it
  and does not use it.
- The language additions of the release (`exit_now`, `create_new_file`,
  `listener_address`, `host_copy_name_bytes`, the frame discharge of function
  parameters) are unused by firn. The ten safety witnesses compile under the
  release with no change.

## Performance comparison, stated before measuring

**Question.** Does the firn built with `wf-fdb30312b4ce` serve any of
`redis-benchmark`'s default tests, the set and hash reads and removals below,
`xrange_10`, or the sorted-set reads below slower than the firn built with
`wf-63b7cbb03820`? The two builds differ by the pin move and the source edits
it required; the comparison does not separate the compiler from those edits.

**Sides.** Three images, interleaved by `redis-bench.sh compare` through
`redis-bench.yml` (`mode compare`, `make firn-lto` for each): `base` is
`origin/main` before this work (pin `wf-63b7cbb03820`), `base-twin` is the
same image measured again, and `head` is this work's head. The twin differs
from the base by the run's noise alone.

**Workload, measure and verdicts.** As in
[whitefoot-v0165-pin.md](whitefoot-v0165-pin.md#performance-comparison-stated-before-measuring),
with `xrange_10` and three sorted-set reads added to its 23 tests, at pipeline
depths 16 and 1. The sorted-set reads are the ones whose walk now goes through
cursors, two reads of the order tree for each rank taken, and whose rank now
comes from a seek and a count: `zrange_100` (`ZRANGE myzset 0 99`),
`zrangebyscore_100` (`ZRANGEBYSCORE myzset 50000 100000 LIMIT 0 100`) and
`zrank` (`ZRANK myzset element:__rand_int__`), on a sorted set of about 100000
members scored at random below 100000 and filled outside the timed span by
`redis-bench.sh`. The tests are given to the workflow as
`tests: zrange_100 zrangebyscore_100 zrank xrange_10 ...`. The verdict of a
cell is the interval of head/base against 1, a cell counts only if its
base-twin/base interval holds 1, and a cell whose clients average over 90%
busy is client-limited and not judged.

**Rejected if** a counting cell's head/base interval lies wholly below 1: the
move costs throughput on that test, of the interval's size, and goes to its
own item. The cause is not named without a profile.

**Not covered.** Reads by member (`ZRANGEBYLEX`) and reversed reads have no
workload of their own: they take the same cursor steps as the forward reads
above, and the tests of `tests/zset_ranges.rs` and `tests/streams.rs` compare
their replies with Redis, not their cost. `zpopmin` uses the cursors only for
the lowest rank.

## Results

The comparison has not run: the cell that made this change cannot start
`redis-bench.yml`, and it waits for the owner to trigger it. The result is to
be added here.
