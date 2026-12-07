#!/bin/sh
# Measurements of firn (firn/) against Redis and its competitors, driven by
# redis-benchmark: Experiments 7 and 8 of the io-model investigation (SHARED.md
# and TIME-AND-FILES.md), run then on the subset firn grew from, and the
# criteria of the firn investigation (research/investigations/firn/DESIGN.md).
# It builds firn with the worktree's compiler, checks every line for
# correctness, then measures the lines interleaved and prints one CSV line per
# run.
#
#   sh redis-bench.sh             the correctness pass and Experiments 7 and 8
#   sh redis-bench.sh verify      only the correctness pass
#   sh redis-bench.sh invocation-selftest
#                                 check both recorded argument forms without
#                                 building or starting any server
#   sh redis-bench.sh placement-selftest
#                                 check placement against fake Linux topology,
#                                 the per-CPU busy reading and the profiler's
#                                 CPU against a fake /proc/stat, without
#                                 building or starting any server
#   sh redis-bench.sh suite       the correctness pass and the firn criteria:
#                                 Redis 7.0's redis-benchmark default suite
#                                 (SUITE_DEFAULT) on every line
#   sh redis-bench.sh scale       the suite's lines on each server CPU count in
#                                 SCALE (default 2 4 8 16), the client on the
#                                 remaining physical performance cores, for
#                                 SCALE_TESTS at each
#                                 depth in SCALE_PIPELINES (default 16); where
#                                 REDIS_LATEST, VALKEY_LATEST, DRAGONFLY_LATEST
#                                 and GARNET_LATEST name the newest stable
#                                 releases, those lines run in the same
#                                 interleaved passes
#   sh redis-bench.sh quick       firn (or firn-base with QUICK_LINE=firn-base)
#                                 on QUICK_CPUS server CPUs (default 4) against
#                                 the fastest of Garnet and Dragonfly, in under
#                                 two minutes: QUICK_TESTS (default all ten)
#                                 for QUICK_RUNS runs of QUICK_SECONDS each,
#                                 printing a table and marking each test below
#                                 QUICK_TARGET times the best other server;
#                                 QUICK_CLIENTS client processes (default one
#                                 per available client core up to 16), each
#                                 count with
#                                 its own kept reference
#   sh redis-bench.sh compare     one slice of a measurement of prebuilt firn
#                                 images against each other, as the engine of
#                                 wf-agents runs it (wf-agents.toml,
#                                 [ci.measure.redis-bench]): IMAGES lists
#                                 name=path pairs, one image may appear under
#                                 two names as a noise control; the pieces of
#                                 the slice are measured in the rounds
#                                 COMPARE_FIRST (default 1) to COMPARE_FIRST +
#                                 COMPARE_ROUNDS - 1 (COMPARE_ROUNDS default
#                                 1); a round starts every image in turn, the
#                                 order reversed on even rounds, and measures
#                                 each piece once on each. A piece is
#                                 <test>-<depth>-<cpus>: one of COMPARE_TESTS
#                                 (default mset get; also set, xadd_maxlen and
#                                 xrange_10 for streams, and
#                                 sismember, srem, hget and hdel on a set or
#                                 hash of 100000 members filled outside the
#                                 timed span, and zrange_100, zrangebyscore_100
#                                 and zrank on a sorted set of about 100000
#                                 members filled outside it; any other name is a
#                                 redis-benchmark -t test) at one depth of
#                                 COMPARE_DEPTHS (default 16 1) on one server
#                                 CPU count of COMPARE_CPUS (default 1 2).
#                                 COMPARE_PIECES names the pieces the slice
#                                 measures, apart by spaces, each one of those
#                                 the three lists make; empty names them all.
#                                 Each client run lasts about COMPARE_SECONDS
#                                 (default 3): the first image of IMAGES runs
#                                 each piece once for 100000 times the depth
#                                 requests (at most 1000000), and the request
#                                 count of the piece, the same for every image
#                                 in every round of the slice, is the rate it
#                                 reached times COMPARE_SECONDS. Every image
#                                 is checked for correct replies once on each
#                                 server CPU count before the pieces are
#                                 measured. The slice writes measurement.csv,
#                                 side,round,piece,took,rps,p99_ms (side is the
#                                 image's name; took is the client run's
#                                 seconds, rps its requests over those
#                                 seconds), and phases.csv,
#                                 stage,seconds, of every stage of the slice
#                                 (verify, pilot, round-<n>, profile).
#                                 compare-limited.csv has one
#                                 side,round,piece,client_busy_mean,
#                                 client_limited row per sample: the mean busy
#                                 fraction over the client CPUs, and 1 when it
#                                 is above 0.90, which marks the cell
#                                 client-limited, and compare-cpu.csv one
#                                 side,round,piece,cpu,role,busy,user,system
#                                 row per server and client CPU, both from
#                                 /proc/stat where it exists. The run takes the
#                                 whole machine as the engine leaves it: it
#                                 reads no CPU it does not use and waits for
#                                 none.
#                                 With PERF naming a perf executable, and only in the
#                                 slice whose first round is 1, it then
#                                 records a flat profile of each image under
#                                 COMPARE_PROFILE (default mset at depth 16),
#                                 cycles and retired instructions side by side
#                                 (profile-*.txt holds one table of each, from
#                                 perf report), and with PERF_C2C set a perf c2c
#                                 report of the cache lines cores contend for;
#                                 every perf command runs on PERF_CPU, the
#                                 lowest online CPU outside SERVER_CPUS and
#                                 CLIENT_CPUS. Each image
#                                 runs with as many Whitefoot drivers as server
#                                 CPUs, or IMAGE_DRIVERS when it is set
#                                 with COMPARE_MAXMEMORY set to a byte count
#                                 (a nonnegative integer without leading
#                                 zeros), every server of the run, twins
#                                 included, gets CONFIG SET maxmemory of that
#                                 value as soon as it answers PING, which must
#                                 reply OK and read back by CONFIG GET; the
#                                 run records it as setting,maxmemory=<value>
#                                 in its output and in host.txt. Unset or
#                                 empty sets nothing
#                                 with COMPARE_AOF=true every server starts
#                                 with the append-only file on (firn.aof,
#                                 whose only policy is
#                                 appendfsync everysec) in a fresh directory
#                                 that stop removes, has its automatic
#                                 rewrites switched off by CONFIG SET
#                                 auto-aof-rewrite-percentage 0 (read back),
#                                 and must report aof_enabled:1 in INFO
#                                 persistence, printed as aof,<line>,
#                                 aof_enabled=<n>, or the run fails; the run
#                                 records setting,aof=true (false otherwise)
#                                 in its output and in host.txt
#                                 the lrange_* tests fill their list outside the
#                                 timed span and send LRANGE themselves, since
#                                 redis-benchmark's own fill would be timed
#   sh redis-bench.sh compare-selftest
#                                 check the slice against stand-ins for the
#                                 servers and the client, on a fake four-core
#                                 topology: which rounds, pieces and sides it
#                                 runs and in what order, the rows and the
#                                 phases it writes, the one pilot, and that it
#                                 profiles only when asked
#   sh redis-bench.sh workloads   the deployment-performance investigation's
#                                 std-only Rust client, built offline with
#                                 cargo in release mode; Redis and firn, each
#                                 without and with AOF, at depth 1 with
#                                 WORKLOAD_CONNECTIONS connections (default
#                                 50; several values measure each in turn)
#                                 and one thread per client CPU (up to 16
#                                 CPUs, as in scale); WORKLOAD_CPUS
#                                 (default 1 2), WORKLOAD_PASSES (default 3),
#                                 WORKLOAD_SECONDS (default 10), WORKLOADS
#                                 (default limiter-script limiter-tx setmany-tx
#                                 session-set session-get). Each workload gets
#                                 a fresh server; line order reverses on even
#                                 passes. Before session-get, fill 1,000,000
#                                 sessions and record VmRSS in KiB. With PERF
#                                 set, in pass 1 only, each firn line's server,
#                                 after all its measured runs of a workload,
#                                 runs that workload once more at each
#                                 connection count in turn under perf record,
#                                 unmeasured, and keeps each flat profile as
#                                 profile-<line>-<cpus>-<workload>-
#                                 <connections>.txt; Redis lines are not
#                                 profiled. Probe with
#                                 WORKLOAD_PASSES=2 WORKLOAD_SECONDS=5 first.
#                                 With WORKLOAD_IMAGES set, the lines are
#                                 Redis and each image IMAGES names, both
#                                 without AOF, instead of this checkout's
#                                 firn: a comparison of builds on the
#                                 consumer workloads, whose twins are noise
#                                 controls.
#                                 Opt-in evict-zipf measures cache-aside hits
#                                 under allkeys-lru at half the filled heap;
#                                 session-set-limits/session-get-limits compare
#                                 unlimited and 64 GiB on the same images,
#                                 with a twin of each. These start fresh for
#                                 every connection count and variant, and do
#                                 not run the optional perf pass. WORKLOAD_OPTIONS
#                                 passes client options as whitespace-separated
#                                 words (no shell quoting/evaluation); defaults:
#                                 --keys 1000000 --value-size 64 --zipf-s 0.99
#                                 for evict-zipf, --keys 100000 --value-size 200
#                                 for session limits; --warmup-seconds 5 and
#                                 --sample-ms 10 for both. Seed is the pass.
#                                 evict-zipf.csv keeps memory/hit observations;
#                                 all rates and latencies enter workloads.csv.
#                                 Opt-in handshake counts one fresh TCP
#                                 connection, HELLO 3, CLIENT SETINFO LIB-NAME
#                                 firn-workload, CLIENT SETINFO LIB-VER 1.0 and
#                                 PING as one operation, verifying every reply.
#                                 client-list keeps WORKLOAD_CONNECTIONS open
#                                 (default 50), sets LIB-NAME once,
#                                 then counts each depth-1 CLIENT LIST as one
#                                 operation; its bulk reply must contain at
#                                 least that many clients. Both use Redis
#                                 7.2.16, omit AOF and the optional perf pass,
#                                 and accept only --warmup-seconds (default 5)
#                                 and --sample-ms (default 10) in WORKLOAD_OPTIONS.
#                                 --sample-ms is accepted as a shared option;
#                                 no auxiliary sampler runs for these workloads,
#                                 and every completed operation is recorded.
#                                 Opt-in pubsub-channel and pubsub-pattern
#                                 measure publish/subscribe delivery: one
#                                 publisher and WORKLOAD_CONNECTIONS
#                                 subscribers (default 50), all on one channel,
#                                 each subscribed to it (channel) or to a pattern
#                                 that matches it (pattern). The publisher
#                                 keeps each depth of WORKLOAD_DEPTHS (default
#                                 16 1) PUBLISH commands unanswered and never
#                                 runs more than --window messages (default
#                                 1024) ahead of the slowest subscriber. Each
#                                 sample runs --warmup-seconds (default 5) and
#                                 then WORKLOAD_SECONDS; pubsub.csv has
#                                 line,pass,cpus,workload,connections,pipeline,
#                                 published,delivered,seconds,rate,p50_ms,p99_ms
#                                 where rate is the messages delivered to
#                                 subscribers a second and the latencies run from
#                                 the publisher's write to the last subscriber's
#                                 read, and pubsub-limited.csv has the
#                                 client_work_fraction and client_limited of each
#                                 sample as above, except that a subscriber
#                                 thread's work is its reads that returned data
#                                 and their parsing, since one scan polls many
#                                 sockets. A line whose server answers
#                                 SUBSCRIBE with an unknown-command error is
#                                 skipped for the workload, except firn, which
#                                 must support it. With PERF naming a perf
#                                 executable, each firn line's server, after
#                                 all its measured runs of a workload in pass 1,
#                                 runs the workload once more at each depth
#                                 under perf record, unmeasured, and keeps each
#                                 flat profile as profile-<line>-<cpus>-
#                                 <workload>-<connections>-<depth>.txt.
#                                 Redis 7.2.16 is required,
#                                 WORKLOAD_OPTIONS accepts --warmup-seconds,
#                                 --value-size (default 64) and --window, and the
#                                 default lines are Redis and firn.
#                                 summary.py reads these files.
#                                 Opt-in zunionstore, zinterstore and zmpop
#                                 measure the sorted-set commands of item 171
#                                 (research/investigations/firn/
#                                 zset-algebra-bench.md): every connection keeps
#                                 each depth of WORKLOAD_DEPTHS (default 16 1)
#                                 commands unanswered, over sets written before
#                                 the run. zunionstore and zinterstore run once
#                                 for each source layout, shared (every
#                                 connection reads one pair of 1000-member sets)
#                                 and per-connection (a pair each), and are
#                                 named zunionstore-shared and so on in the
#                                 files; zmpop pops from two of 100 keys of
#                                 --prefill members (default 200000) and a
#                                 reply with no member fails the run.
#                                 WORKLOAD_OPTIONS accepts --prefill and
#                                 --pop-count (default 1); WORKLOAD_SECONDS
#                                 sizes the run the prefill must outlast.
#                                 zset.csv has line,pass,cpus,workload,
#                                 connections,pipeline,requests,seconds,rate,
#                                 p50_ms,p99_ms, where requests and rate count
#                                 commands and the latencies are a batch's,
#                                 and zset-limited.csv the same
#                                 client_work_fraction columns as
#                                 pubsub-limited.csv; summary.py zset judges
#                                 them. Redis 7.2.16 is required.
#                                 Opt-in scan-set, scan-hash and scan-zset
#                                 measure SSCAN, HSCAN and ZSCAN: the client
#                                 fills one collection of 10000 members (a set,
#                                 a hash, a sorted set) and each of
#                                 WORKLOAD_CONNECTIONS connections (default 50)
#                                 keeps each depth of WORKLOAD_DEPTHS (default
#                                 16 1) cursor chains in flight, every chain
#                                 following COUNT 100 from cursor 0 to cursor 0
#                                 and starting again. Every chain must receive
#                                 each member exactly once or the run fails; a
#                                 server that answers with an unknown-command
#                                 error is skipped, except firn. scan.csv has
#                                 line,pass,cpus,workload,connections,pipeline,
#                                 calls,members,seconds,rate,p50_ms,p99_ms
#                                 where rate is the members the replies carried
#                                 a second and the latencies are one cursor
#                                 call's; its client_work_fraction and
#                                 client_limited are in pubsub-limited.csv
#                                 under the same pipeline column. Redis 7.2.16
#                                 is required, WORKLOAD_OPTIONS accepts
#                                 --warmup-seconds (default 5), and the default
#                                 lines are Redis and firn.
#                                 Where /proc/stat exists, workload-limited.csv has
#                                 line,pass,cpus,workload,connections,
#                                 client_busy_mean,client_work_fraction,
#                                 client_limited per sample. client_work_fraction
#                                 is the client's own accounting (loop time in
#                                 scans that moved bytes or finished a request,
#                                 over all loop time, from --client-work-file) and
#                                 alone sets client_limited (1 above 0.90).
#                                 client_busy_mean is the /proc/stat busy mean
#                                 over the client CPUs, recorded only: the
#                                 spinning client keeps its CPUs busy anyway.
#                                 Nonempty WORKLOAD_SERVERS selects, in order,
#                                 reference redis-latest firn valkey valkey-io
#                                 dragonfly garnet valkey-latest valkey-io-latest
#                                 dragonfly-latest garnet-latest (no duplicates);
#                                 every selected line omits AOF and absent
#                                 competitors are skipped. A name ending in
#                                 -latest is the newest stable release of its
#                                 project, REDIS_LATEST, VALKEY_LATEST,
#                                 DRAGONFLY_LATEST and GARNET_LATEST naming the
#                                 servers (latest.sh builds or extracts them).
#                                 firn/dragonfly/garnet use the current CPU
#                                 count. With WORKLOAD_IMAGES, selecting firn
#                                 expands every IMAGES entry, including twins,
#                                 beside the selected competitors. Without a
#                                 selector, image behavior stays as above;
#                                 without images, handshake/client-list default
#                                 to reference and firn at the current count.
#
# firn is built with the options FIRN_LINK names, --full-lto when it is unset;
# the records before the quick mode built it with none. The redis-bench
# workflow (.github/workflows/redis-bench.yml) runs compare as the engine's
# declared measurement on the NUC, and scale and workloads on the owner's
# i9-14900K.
#
# BASELINE_ROOT, when set, is a worktree of the revision before expiry with its
# compiler built; its subset is measured as the baseline lines of Experiment 8.
# DRAGONFLY and GARNET name those servers' executables; the suite skips a line
# whose executable is absent and says so. FIRN_BASELINE, when set, names
# another firn executable, such as one built from an earlier revision, which
# the suite measures as the firn-base lines beside firn. Its base row, and
# every IMAGES stem (a -twin uses its stem), must have exactly one row in
# REVISIONS_FILE (default OUT/revisions.csv): revision,name,commit,pin,invocation.
# invocation is config when the built source has firn/server/config.wf, otherwise
# positional; an optional sixth column holds kept-image provenance. This
# checkout records its own built source as firn; standalone
# callers supplying images or FIRN_BASELINE must provide their source records.
#
# Placement reads Linux topology under SYSFS_ROOT (default /sys), preferring
# performance cores from Intel hybrid CPU lists or the highest cpu_capacity.
# Without hybrid information it uses all cores. In CPU-number order it takes
# one thread per physical core, leaving core_id 0 for the OS and runner.
# Servers take the first n cores and clients the next cores, capped to those
# remaining; neither side shares a physical core with the other. On the
# native 14900K this gives server 2,4 and client 6,8,10,12,14 for n=2 with
# up to 16 client threads requested. SERVER_CPU_LIST and CLIENT_CPU_LIST,
# when set and not empty, override the respective lists (CPU numbers or
# ranges, comma-separated), which may then name any online CPU, core_id 0
# included. The server list must contain exactly n CPUs and may name both
# threads of a physical core, so n counts logical CPUs; no client CPU may
# share a physical core with a server CPU. The client thread count is the
# client list's length. Each selected placement is recorded once per mode,
# also in host.txt when present, with each CPU's core class (cpu:P for a
# performance core, cpu:E for an efficiency core, cpu:- when the host has no
# hybrid topology). The class is recorded, never enforced: keeping the shape of
# the owner's placement (servers on P-cores, clients on E-cores) is the
# dispatcher's job through the CPU lists, because hosts without a hybrid
# topology must still run. Nothing else should run on the host meanwhile.
set -e
# One argument constructor for both source generations. The remaining arguments
# are a command prefix, including exec at production call sites: the registered
# subshell becomes the server itself, with no intervening shell process.
firn_command() {
    firn_invocation=$1 firn_port=$2 firn_aof=$3 firn_filename=$4
    firn_clients=$5 firn_idle=$6 firn_bind=$7
    shift 7
    case $firn_aof in yes|no) ;; *) echo "invalid firn AOF setting: $firn_aof" >&2; return 1 ;; esac
    case $firn_invocation in
        positional)
            if [ "$firn_aof" = no ]; then firn_filename=-; fi
            set -- "$@" "$firn_port" "$firn_clients" "$firn_filename" "$firn_idle"
            ;;
        config)
            set -- "$@" --port "$firn_port" --firn-clients "$firn_clients" --appendonly "$firn_aof"
            if [ "$firn_aof" = yes ]; then set -- "$@" --appendfilename "$firn_filename"; fi
            set -- "$@" --timeout "$firn_idle"
            ;;
        *) echo "invalid firn invocation: $firn_invocation" >&2; return 1 ;;
    esac
    if [ -n "$firn_bind" ]; then set -- "$@" --bind "$firn_bind"; fi
    "$@"
}

invocation_selftest() (
    # Render each argument as a shell literal, preserving argument boundaries.
    render_command() {
        render_separator=
        for render_arg do
            printf "%s'" "$render_separator"
            while :; do
                case $render_arg in
                    *"'"*)
                        printf "%s'\\''" "${render_arg%%\'*}"
                        render_arg=${render_arg#*\'}
                        ;;
                    *) printf "%s'" "$render_arg"; break ;;
                esac
            done
            render_separator=' '
        done
        printf '\n'
    }
    check_command() {
        expected=$1
        shift
        actual=$(firn_command "$@" render_command exec taskset -c 2,4 '/tmp/firn image')
        if [ "$actual" != "$expected" ]; then
            printf 'invocation-selftest: expected %s, got %s\n' "$expected" "$actual" >&2
            exit 1
        fi
        printf '%s\n' "$actual"
    }
    check_command "'exec' 'taskset' '-c' '2,4' '/tmp/firn image' '6380' '17' '-' '23'" \
        positional 6380 no 'file with spaces.aof' 17 23 ''
    check_command "'exec' 'taskset' '-c' '2,4' '/tmp/firn image' '6380' '17' 'file with spaces.aof' '23' '--bind' '127.0.0.1'" \
        positional 6380 yes 'file with spaces.aof' 17 23 127.0.0.1
    check_command "'exec' 'taskset' '-c' '2,4' '/tmp/firn image' '--port' '6380' '--firn-clients' '17' '--appendonly' 'no' '--timeout' '23' '--bind' '127.0.0.1'" \
        config 6380 no 'file with spaces.aof' 17 23 127.0.0.1
    check_command "'exec' 'taskset' '-c' '2,4' '/tmp/firn image' '--port' '6380' '--firn-clients' '17' '--appendonly' 'yes' '--appendfilename' 'file with spaces.aof' '--timeout' '23'" \
        config 6380 yes 'file with spaces.aof' 17 23 ''
    if firn_command unknown 6380 no ignored 17 23 '' render_command >/dev/null 2>&1; then
        echo 'invocation-selftest: accepted unknown invocation' >&2
        exit 1
    fi
    if firn_command config 6380 unknown ignored 17 23 '' render_command >/dev/null 2>&1; then
        echo 'invocation-selftest: accepted unknown AOF setting' >&2
        exit 1
    fi
    echo 'invocation-selftest: passed'
)

if [ "${1:-}" = invocation-selftest ]; then
    invocation_selftest
    exit 0
fi

# The workflow passes an empty WF_SCHED_REPORT when its input is off; unset
# it so firn runs exactly as it does without the variable.
[ -n "${WF_SCHED_REPORT:-}" ] || unset WF_SCHED_REPORT

# Python already serves the workload checks and measurement session helpers;
# use it here to parse sysfs CPU ranges and sibling sets without shell eval.
# Exit 2 means this CPU count leaves too few physical cores; callers that
# sweep counts skip it. Invalid topology or overrides fail with exit 1.
placement() {
    python3 - "${SYSFS_ROOT:-/sys}" "$1" "$2" <<'PY'
import os
from pathlib import Path
import re
import sys

def cpu_list(text):
    result = []
    for part in text.strip().split(","):
        if not re.fullmatch(r"[0-9]+(?:-[0-9]+)?", part):
            raise ValueError(f"invalid CPU list: {text!r}")
        bounds = [int(x) for x in part.split("-")]
        first, last = bounds[0], bounds[-1]
        if last < first:
            raise ValueError(f"invalid CPU range: {part}")
        result.extend(range(first, last + 1))
    if len(set(result)) != len(result):
        raise ValueError(f"duplicate CPU in list: {text!r}")
    return result

def choose():
    root = Path(sys.argv[1])
    n, requested = map(int, sys.argv[2:])
    if n < 1 or requested < 1:
        raise ValueError("server and client CPU counts must be positive")
    # An empty override, as the workflow passes for an empty input, is unset.
    overrides = {key: cpu_list(os.environ[key]) for key in
                 ("SERVER_CPU_LIST", "CLIENT_CPU_LIST") if os.environ.get(key)}
    if "SERVER_CPU_LIST" in overrides and len(overrides["SERVER_CPU_LIST"]) != n:
        raise ValueError(f"SERVER_CPU_LIST must contain exactly {n} CPUs")

    base = root / "devices/system/cpu"
    online_path = base / "online"
    online = set(cpu_list(online_path.read_text())) if online_path.exists() else None
    cores, core_ids, capacities = {}, {}, {}
    for path in base.glob("cpu[0-9]*"):
        if not re.fullmatch(r"cpu[0-9]+", path.name):
            continue
        cpu = int(path.name[3:])
        if online is not None and cpu not in online:
            continue
        if (path / "online").exists() and (path / "online").read_text().strip() == "0":
            continue
        topology = path / "topology"
        core_ids[cpu] = int((topology / "core_id").read_text())
        siblings = topology / "thread_siblings_list"
        if not siblings.exists():
            siblings = topology / "core_cpus_list"
        if siblings.exists():
            cores[cpu] = ("siblings", tuple(sorted(cpu_list(siblings.read_text()))))
        else:
            # core_id is scoped to a package on multi-socket hosts.
            cores[cpu] = ("core", int((topology / "physical_package_id").read_text()), core_ids[cpu])
        capacity = path / "cpu_capacity"
        if capacity.exists():
            capacities[cpu] = int(capacity.read_text())
    if not cores:
        raise ValueError(f"no online CPU topology under {base}")

    source = "fallback"
    candidates = set(cores)
    performance = root / "devices/cpu_core/cpus"
    efficiency = root / "devices/cpu_atom/cpus"
    # Core class of every online CPU for the record: P, E, or - when the host
    # has no hybrid topology. It is recorded, never enforced (see the header).
    core_class = {cpu: "-" for cpu in cores}
    if performance.exists():
        performance_cpus = set(cpu_list(performance.read_text()))
        candidates &= performance_cpus
        source = "hybrid"
        core_class = {cpu: "P" if cpu in performance_cpus else "E" for cpu in cores}
    elif efficiency.exists():
        efficiency_cpus = set(cpu_list(efficiency.read_text()))
        candidates -= efficiency_cpus
        source = "hybrid"
        core_class = {cpu: "E" if cpu in efficiency_cpus else "P" for cpu in cores}
    elif len(capacities) == len(cores) and len(set(capacities.values())) > 1:
        candidates = {cpu for cpu in cores if capacities[cpu] == max(capacities.values())}
        source = "hybrid"
        core_class = {cpu: "P" if cpu in candidates else "E" for cpu in cores}
    # Representatives are ordered by logical CPU number, one per physical
    # core. Do not fill a large request with second threads or efficiency cores.
    representatives, seen = [], set()
    for cpu in sorted(candidates):
        if core_ids[cpu] != 0 and cores[cpu] not in seen:
            representatives.append(cpu)
            seen.add(cores[cpu])

    # Automatic servers are one thread per physical core; an explicit server
    # list may name both threads of a core, so that n counts logical CPUs.
    servers = overrides.get("SERVER_CPU_LIST", representatives[:n])
    if any(cpu not in cores for cpu in servers):
        raise ValueError("SERVER_CPU_LIST names a CPU without online topology")
    if len(servers) < n:
        print(f"skip,{n} server CPUs,only {len(representatives)} eligible physical cores", file=sys.stderr)
        return 2
    occupied = {cores[cpu] for cpu in servers}
    # Clients may use both threads of every eligible core the servers do not
    # occupy: a client thread never shares a physical core with a server.
    remaining = [cpu for cpu in sorted(candidates)
                 if core_ids[cpu] != 0 and cores[cpu] not in occupied]
    clients = overrides.get("CLIENT_CPU_LIST", remaining[:requested])
    if any(cpu not in cores for cpu in clients):
        raise ValueError("CLIENT_CPU_LIST names a CPU without online topology")
    if any(cores[cpu] in occupied for cpu in clients):
        raise ValueError("CLIENT_CPU_LIST overlaps a server physical core (including siblings)")
    if not clients:
        print(f"skip,{n} server CPUs,no distinct client core remains", file=sys.stderr)
        return 2
    if "CLIENT_CPU_LIST" not in overrides and len(clients) < requested:
        print(f"warning,placement,requested {requested} client threads,only {len(clients)} client CPUs remain; using {len(clients)}", file=sys.stderr)
    if overrides:
        source = "override"
    classes = [",".join(f"{cpu}:{core_class[cpu]}" for cpu in cpus) for cpus in (servers, clients)]
    print(",".join(map(str, servers)), ",".join(map(str, clients)), len(clients), source, *classes)
    return 0

try:
    sys.exit(choose())
except (OSError, ValueError) as error:
    print(f"placement: {error}", file=sys.stderr)
    sys.exit(1)
PY
}

# Assign lists in the calling shell; print each configuration once, even when
# suite switches between the same counts on successive passes.
placements_seen=
select_placement() {
    if placement_result=$(placement "$1" "$2"); then
        set -- $placement_result
        SERVER_CPUS=$1
        CLIENT_CPUS=$2
        CLIENT_THREADS=$3
        placement_record="placement,server=$1,client=$2,threads=$3,source=$4,server_class=$5,client_class=$6"
        case "|$placements_seen|" in
            *"|$placement_record|"*) ;;
            *)
                echo "$placement_record"
                if [ -f "$OUT/host.txt" ]; then
                    echo "$placement_record" >>"$OUT/host.txt"
                fi
                placements_seen="${placements_seen:+$placements_seen|}$placement_record"
                ;;
        esac
    else
        return "$?"
    fi
}

# A sweep skips unsupported counts, but must never hide a bad override.
placement_for_count() {
    placement_status=0
    select_placement "$1" "$2" || placement_status=$?
    case $placement_status in
        0) return 0 ;;
        2) return 1 ;;
        *) exit "$placement_status" ;;
    esac
}

# The busy fraction of each server and client CPU between two copies of
# /proc/stat, <before> <after> <server CPUs> <client CPUs>: of the ticks a
# CPU's line counts from user through steal (guest time is already inside
# user and nice), those neither idle nor iowait, and of them the user share
# (user and nice) and the kernel share (system, irq and softirq), since a
# thread spinning through sched_yield shows as kernel time. Prints
# cpu,role,busy,user,system for each CPU of the two comma-separated lists in
# turn; a list may be empty.
cpu_busy() {
    python3 - "$@" <<'PY'
import sys

def ticks(path):
    result = {}
    with open(path) as stat:
        for line in stat:
            fields = line.split()
            if fields and fields[0].startswith("cpu") and fields[0] != "cpu":
                values = [int(x) for x in fields[1:9]]
                result[int(fields[0][3:])] = values + [0] * (8 - len(values))
    return result

try:
    before, after = ticks(sys.argv[1]), ticks(sys.argv[2])
    lists = (("server", sys.argv[3]), ("client", sys.argv[4]))
    for role, cpus in lists:
        for cpu in (int(x) for x in cpus.split(",") if x):
            if cpu not in before or cpu not in after:
                raise ValueError(f"/proc/stat has no line for cpu{cpu}")
            delta = [a - b for a, b in zip(after[cpu], before[cpu])]
            total = sum(delta)
            if total <= 0:
                raise ValueError(f"cpu{cpu} counted no ticks between the two reads")
            busy = (total - delta[3] - delta[4]) / total
            user = (delta[0] + delta[1]) / total
            system = (delta[2] + delta[5] + delta[6]) / total
            print(f"{cpu},{role},{busy:.4f},{user:.4f},{system:.4f}")
except (OSError, ValueError) as error:
    print(f"cpu-busy: {error}", file=sys.stderr)
    sys.exit(1)
PY
}

# Whether a sample was limited by its client, from cpu_busy's output in <file>
# (the OS busy fraction; workloads mode uses work_limited instead):
# prints the mean busy fraction over the client CPUs and 1 when it is above
# 0.90 (the owner's client-limited line, and a sample at exactly 0.90 is not
# limited), else 0. Such a cell only requires firn not to fall behind.
client_limited() {
    awk -F, '$2 == "client" { sum += $3; count++ }
        END {
            if (count == 0) { print "client_limited: no client CPU" > "/dev/stderr"; exit 1 }
            mean = sum / count
            printf "%.4f,%d\n", mean, (sprintf("%.4f", mean) + 0 > 0.9) ? 1 : 0
        }' "$1"
}

# Whether a workload sample was limited by its client, from the client's own
# accounting: <file> holds client_work_fraction, the share of the workload
# client's loop time spent in scans that moved bytes or finished a request. The
# workload client spins between scans, so /proc/stat shows its CPUs fully busy
# whatever the server does. Prints the fraction and 1 when it is above 0.90 (a
# sample at exactly 0.90 is not limited), else 0.
work_limited() {
    awk 'NR == 1 && NF == 1 && $1 ~ /^[0-9.]+$/ {
            printf "%.4f,%d\n", $1, (sprintf("%.4f", $1) + 0 > 0.9) ? 1 : 0; ok = 1 }
        END { if (!ok) { print "work_limited: no client_work_fraction" > "/dev/stderr"; exit 1 } }' "$1"
}

# The CPU a profiler runs on: the lowest online CPU outside <server CPUs> and
# <client CPUs>, from the CPU lines of the copy of /proc/stat in <file>, which
# lists the online CPUs. Fails when no online CPU is left.
profiler_cpu_of() {
    awk -v servers="$2" -v clients="$3" '
        BEGIN {
            n = split(servers "," clients, used, ",")
            for (i = 1; i <= n; i++) if (used[i] != "") taken[used[i] + 0] = 1
        }
        $1 ~ /^cpu[0-9]+$/ {
            cpu = substr($1, 4) + 0
            if (!(cpu in taken) && (!found || cpu < lowest)) { lowest = cpu; found = 1 }
        }
        END {
            if (!found) {
                print "profiler_cpu_of: no online CPU outside the server and client CPUs" > "/dev/stderr"
                exit 1
            }
            print lowest
        }' "$1"
}

placement_selftest() (
    fixture=$(mktemp -d)
    trap 'rm -rf "$fixture"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    export SYSFS_ROOT="$fixture/sys"
    unset SERVER_CPU_LIST CLIENT_CPU_LIST
    fixture_cpu() {
        topology="$SYSFS_ROOT/devices/system/cpu/cpu$1/topology"
        mkdir -p "$topology"
        echo "$2" >"$topology/core_id"
        echo "$3" >"$topology/thread_siblings_list"
    }
    expect_placement() {
        actual=$(placement "$1" "$2" 2>"$fixture/stderr" | cut -d' ' -f1-4)
        [ "$actual" = "$3" ] || {
            echo "placement-selftest: expected '$3', got '$actual'" >&2
            exit 1
        }
    }
    # The core classes, fields 5 and 6 of the placement output.
    expect_classes() {
        actual=$(placement "$1" "$2" 2>"$fixture/stderr" | cut -d' ' -f5-6)
        [ "$actual" = "$3" ] || {
            echo "placement-selftest: expected classes '$3', got '$actual'" >&2
            exit 1
        }
    }
    expect_failure() {
        status=0
        placement "$1" "$2" >"$fixture/stdout" 2>"$fixture/stderr" || status=$?
        [ "$status" = "$3" ] && grep -q "$4" "$fixture/stderr" || {
            echo "placement-selftest: expected exit $3 and '$4'" >&2
            exit 1
        }
    }
    # Native 14900K: adjacent SMT pairs on eight P-cores, then 16 E-cores.
    cpu=0
    while [ "$cpu" -lt 32 ]; do
        if [ "$cpu" -lt 16 ]; then
            first=$((cpu / 2 * 2))
            fixture_cpu "$cpu" "$((cpu / 2))" "$first,$((first + 1))"
        else
            fixture_cpu "$cpu" "$((cpu - 8))" "$cpu"
        fi
        cpu=$((cpu + 1))
    done
    mkdir -p "$SYSFS_ROOT/devices/cpu_core" "$SYSFS_ROOT/devices/cpu_atom"
    echo 0-15 >"$SYSFS_ROOT/devices/cpu_core/cpus"
    echo 16-31 >"$SYSFS_ROOT/devices/cpu_atom/cpus"
    expect_placement 1 16 '2 4,5,6,7,8,9,10,11,12,13,14,15 12 hybrid'
    grep -q 'requested 16 client threads,only 12' "$fixture/stderr"
    expect_placement 2 16 '2,4 6,7,8,9,10,11,12,13,14,15 10 hybrid'
    expect_placement 4 16 '2,4,6,8 10,11,12,13,14,15 6 hybrid'
    expect_classes 2 16 '2:P,4:P 6:P,7:P,8:P,9:P,10:P,11:P,12:P,13:P,14:P,15:P'
    expect_failure 7 16 2 'no distinct client core'
    expect_failure 8 16 2 'only 7 eligible physical cores'
    SERVER_CPU_LIST=2,4 CLIENT_CPU_LIST=10,12 expect_placement 2 16 '2,4 10,12 2 override'
    # Empty overrides, as the workflow passes for empty inputs, are unset.
    SERVER_CPU_LIST= CLIENT_CPU_LIST= expect_placement 2 16 '2,4 6,7,8,9,10,11,12,13,14,15 10 hybrid'
    SERVER_CPU_LIST=2 expect_failure 2 16 1 'exactly 2 CPUs'
    SERVER_CPU_LIST=0-15 CLIENT_CPU_LIST=16-31 expect_failure 8 16 1 'exactly 8 CPUs'
    SERVER_CPU_LIST=32 expect_failure 1 16 1 'SERVER_CPU_LIST names a CPU without'
    CLIENT_CPU_LIST=32 expect_failure 1 16 1 'CLIENT_CPU_LIST names a CPU without'
    # A CPU twice in one list would pin two workers to one CPU.
    SERVER_CPU_LIST=2,2 expect_failure 2 16 1 'duplicate CPU in list'
    SERVER_CPU_LIST=2,4 CLIENT_CPU_LIST=10,10 expect_failure 2 16 1 'duplicate CPU in list'
    # The record carries each CPU's class, so a swapped placement shows.
    SERVER_CPU_LIST=0,2,4,6,8,10,12,14 CLIENT_CPU_LIST=16-19 expect_classes 8 4 \
        '0:P,2:P,4:P,6:P,8:P,10:P,12:P,14:P 16:E,17:E,18:E,19:E'
    SERVER_CPU_LIST=16,17 CLIENT_CPU_LIST=2,4 expect_classes 2 2 '16:E,17:E 2:P,4:P'
    # An explicit server list may name core_id 0 and both threads of a core.
    SERVER_CPU_LIST=2,3 expect_placement 2 16 '2,3 4,5,6,7,8,9,10,11,12,13,14,15 12 override'
    SERVER_CPU_LIST=0,2,4,6,8,10,12,14 CLIENT_CPU_LIST=16-31 expect_placement 8 16 \
        '0,2,4,6,8,10,12,14 16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31 16 override'
    SERVER_CPU_LIST=0-15 CLIENT_CPU_LIST=16-31 expect_placement 16 16 \
        '0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15 16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31 16 override'
    SERVER_CPU_LIST=2 CLIENT_CPU_LIST=3 expect_failure 1 16 1 'including siblings'
    SERVER_CPU_LIST=0,2,4,6,8,10,12,14 CLIENT_CPU_LIST=15-31 expect_failure 8 16 1 'including siblings'
    SERVER_CPU_LIST=2 expect_placement 1 2 '2 4,5 2 override'
    CLIENT_CPU_LIST=10,12 expect_placement 2 16 '2,4 10,12 2 override'
    # cpu_capacity supplies the same hybrid classification without PMU lists.
    rm -rf "$SYSFS_ROOT/devices/cpu_core" "$SYSFS_ROOT/devices/cpu_atom"
    cpu=0
    while [ "$cpu" -lt 32 ]; do
        capacity=512
        [ "$cpu" -ge 16 ] || capacity=1024
        echo "$capacity" >"$SYSFS_ROOT/devices/system/cpu/cpu$cpu/cpu_capacity"
        cpu=$((cpu + 1))
    done
    expect_placement 2 16 '2,4 6,7,8,9,10,11,12,13,14,15 10 hybrid'
    CLIENT_CPU_LIST=16,17 expect_classes 2 2 '2:P,4:P 16:E,17:E'
    # Non-hybrid four-core SMT host: second threads are numbered after firsts.
    rm -rf "$SYSFS_ROOT"
    cpu=0
    while [ "$cpu" -lt 8 ]; do
        core=$((cpu % 4))
        fixture_cpu "$cpu" "$core" "$core,$((core + 4))"
        cpu=$((cpu + 1))
    done
    expect_placement 1 16 '1 2,3,6,7 4 fallback'
    expect_placement 2 16 '1,2 3,7 2 fallback'
    expect_failure 3 16 2 'no distinct client core'
    expect_classes 2 16 '1:-,2:- 3:-,7:-'
    # Equal capacities are not hybrid information; core_cpus_list is accepted.
    cpu=0
    while [ "$cpu" -lt 8 ]; do
        path="$SYSFS_ROOT/devices/system/cpu/cpu$cpu"
        mv "$path/topology/thread_siblings_list" "$path/topology/core_cpus_list"
        echo 1024 >"$path/cpu_capacity"
        cpu=$((cpu + 1))
    done
    expect_placement 2 16 '1,2 3,7 2 fallback'
    echo 0-2,4-6 >"$SYSFS_ROOT/devices/system/cpu/online"
    expect_placement 1 16 '1 2,6 2 fallback'
    # cpu_busy: cpu0 300 user and 100 system of 1000 ticks; cpu1 idle; cpu2
    # 50 user (40 of them guest) and 40 iowait of 100.
    printf 'cpu  110 0 50 1930 10 0 0 0 0 0\ncpu0 100 0 50 850 0 0 0 0 0 0\ncpu1 0 0 0 1000 0 0 0 0 0 0\ncpu2 10 0 0 80 10 0 0 0 0 0\n' >"$fixture/stat-before"
    printf 'cpu  460 0 150 3540 50 0 0 0 40 0\ncpu0 400 0 150 1450 0 0 0 0 0 0\ncpu1 0 0 0 2000 0 0 0 0 0 0\ncpu2 60 0 0 90 50 0 0 0 40 0\n' >"$fixture/stat-after"
    actual=$(cpu_busy "$fixture/stat-before" "$fixture/stat-after" 0 1,2 | tr '\n' ' ')
    [ "$actual" = '0,server,0.4000,0.3000,0.1000 1,client,0.0000,0.0000,0.0000 2,client,0.5000,0.5000,0.0000 ' ] || {
        echo "placement-selftest: cpu_busy gave '$actual'" >&2
        exit 1
    }
    # client_limited: two client CPUs of 1000 ticks each, busy 905 and 900
    # (mean 0.9025, limited), 895 and 900 (0.8975, not), 900 and 900 (exactly
    # 0.90, not). The server CPU is idle and must not count.
    printf 'cpu0 0 0 0 0 0 0 0 0\ncpu1 0 0 0 0 0 0 0 0\ncpu2 0 0 0 0 0 0 0 0\n' >"$fixture/limit-before"
    for pair in '905 900 0.9025,1' '895 900 0.8975,0' '900 900 0.9000,0'; do
        set -- $pair
        printf 'cpu0 0 0 0 1000 0 0 0 0\ncpu1 %s 0 0 %s 0 0 0 0\ncpu2 %s 0 0 %s 0 0 0 0\n' \
            "$1" "$((1000 - $1))" "$2" "$((1000 - $2))" >"$fixture/limit-after"
        cpu_busy "$fixture/limit-before" "$fixture/limit-after" 0 1,2 >"$fixture/limit-busy"
        actual=$(client_limited "$fixture/limit-busy")
        [ "$actual" = "$3" ] || {
            echo "placement-selftest: client_limited gave '$actual' for busy $1 $2, expected '$3'" >&2
            exit 1
        }
    done
    # work_limited: the fraction decides, above 0.90 only; a missing file or a
    # non-number is an error.
    for pair in '0.9100 0.9100,1' '0.9000 0.9000,0' '0.2500 0.2500,0'; do
        set -- $pair
        echo "$1" >"$fixture/work"
        actual=$(work_limited "$fixture/work")
        [ "$actual" = "$2" ] || {
            echo "placement-selftest: work_limited gave '$actual' for $1, expected '$2'" >&2
            exit 1
        }
    done
    echo junk >"$fixture/work"
    if work_limited "$fixture/work" >/dev/null 2>&1; then
        echo "placement-selftest: work_limited accepted a non-number" >&2
        exit 1
    fi
    status=0
    cpu_busy "$fixture/stat-before" "$fixture/stat-after" 0 3 >/dev/null 2>"$fixture/stderr" || status=$?
    [ "$status" = 1 ] && grep -q 'no line for cpu3' "$fixture/stderr" || {
        echo "placement-selftest: cpu_busy accepted a CPU /proc/stat lacks" >&2
        exit 1
    }
    # The profiler's CPU, from a 32-CPU /proc/stat: servers 2,4 and clients
    # 16-31 leave CPU 0 to the profiler.
    {
        printf 'cpu  0 0 0 3200 0 0 0 0 0 0\n'
        cpu=0
        while [ "$cpu" -lt 32 ]; do
            printf 'cpu%s 0 0 0 100 0 0 0 0 0 0\n' "$cpu"
            cpu=$((cpu + 1))
        done
        printf 'intr 0\nctxt 0\n'
    } >"$fixture/stat32"
    clients=$(seq -s, 16 31)
    actual=$(profiler_cpu_of "$fixture/stat32" 2,4 "$clients")
    [ "$actual" = 0 ] || {
        echo "placement-selftest: the profiler's CPU was '$actual', expected 0" >&2
        exit 1
    }
    # Only one CPU left: it is the profiler's. None left: a failure.
    actual=$(profiler_cpu_of "$fixture/stat32" "$(seq -s, 0 6)" "$(seq -s, 8 31)")
    [ "$actual" = 7 ] || {
        echo "placement-selftest: the lone remaining CPU was '$actual', expected 7" >&2
        exit 1
    }
    status=0
    profiler_cpu_of "$fixture/stat32" "$(seq -s, 0 15)" "$clients" >/dev/null 2>"$fixture/stderr" || status=$?
    [ "$status" = 1 ] && grep -q 'no online CPU outside' "$fixture/stderr" || {
        echo "placement-selftest: profiler_cpu_of accepted a machine with no CPU left" >&2
        exit 1
    }
    # The roles of cpu_busy's two lists.
    cpu_busy "$fixture/stat-before" "$fixture/stat-after" 0 1,2 >"$fixture/roles"
    [ "$(grep -c ',server,' "$fixture/roles")" = 1 ] && [ "$(grep -c ',client,' "$fixture/roles")" = 2 ] || {
        echo "placement-selftest: cpu_busy did not name the roles of its two lists" >&2
        exit 1
    }
    echo 'placement-selftest: passed'
)

if [ "${1:-}" = placement-selftest ]; then
    placement_selftest
    exit 0
fi

# The slice of a measurement that compare runs, and its test. These come before
# the dispatch of the self-tests, which stand in for the functions of the
# server and the client that are defined later.

# The start and verify argument of a compare line: its image.
compare_arg() {
    echo "image-$1"
}

# A setting of the run, in its output and in host.txt.
record_setting() {
    echo "setting,$1"
    if [ -f "$OUT/host.txt" ]; then
        echo "setting,$1" >>"$OUT/host.txt"
    fi
}

# The seconds of a stage of the slice, to phases.csv: phase_begin starts the
# clock and phase_end <stage> writes the stage's row.
phase_begin() {
    phase_began=$(date +%s%N)
}
phase_end() {
    awk -v stage="$1" -v began="$phase_began" -v now="$(date +%s%N)" \
        'BEGIN { printf "%s,%.1f\n", stage, (now - began) / 1e9 }' >>"$OUT/phases.csv"
}

# Every piece of a slice, <test>-<depth>-<cpus>, one to a line: the server CPU
# counts of COMPARE_CPUS, in each of them the tests of COMPARE_TESTS, in each of
# them the depths of COMPARE_DEPTHS.
compare_universe() {
    for universe_cpus in ${COMPARE_CPUS:-1 2}; do
        for universe_test in ${COMPARE_TESTS:-mset get}; do
            for universe_depth in ${COMPARE_DEPTHS:-16 1}; do
                echo "$universe_test-$universe_depth-$universe_cpus"
            done
        done
    done
}

# The pieces the slice measures, in the order of compare_universe: those
# COMPARE_PIECES names, or every piece where it names none. A name that is no
# piece fails.
compare_selected() {
    selected_all=$(compare_universe)
    if [ -z "${COMPARE_PIECES:-}" ]; then
        echo "$selected_all"
        return 0
    fi
    for selected_name in $COMPARE_PIECES; do
        case "
$selected_all
" in
            *"
$selected_name
"*) ;;
            *)
                echo "compare: no piece named $selected_name; the pieces are: $(echo $selected_all)" >&2
                return 1
                ;;
        esac
    done
    echo "$selected_all" | while read -r selected_piece; do
        case " $COMPARE_PIECES " in
            *" $selected_piece "*) echo "$selected_piece" ;;
        esac
    done
}

# Places the server and the client CPUs for <server CPUs>, as many client
# threads as the host has CPUs left, at most 16.
compare_place() {
    place_clients=$(($(nproc) - $1))
    [ "$place_clients" -ge 1 ] || place_clients=1
    [ "$place_clients" -le 16 ] || place_clients=16
    placement_for_count "$1" "$place_clients" || {
        echo "compare: no placement for $1 server CPUs" >&2
        return 1
    }
}

# One client run of a piece against the started server, <name> <round> <piece>
# <requests>: its row of measurement.csv, with the run's seconds, and, with
# cpu_record set, its rows of compare-limited.csv and compare-cpu.csv.
compare_sample() {
    sample_rest=${3%-*}
    sample_cpus=${3##*-}
    sample_depth=${sample_rest##*-}
    sample_test=${sample_rest%-*}
    sample=$(compare_client "$sample_test" "$sample_depth" "$4") || return 1
    IFS=, read -r sample_rate sample_us sample_p50 sample_p99 <<SAMPLE
$sample
SAMPLE
    case $sample_rate,$sample_p99 in
        [0-9]*,[0-9]*) ;;
        *)
            echo "compare: $3 gave no reading: '$sample'" >&2
            return 1
            ;;
    esac
    read -r sample_begin sample_end <"$OUT/compare-times" || return 1
    awk -v row="$1,$2,$3" -v b="$sample_begin" -v e="$sample_end" -v rate="$sample_rate" -v p99="$sample_p99" \
        'BEGIN { printf "%s,%.3f,%s,%s\n", row, (e - b) / 1e9, rate, p99 }' >>"$OUT/measurement.csv"
    if [ -n "$cpu_record" ]; then
        cpu_busy "$OUT/compare-stat-before" "$OUT/compare-stat-after" "$SERVER_CPUS" "$CLIENT_CPUS" >"$OUT/compare-busy" || return 1
        sample_limited=$(client_limited "$OUT/compare-busy") || return 1
        echo "$1,$2,$3,$sample_limited" >>"$OUT/compare-limited.csv"
        awk -v key="$1,$2,$3" '{ print key "," $0 }' "$OUT/compare-busy" >>"$cpu_record"
    fi
}

# The profiler's runs, after the rounds of a slice: on each server CPU count of
# the pieces, each image under perf record for the profile list's tests, and
# with PERF_C2C set under perf c2c too. The size of each run is its piece's.
compare_profile() {
    for n in $counts; do
        compare_place "$n" || return 1
        PERF_CPU=$(profiler_cpu_of "${PROC_STAT:-/proc/stat}" "$SERVER_CPUS" "$CLIENT_CPUS") || return 1
        record_setting "profiler-cpu=$PERF_CPU,cpus=$n"
        echo "${COMPARE_PROFILE:-mset 16}" | tr ';' '\n' >"$OUT/compare-profile-list"
        while read -r ptest pdepth; do
            test -n "$ptest" || continue
            requests=$(awk -v piece="$ptest-$pdepth-$n" '$1 == piece { print $2 }' "$OUT/compare-sizes-$n")
            test -n "$requests" || { echo "skip,profile,$ptest $pdepth not measured on $n server CPUs"; continue; }
            for name in $names; do
                profile_image "$name" "$ptest" "$pdepth" "$requests" || return 1
                # With PERF_C2C set, a second run of the same test records
                # perf c2c's load and store samples, which name the cache
                # lines several cores write and read in turn.
                if [ -n "${PERF_C2C:-}" ]; then
                    start "$(compare_arg "$name")"
                    taskset -c "$PERF_CPU" "$PERF" c2c record -p "$server" -o "$OUT/c2c-$name-$n-$ptest.data" >/dev/null 2>&1 &
                    recorder=$!
                    sleep 1
                    compare_client "$ptest" "$pdepth" "$requests" | sed "s/^/c2c,$name,$n,$ptest,/"
                    kill -INT "$recorder"
                    wait "$recorder" || true
                    stop
                    taskset -c "$PERF_CPU" "$PERF" c2c report -i "$OUT/c2c-$name-$n-$ptest.data" --stdio --full-symbols \
                        >"$OUT/c2c-$name-$n-$ptest.txt" 2>&1 || true
                    rm -f "$OUT/c2c-$name-$n-$ptest.data"
                fi
            done
        done <"$OUT/compare-profile-list"
    done
}

# The slice of a measurement: the rounds COMPARE_FIRST to COMPARE_FIRST +
# COMPARE_ROUNDS - 1 of the pieces compare_selected gives, on the images
# IMAGES names, into measurement.csv and phases.csv (see the header).
compare_slice() {
    first=${COMPARE_FIRST:-1}
    rounds=${COMPARE_ROUNDS:-1}
    seconds=${COMPARE_SECONDS:-3}
    for number in "$first" "$rounds"; do
        case $number in
            ''|*[!0-9]*|0*) echo "COMPARE_FIRST and COMPARE_ROUNDS must be whole numbers above 0, not '$number'" >&2; return 1 ;;
        esac
    done
    case $seconds in
        ''|*[!0-9]*|0*) echo "COMPARE_SECONDS must be a whole number above 0, not '$seconds'" >&2; return 1 ;;
    esac
    compare_selected >"$OUT/compare-pieces" || return 1
    test -s "$OUT/compare-pieces" || { echo "compare: no piece to measure" >&2; return 1; }
    names=
    for pair in $IMAGES; do
        names="$names ${pair%%=*}"
    done
    test -n "$names" || { echo "compare: IMAGES names no image" >&2; return 1; }
    reversed=$(echo $names | tr ' ' '\n' | awk '{ a[NR] = $0 } END { for (i = NR; i > 0; i--) printf "%s ", a[i] }')
    counts=$(awk -F- '!seen[$NF]++ { print $NF }' "$OUT/compare-pieces")
    echo 'side,round,piece,took,rps,p99_ms' >"$OUT/measurement.csv"
    # The workflow has stamped its own stages there already.
    [ -f "$OUT/phases.csv" ] || echo 'stage,seconds' >"$OUT/phases.csv"
    for n in $counts; do
        awk -F- -v n="$n" '$NF == n' "$OUT/compare-pieces" >"$OUT/compare-pieces-$n"
    done

    # Each image replies correctly on each server CPU count. A twin is the
    # image of its stem again, which its stem's check covers.
    phase_begin
    for n in $counts; do
        compare_place "$n" || return 1
        for name in $names; do
            case $name in *-twin) continue ;; esac
            verify "$(compare_arg "$name")" || return 1
        done
    done
    phase_end verify

    # The request count of each piece, from the first image's rate over a short
    # run, shared by every image in every round of the slice.
    pilot=${names# }
    pilot=${pilot%% *}
    phase_begin
    for n in $counts; do
        compare_place "$n" || return 1
        : >"$OUT/compare-sizes-$n"
        start "$(compare_arg "$pilot")"
        while read -r piece; do
            pilot_rest=${piece%-*}
            pilot_depth=${pilot_rest##*-}
            pilot_test=${pilot_rest%-*}
            pilot_requests=$((pilot_depth * 100000))
            [ "$pilot_requests" -le 1000000 ] || pilot_requests=1000000
            pilot_rate=$(compare_client "$pilot_test" "$pilot_depth" "$pilot_requests" | cut -d, -f1)
            case $pilot_rate in
                ''|*[!0-9]*) echo "compare: the pilot of $piece gave no rate: '$pilot_rate'" >&2; return 1 ;;
            esac
            echo "$piece $(awk -v r="$pilot_rate" -v s="$seconds" 'BEGIN { n = int(r * s); print (n < 1000 ? 1000 : n) }')" \
                >>"$OUT/compare-sizes-$n"
        done <"$OUT/compare-pieces-$n"
        stop
    done
    phase_end pilot

    round=$first
    while [ "$round" -lt $((first + rounds)) ]; do
        order=$names
        if [ $((round % 2)) -eq 0 ]; then
            order=$reversed
        fi
        phase_begin
        for n in $counts; do
            compare_place "$n" || return 1
            for name in $order; do
                start "$(compare_arg "$name")"
                while read -r piece requests; do
                    compare_sample "$name" "$round" "$piece" "$requests" || return 1
                done <"$OUT/compare-sizes-$n"
                stop
                if [ -f "$OUT/server.log" ]; then
                    cp "$OUT/server.log" "$OUT/compare-server-$name-$n-$round.txt"
                fi
            done
        done
        phase_end "round-$round"
        round=$((round + 1))
    done

    # A profile is kept once for a measurement, by the slice that starts it.
    if [ -n "${PERF:-}" ] && [ "$first" -eq 1 ]; then
        phase_begin
        compare_profile || return 1
        phase_end profile
    fi
}

compare_selftest() (
    fixture=$(mktemp -d)
    trap 'rm -rf "$fixture"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    export SYSFS_ROOT="$fixture/sys"
    unset SERVER_CPU_LIST CLIENT_CPU_LIST COMPARE_PIECES COMPARE_FIRST COMPARE_ROUNDS COMPARE_SECONDS \
        COMPARE_TESTS COMPARE_DEPTHS COMPARE_CPUS COMPARE_PROFILE PERF PERF_C2C
    cpu_record=
    # The NUC's topology: four cores of two threads, the second threads
    # numbered after the first.
    cpu=0
    while [ "$cpu" -lt 8 ]; do
        core=$((cpu % 4))
        topology="$SYSFS_ROOT/devices/system/cpu/cpu$cpu/topology"
        mkdir -p "$topology"
        echo "$core" >"$topology/core_id"
        echo "$core,$((core + 4))" >"$topology/thread_siblings_list"
        cpu=$((cpu + 1))
    done
    # The CPU lines of /proc/stat of that host, for the profiler's CPU.
    PROC_STAT="$fixture/stat"
    export PROC_STAT
    cpu=0
    while [ "$cpu" -lt 8 ]; do
        printf 'cpu%s 0 0 0 100 0 0 0 0 0 0\n' "$cpu"
        cpu=$((cpu + 1))
    done >"$PROC_STAT"
    OUT="$fixture/out"
    mkdir -p "$OUT"
    calls="$fixture/calls"
    IMAGES='base=/images/base head=/images/head base-twin=/images/base'
    nproc() { echo 8; }
    # Stand-ins: each records what it was asked and answers as the real one
    # does. A client run lasts two seconds and reads 2000 requests a second.
    current=
    start() { current=$1; echo "start $1 server=$SERVER_CPUS client=$CLIENT_CPUS" >>"$calls"; }
    stop() { echo "stop $current" >>"$calls"; }
    verify() { echo "verify $1 server=$SERVER_CPUS" >>"$calls"; }
    compare_client() {
        echo "client $current $1 $2 $3" >>"$calls"
        echo '1000000000 3000000000' >"$OUT/compare-times"
        echo '2000,1.5,0.4,0.9'
    }
    profile_image() { echo "profile $1 $2 $3 $4 cpu=$PERF_CPU" >>"$calls"; }
    fail_slice() {
        echo "compare-selftest: $1" >&2
        exit 1
    }
    expect_equal() {
        [ "$1" = "$2" ] || fail_slice "$3: expected '$2', got '$1'"
    }
    fresh() {
        rm -f "$calls" "$OUT"/*.csv "$OUT"/compare-*
        : >"$calls"
    }

    # Rounds 7 and 8 of the default pieces: eight pieces, three sides.
    fresh
    (COMPARE_FIRST=7 COMPARE_ROUNDS=2; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr" || {
        cat "$fixture/stderr" >&2
        fail_slice 'the default slice failed'
    }
    csv="$OUT/measurement.csv"
    expect_equal "$(head -1 "$csv")" 'side,round,piece,took,rps,p99_ms' 'the header'
    expect_equal "$(tail -n +2 "$csv" | wc -l | tr -d ' ')" 48 'the rows of two rounds of eight pieces and three sides'
    expect_equal "$(tail -n +2 "$csv" | cut -d, -f1-3 | sort | uniq -d | wc -l | tr -d ' ')" 0 'a side, round and piece repeated'
    expect_equal "$(tail -n +2 "$csv" | cut -d, -f3 | sort -u | tr '\n' ' ')" \
        'get-1-1 get-1-2 get-16-1 get-16-2 mset-1-1 mset-1-2 mset-16-1 mset-16-2 ' 'the default pieces'
    expect_equal "$(tail -n +2 "$csv" | cut -d, -f2 | sort -u | tr '\n' ' ')" '7 8 ' 'the rounds'
    expect_equal "$(tail -n +2 "$csv" | awk -F, '$2 == 7 { print $1 }' | uniq | tr '\n' ' ')" \
        'base head base-twin base head base-twin ' 'the order of the sides in round 7'
    expect_equal "$(tail -n +2 "$csv" | awk -F, '$2 == 8 { print $1 }' | uniq | tr '\n' ' ')" \
        'base-twin head base base-twin head base ' 'the order of the sides in round 8'
    expect_equal "$(tail -n +2 "$csv" | head -1)" 'base,7,mset-16-1,2.000,2000,0.9' 'the first row'
    # Each image replies correctly once on each server CPU count, the twin
    # through its stem; the pilot runs only on the first image, once for each
    # piece, and every round of every image runs the request count it gives
    # (2000 a second for 3 seconds).
    expect_equal "$(grep -c '^verify' "$calls")" 4 'the checks of the replies'
    expect_equal "$(grep -c '^verify image-base-twin' "$calls")" 0 'a check of the twin'
    expect_equal "$(grep -c '^client image-base ' "$calls")" 24 'the runs of the first image: eight of the pilot, sixteen of the rounds'
    expect_equal "$(grep -c '^client image-head ' "$calls")" 16 'the runs of the second image'
    expect_equal "$(grep -c '^client image-base-twin ' "$calls")" 16 'the runs of the twin'
    expect_equal "$(grep '^client' "$calls" | awk '$5 == 6000' | wc -l | tr -d ' ')" 48 'the runs of the rounds all have the pilot'"'"'s request count'
    expect_equal "$(grep '^client image-base ' "$calls" | head -8 | awk '{ print $5 }' | sort -u | tr '\n' ' ')" '100000 1000000 ' 'the requests of the pilot'
    # The placement of the NUC: one server CPU leaves the other cores' threads
    # to the client, two leave one core.
    grep -q '^start image-base server=1 client=2,3,6,7$' "$calls" || fail_slice 'one server CPU was not placed on CPU 1 with clients on 2,3,6,7'
    grep -q '^start image-head server=1,2 client=3,7$' "$calls" || fail_slice 'two server CPUs were not placed on 1,2 with clients on 3,7'
    expect_equal "$(cut -d, -f1 "$OUT/phases.csv" | tr '\n' ' ')" 'stage verify pilot round-7 round-8 ' 'the stages'
    awk -F, 'NR > 1 && $2 !~ /^[0-9]+(\.[0-9])?$/ { bad = 1 } END { exit bad }' "$OUT/phases.csv" || fail_slice 'a stage has no seconds'
    # Nothing is profiled unless perf is named.
    expect_equal "$(grep -c '^profile' "$calls")" 0 'a profile with no perf'

    # The pieces a slice names are the ones it measures, apart from the rest.
    fresh
    (COMPARE_PIECES='get-1-2 mset-16-1'; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr" || fail_slice 'a slice of two pieces failed'
    expect_equal "$(tail -n +2 "$csv" | wc -l | tr -d ' ')" 6 'the rows of one round of two pieces'
    expect_equal "$(tail -n +2 "$csv" | cut -d, -f3 | sort -u | tr '\n' ' ')" 'get-1-2 mset-16-1 ' 'the named pieces'
    expect_equal "$(tail -n +2 "$csv" | cut -d, -f2 | sort -u | tr '\n' ' ')" '1 ' 'the round of a slice with no first'
    expect_equal "$(grep -c '^verify' "$calls")" 4 'the checks of a slice of both counts'
    (COMPARE_PIECES='mset-16-1'; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr" || fail_slice 'a slice of one piece failed'
    expect_equal "$(grep -c '^verify' "$calls")" 6 'the checks of a slice of one count, after the two before'
    if (COMPARE_PIECES='set-16-1'; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr"; then
        fail_slice 'a piece that is none was measured'
    fi
    grep -q 'no piece named set-16-1' "$fixture/stderr" || fail_slice 'the piece that is none was not named'
    if (COMPARE_ROUNDS=0; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr"; then
        fail_slice 'a slice of no round ran'
    fi
    # The tests, depths and server CPU counts make the pieces.
    (COMPARE_TESTS='lrange_100'; COMPARE_DEPTHS=1; COMPARE_CPUS=2; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr" || fail_slice 'a slice of another test failed'
    expect_equal "$(tail -n +2 "$csv" | cut -d, -f3 | sort -u | tr '\n' ' ')" 'lrange_100-1-2 ' 'the piece of another test'

    # perf is run by the slice that starts a measurement and no other.
    fresh
    (PERF=perf; COMPARE_PIECES='mset-16-1 mset-16-2'; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr" || {
        cat "$fixture/stderr" >&2
        fail_slice 'a slice with perf failed'
    }
    expect_equal "$(grep -c '^profile' "$calls")" 6 'the profiles of three images on two server CPU counts'
    grep -q '^profile base mset 16 6000 cpu=0$' "$calls" || fail_slice 'the profile was not run on CPU 0'
    grep -q '^setting,profiler-cpu=0,cpus=1$' "$fixture/stdout" || fail_slice 'the profiler CPU was not recorded'
    expect_equal "$(cut -d, -f1 "$OUT/phases.csv" | tr '\n' ' ')" 'stage verify pilot round-1 profile ' 'the stages of a slice with perf'
    fresh
    (PERF=perf; COMPARE_FIRST=7; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr" || fail_slice 'a later slice with perf failed'
    expect_equal "$(grep -c '^profile' "$calls")" 0 'a profile in a later slice'
    # The stages the workflow stamped before the slice stay.
    fresh
    printf 'stage,seconds\nsetup,5\nbuild,9\n' >"$OUT/phases.csv"
    (COMPARE_PIECES='mset-16-1'; compare_slice) >"$fixture/stdout" 2>"$fixture/stderr" || fail_slice 'a slice after stamped stages failed'
    expect_equal "$(cut -d, -f1 "$OUT/phases.csv" | tr '\n' ' ')" 'stage setup build verify pilot round-1 ' 'the stages after the workflow'"'"'s'
    echo 'compare-selftest: passed'
)

if [ "${1:-}" = compare-selftest ]; then
    compare_selftest
    exit 0
fi

ROOT=${ROOT:-$(cd "$(dirname "$0")/../../.." && pwd)}
RELEASE=${RELEASE:-$(sed -n -E 's/^release = (wf-(exp-)?[0-9a-f]{12})$/\1/p' "$ROOT/whitefoot.pin")}
OUT=${OUT:-/tmp/redis-bench}
REVISIONS_FILE=${REVISIONS_FILE:-$OUT/revisions.csv}
WHITEFOOTC=${WHITEFOOTC:-$ROOT/build/whitefoot/$RELEASE/whitefootc}
BASELINE_ROOT=${BASELINE_ROOT:-}
DRAGONFLY=${DRAGONFLY:-dragonfly}
GARNET=${GARNET:-garnet-server}
# The newest stable releases of the four competitors (latest.sh), for the lines
# redis-latest, valkey-latest, valkey-io-latest, dragonfly-latest-N and
# garnet-latest-N; the lines reference and reference-aof stay Redis 7.2.16, and
# valkey, valkey-io, dragonfly-N and garnet-N the host's own.
REDIS_LATEST=${REDIS_LATEST:-}
VALKEY_LATEST=${VALKEY_LATEST:-}
DRAGONFLY_LATEST=${DRAGONFLY_LATEST:-}
GARNET_LATEST=${GARNET_LATEST:-}
FIRN_BASELINE=${FIRN_BASELINE:-}
DEFAULT_CLIENT_THREADS=${CLIENT_THREADS:-2}
REQUESTS=${REQUESTS:-1000000}
ROUNDS=${ROUNDS:-2}
PASSES=${PASSES:-3}
SECONDS_PER_RUN=${SECONDS_PER_RUN:-12}
# A server that closes an idle client first holds that port in TIME_WAIT for
# a minute, and a server that does not set SO_REUSEADDR cannot listen on it
# meanwhile, so each run starts its ports from its own process number rather
# than from one fixed port a run a minute earlier may still hold.
PORT=${PORT:-$((10000 + $$ % 400 * 50))}
MODE=${1:-bench}

case $MODE in
    compare|scale|workloads|quick) ;;
    *) select_placement 2 "$DEFAULT_CLIENT_THREADS" ;;
esac

mkdir -p "$OUT"
# firn is linked as a server would be, its module and the runtime's units
# optimized together; FIRN_LINK names other link options, or none.
if [ "$MODE" != compare ] && { [ "$MODE" != workloads ] || [ -z "${WORKLOAD_IMAGES:-}" ]; }; then
    "$WHITEFOOTC" ${FIRN_LINK---full-lto} --graph "$ROOT/firn/modules.wfg" --entry firn -o "$OUT/firn"
    # Record the source actually built, never infer its invocation from ancestry.
    invocation=positional
    if [ -f "$ROOT/firn/server/config.wf" ]; then invocation=config; fi
    python3 - "$REVISIONS_FILE" "$ROOT" "$invocation" <<'PYRECORD'
import csv
from pathlib import Path
import subprocess
import sys
path, root, invocation = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
commit = subprocess.check_output(["git", "-C", root, "rev-parse", "HEAD"], text=True).strip()
pin = (Path(root) / "whitefoot.pin").read_text().strip()
row = ["revision", "firn", commit, pin, invocation]
rows = list(csv.reader(path.open())) if path.exists() else []
matching = [r for r in rows if len(r) > 1 and r[:2] == row[:2]]
if matching and (len(matching) != 1 or matching[0][:5] != row):
    raise SystemExit("current firn source conflicts with its revisions.csv record")
if not matching:
    with path.open("a", newline="") as out:
        csv.writer(out).writerow(row)
PYRECORD
fi
baselines=
if [ -n "$BASELINE_ROOT" ]; then
    "$BASELINE_ROOT/compiler/target/gate/whitefootc" -o "$OUT/redis_baseline" \
        "$BASELINE_ROOT/tests/programs/redis_subset.wf"
    baselines="baseline-2 baseline-1"
fi

server=
# IDLE, when set, is the idle limit in seconds a start gives the server; KEEP,
# when set, keeps the append-only file a previous start left.
IDLE=
KEEP=
# Whether a line's server can run on this host.
available() {
    case $1 in
        dragonfly-latest-*) test -n "$DRAGONFLY_LATEST" && test -x "$DRAGONFLY_LATEST" ;;
        dragonfly-*) command -v "$DRAGONFLY" >/dev/null 2>&1 ;;
        garnet-latest-*) test -n "$GARNET_LATEST" && test -x "$GARNET_LATEST" ;;
        garnet-*) command -v "$GARNET" >/dev/null 2>&1 ;;
        redis-latest) test -n "$REDIS_LATEST" && test -x "$REDIS_LATEST" ;;
        valkey-latest|valkey-io-latest) test -n "$VALKEY_LATEST" && test -x "$VALKEY_LATEST" ;;
        firn-base-*) test -n "$FIRN_BASELINE" && test -x "$FIRN_BASELINE" ;;
        valkey*) command -v valkey-server >/dev/null 2>&1 ;;
        *) true ;;
    esac
}
# The number of CPUs in a taskset list such as 0,1.
cpu_count() {
    echo "$1" | tr ',' '\n' | wc -l
}
# Each start takes a fresh port: a stopped server's accepted connections wait
# out TIME_WAIT on its port, which a server without SO_REUSEADDR cannot bind.
# Registers the subshell that calls it, which then becomes a server by exec,
# in redis-bench.yml's record on the shared machine (session.py), so that
# every server a cancelled run leaves is named before it runs.
registered() {
    if [ -n "${FIRN_REDIS_BENCH_RECORD:-}" ]; then
        python3 "$ROOT/research/experiments/redis-bench/session.py" register \
            "$FIRN_REDIS_BENCH_RECORD" parent || exit 1
    fi
}

# A kept image's alias may differ from its recorded stem; metadata belongs to
# the source, while image_path still returns the alias's actual executable.
recorded_invocation() {
    python3 - "$REVISIONS_FILE" "$1" <<'PYINVOCATION'
import csv
from pathlib import Path
import sys
path, name = Path(sys.argv[1]), sys.argv[2]
if not path.is_file():
    raise SystemExit(f"missing revision metadata: {path}")
with path.open(newline="") as source:
    rows = [r for r in csv.reader(source) if len(r) > 1 and r[:2] == ["revision", name]]
if len(rows) != 1:
    raise SystemExit(f"expected exactly one revision record for {name}, found {len(rows)}")
row = rows[0]
if len(row) < 5 or not row[2] or not row[3] or row[4] not in ("config", "positional"):
    raise SystemExit(f"invalid revision metadata for {name}: requires commit, pin and invocation")
print(row[4])
PYINVOCATION
}

start() {
    # The original correctness/measurement modes include both one- and
    # two-driver lines. Give each its own server count, as suite already does.
    case $MODE in
        compare|scale|workloads|quick|suite) ;;
        *)
            case $1 in
                firn-*|baseline-*) default_server_count=${1##*-} ;;
                *) default_server_count=2 ;;
            esac
            select_placement "$default_server_count" "$DEFAULT_CLIENT_THREADS"
            ;;
    esac
    case $1 in
        firn-base-*) invocation=$(recorded_invocation base) ;;
        firn-*) invocation=$(recorded_invocation firn) ;;
        image-*) image_name=${1#image-}; invocation=$(recorded_invocation "${image_name%-twin}") ;;
    esac
    PORT=$((PORT + 1))
    cpus=$(cpu_count "$SERVER_CPUS")
    if [ -z "$KEEP" ]; then
        rm -rf "$OUT/appendonlydir" "$OUT/firn.aof"
    fi
    case $1 in
        reference)
            (registered; exec taskset -c "$SERVER_CPUS" redis-server --port "$PORT" --save "" \
                --appendonly no --timeout "${IDLE:-0}" --daemonize no \
                ) >"$OUT/server.log" 2>&1 &
            ;;
        reference-aof)
            ref_dir=$OUT
            (registered; exec taskset -c "$SERVER_CPUS" redis-server --port "$PORT" --save "" \
                --appendonly yes --appendfsync everysec --dir "$ref_dir" \
                --timeout "${IDLE:-0}" --daemonize no \
                ) >"$OUT/server.log" 2>&1 &
            ;;
        redis-latest)
            (registered; exec taskset -c "$SERVER_CPUS" "$REDIS_LATEST" --port "$PORT" --save "" \
                --appendonly no --timeout "${IDLE:-0}" --daemonize no \
                ) >"$OUT/server.log" 2>&1 &
            ;;
        valkey-latest)
            (registered; exec taskset -c "$SERVER_CPUS" "$VALKEY_LATEST" --port "$PORT" --save "" \
                --appendonly no --daemonize no ) >"$OUT/server.log" 2>&1 &
            ;;
        valkey-io-latest)
            (registered; exec taskset -c "$SERVER_CPUS" "$VALKEY_LATEST" --port "$PORT" --save "" \
                --appendonly no --io-threads "$cpus" --io-threads-do-reads yes \
                --daemonize no ) >"$OUT/server.log" 2>&1 &
            ;;
        valkey)
            (registered; exec taskset -c "$SERVER_CPUS" valkey-server --port "$PORT" --save "" \
                --appendonly no --daemonize no ) >"$OUT/server.log" 2>&1 &
            ;;
        valkey-io)
            (registered; exec taskset -c "$SERVER_CPUS" valkey-server --port "$PORT" --save "" \
                --appendonly no --io-threads "$cpus" --io-threads-do-reads yes \
                --daemonize no ) >"$OUT/server.log" 2>&1 &
            ;;
        dragonfly-latest-*)
            (registered; exec taskset -c "$SERVER_CPUS" "$DRAGONFLY_LATEST" --port="$PORT" \
                --proactor_threads="${1#dragonfly-latest-}" --dbfilename= \
                --logtostderr ) >"$OUT/server.log" 2>&1 &
            ;;
        dragonfly-*)
            (registered; exec taskset -c "$SERVER_CPUS" "$DRAGONFLY" --port="$PORT" \
                --proactor_threads="${1#dragonfly-}" --dbfilename= \
                --logtostderr ) >"$OUT/server.log" 2>&1 &
            ;;
        garnet-latest-*)
            (registered; exec taskset -c "$SERVER_CPUS" "$GARNET_LATEST" --port "$PORT" \
                --bind 127.0.0.1 ) >"$OUT/server.log" 2>&1 &
            ;;
        garnet-*)
            (registered; exec taskset -c "$SERVER_CPUS" "$GARNET" --port "$PORT" \
                --bind 127.0.0.1 ) >"$OUT/server.log" 2>&1 &
            ;;
        firn-base-*)
            (registered; WF_DRIVERS=${1#firn-base-} firn_command "$invocation" "$PORT" no firn.aof 0 "${IDLE:-0}" '' \
                exec taskset -c "$SERVER_CPUS" "$FIRN_BASELINE") >"$OUT/server.log" 2>&1 &
            ;;
        firn-aof-*)
            (registered && cd "$OUT" && WF_DRIVERS=${1##*-} \
                firn_command "$invocation" "$PORT" yes firn.aof 0 "${IDLE:-0}" '' \
                exec taskset -c "$SERVER_CPUS" ./firn) \
                >"$OUT/server.log" 2>&1 &
            ;;
        firn-*)
            (registered; WF_DRIVERS=${1#firn-} firn_command "$invocation" "$PORT" no firn.aof 0 "${IDLE:-0}" '' \
                exec taskset -c "$SERVER_CPUS" "$OUT/firn") >"$OUT/server.log" 2>&1 &
            ;;
        image-*)
            if [ "$MODE" = compare ] && [ "${COMPARE_AOF:-}" = true ]; then
                # Each AOF server starts in a directory of its own, which stop
                # removes, so no append-only file outlives or joins another run.
                img=$(image_path "${1#image-}")
                case $img in /*) ;; *) img="$PWD/$img" ;; esac
                AOF_DIR="$OUT/aof-$PORT"
                rm -rf "$AOF_DIR"
                mkdir -p "$AOF_DIR"
                (registered && cd "$AOF_DIR" && \
                    WF_DRIVERS=${IMAGE_DRIVERS:-$(cpu_count "$SERVER_CPUS")} \
                    firn_command "$invocation" "$PORT" yes firn.aof 0 "${IDLE:-0}" '' \
                    exec taskset -c "$SERVER_CPUS" "$img") >"$OUT/server.log" 2>&1 &
            else
            (registered; WF_DRIVERS=${IMAGE_DRIVERS:-$(cpu_count "$SERVER_CPUS")} \
                firn_command "$invocation" "$PORT" no firn.aof 0 "${IDLE:-0}" '' \
                exec taskset -c "$SERVER_CPUS" "$(image_path "${1#image-}")") >"$OUT/server.log" 2>&1 &
            fi
            ;;
        baseline-*)
            (registered; WF_DRIVERS=${1#baseline-} exec taskset -c "$SERVER_CPUS" \
                "$OUT/redis_baseline" "$PORT" 0 ) >"$OUT/server.log" 2>&1 &
            ;;
    esac
    server=$!
    tries=0
    until redis-cli -p "$PORT" PING 2>/dev/null | grep -q PONG; do
        tries=$((tries + 1))
        if [ "$tries" -gt 400 ]; then
            echo "$1 never answered on $PORT" >&2
            exit 1
        fi
        sleep 0.05
    done
    # Compare mode: every server, twins included, runs under the same memory
    # limit, set after it starts and read back before anything is measured.
    if [ "$MODE" = compare ] && [ -n "${COMPARE_MAXMEMORY:-}" ]; then
        reply=$(redis-cli -p "$PORT" CONFIG SET maxmemory "$COMPARE_MAXMEMORY") || reply=
        if [ "$reply" != OK ]; then
            stop
            echo "$1: CONFIG SET maxmemory $COMPARE_MAXMEMORY replied '$reply', not OK" >&2
            exit 1
        fi
        reply=$(redis-cli -p "$PORT" CONFIG GET maxmemory | sed -n 2p) || reply=
        if [ "$reply" != "$COMPARE_MAXMEMORY" ]; then
            stop
            echo "$1: CONFIG GET maxmemory read '$reply', not $COMPARE_MAXMEMORY" >&2
            exit 1
        fi
    fi
    # Compare mode with COMPARE_AOF=true: the server must report AOF on, and its
    # automatic rewrites are switched off so that the run measures the
    # steady-state append path (appendfsync everysec is firn's only policy).
    if [ "$MODE" = compare ] && [ "${COMPARE_AOF:-}" = true ]; then
        enabled=$(redis-cli -p "$PORT" INFO persistence | tr -d '\r' | sed -n 's/^aof_enabled://p') || enabled=
        echo "aof,$1,aof_enabled=$enabled"
        if [ "$enabled" != 1 ]; then
            stop
            echo "$1: COMPARE_AOF=true but INFO persistence reads aof_enabled='$enabled', not 1" >&2
            exit 1
        fi
        reply=$(redis-cli -p "$PORT" CONFIG SET auto-aof-rewrite-percentage 0) || reply=
        if [ "$reply" != OK ]; then
            stop
            echo "$1: CONFIG SET auto-aof-rewrite-percentage 0 replied '$reply', not OK" >&2
            exit 1
        fi
        reply=$(redis-cli -p "$PORT" CONFIG GET auto-aof-rewrite-percentage | sed -n 2p) || reply=
        if [ "$reply" != 0 ]; then
            stop
            echo "$1: CONFIG GET auto-aof-rewrite-percentage read '$reply', not 0" >&2
            exit 1
        fi
    fi
}

AOF_DIR=
stop() {
    kill "$server"
    wait "$server" 2>/dev/null || true
    if [ -n "$AOF_DIR" ]; then
        rm -rf "$AOF_DIR"
        AOF_DIR=
    fi
}

fail() {
    echo "$1 failed the correctness pass: $2" >&2
    exit 1
}

# Correct: no error reply in a mixed run, and every one of 100,000 increments
# from 50 clients reaches the one counter.
verify() {
    start "$1"
    taskset -c "$CLIENT_CPUS" redis-benchmark -p "$PORT" -t incr -n 100000 \
        -c 50 -q >"$OUT/verify-$1.txt" 2>&1
    counted=$(redis-cli -p "$PORT" GET counter:__rand_int__)
    replies=$(printf 'SET a 1\nGET a\nINCR a\nDEL a\nGET a\n' |
        redis-cli -p "$PORT" | tr '\n' ' ')
    stop
    echo "verify,$1,counter=$counted,replies=$replies"
    if [ "$counted" != 100000 ] || [ "$replies" != "OK 1 2 1  " ]; then
        fail "$1" "counter or replies"
    fi
}

# Experiment 8: a key set with PX 100 answers a positive PTTL and is absent
# 200 milliseconds later; TTL answers -1 without an expiry and -2 for a
# missing key; PERSIST removes an expiry once.
verify_expiry() {
    start "$1"
    replies=$(printf 'SET kept 1\nSET brief hello PX 100\nTTL kept\nTTL absent\nEXPIRE kept 100\nTTL kept\nPERSIST kept\nTTL kept\nPERSIST kept\n' |
        redis-cli -p "$PORT" | tr '\n' ' ')
    left=$(redis-cli -p "$PORT" PTTL brief)
    sleep 0.2
    after=$(printf 'GET brief\nPTTL brief\n' | redis-cli -p "$PORT" | tr '\n' ' ')
    stop
    echo "verify-expiry,$1,replies=$replies,left=$left,after=$after"
    if [ "$replies" != "OK OK -1 -2 1 100 1 -1 0 " ] ||
        [ "$left" -le 0 ] || [ "$left" -gt 100 ] || [ "$after" != " -2 " ]; then
        fail "$1" "expiry replies"
    fi
}

# Experiment 8: after a stop and a restart on the file, a key set and not
# expired holds its value and a key whose expiry passed meanwhile is absent;
# a key made persistent before its expiry holds its value, and one incremented
# before its expiry passed is absent, as a replay that expires nothing while it
# loads leaves them.
# firn stops by being killed, so the check waits 100 milliseconds for its
# writer, which appends every 10, before stopping it; Redis flushes its file
# when it is stopped.
verify_restart() {
    start "$1"
    printf 'SET k1 v\nSET k2 v PX 300\nSET k3 v EX 100\nINCR n\nINCR n\nDEL k1\nSET k4 v\nSET k5 v PX 300\nPERSIST k5\nSET n2 5 PX 300\nINCR n2\n' |
        redis-cli -p "$PORT" >/dev/null
    sleep 0.1
    stop
    sleep 0.5
    KEEP=1
    start "$1"
    KEEP=
    got=$(printf 'GET k1\nGET k2\nGET k3\nGET n\nGET k4\nGET k5\nGET n2\n' |
        redis-cli -p "$PORT" | tr '\n' ' ')
    left=$(redis-cli -p "$PORT" TTL k3)
    stop
    echo "verify-restart,$1,got=$got,left=$left"
    if [ "$got" != "  v 2 v v  " ] || [ "$left" -lt 98 ]; then
        fail "$1" "replayed keys"
    fi
}

# Experiment 8: a connection silent past a one-second limit is closed within
# two seconds.
verify_idle() {
    IDLE=1
    start "$1"
    IDLE=
    silent=$(python3 - "$PORT" <<'EOF'
import socket, sys, time
connection = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
connection.sendall(b"*1\r\n$4\r\nPING\r\n")
connection.recv(64)
started = time.monotonic()
connection.settimeout(10)
connection.recv(64)
print("%.2f" % (time.monotonic() - started))
EOF
)
    stop
    echo "verify-idle,$1,closed after $silent s"
    if ! awk "BEGIN { exit !($silent < 2) }"; then
        fail "$1" "idle limit"
    fi
}

# Experiment 8: after 100,000 keys set with PX 1000 and no further reads,
# DBSIZE falls below 1 percent of them within ten seconds of the last set.
verify_active() {
    start "$1"
    removed=$(python3 - "$PORT" <<'EOF'
import socket, sys, time
KEYS = 100000
connection = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
batch = bytearray()
for index in range(KEYS):
    key = b"active:%d" % index
    batch += b"*5\r\n$3\r\nSET\r\n$%d\r\n%s\r\n$1\r\nv\r\n$2\r\nPX\r\n$4\r\n1000\r\n" % (len(key), key)
connection.sendall(batch)
expected = b"+OK\r\n" * KEYS
held = bytearray()
while len(held) < len(expected):
    held += connection.recv(1 << 16)
assert held == expected, held[:64]
started = time.monotonic()
reader = connection.makefile("rb")
while True:
    connection.sendall(b"*1\r\n$6\r\nDBSIZE\r\n")
    size = int(reader.readline()[1:])
    elapsed = time.monotonic() - started
    if size < KEYS // 100 or elapsed > 10:
        print("%d keys left after %.2f s" % (size, elapsed))
        break
    time.sleep(0.1)
EOF
)
    stop
    echo "verify-active,$1,$removed"
    case $removed in
        *" after "*) left=${removed%% keys*} ;;
        *) left=100000 ;;
    esac
    if [ "$left" -ge 1000 ]; then
        fail "$1" "active expiry"
    fi
}

# The firn criteria: every test of the suite completes on the line with no
# error reply. The suite is redis-benchmark 7.2's default, named explicitly:
# Redis 7.0's tests and XADD. Its 20 tests print 21 rows, LRANGE's LPUSH fill
# among them.
SUITE_DEFAULT=ping_inline,ping_mbulk,set,get,incr,lpush,rpush,lpop,rpop,sadd,hset,spop,zadd,zpopmin,lrange_100,lrange_300,lrange_500,lrange_600,mset,xadd
verify_suite() {
    start "$1"
    taskset -c "$CLIENT_CPUS" redis-benchmark -p "$PORT" -c 50 -n 20000 \
        -r 100000 --threads "$CLIENT_THREADS" -t "$SUITE_DEFAULT" --csv >"$OUT/suite-$1.csv" \
        2>"$OUT/suite-$1.err"
    stop
    tests=$(grep -c -v '^"test"' "$OUT/suite-$1.csv")
    echo "verify-suite,$1,$tests tests"
    # redis-benchmark reads the server's CONFIG only to report it; Dragonfly
    # does not answer it as Redis does, which the client warns about and
    # which changes nothing it measures. Any other message is a failure.
    grep -v '^WARNING: Could not fetch server CONFIG$' "$OUT/suite-$1.err" \
        >"$OUT/suite-$1.problems" || true
    if [ "$tests" != 21 ] || [ -s "$OUT/suite-$1.problems" ]; then
        fail "$1" "the default suite"
    fi
}

measure() {
    start "$1"
    for pipeline in 1 16; do
        taskset -c "$CLIENT_CPUS" redis-benchmark -p "$PORT" \
            --threads "$CLIENT_THREADS" -c 50 -n "$REQUESTS" -r 100000 -d 16 \
            -t set,get -P "$pipeline" --csv 2>/dev/null | grep -v '^"test"' |
            sed "s/^/$1,round $2,pipeline $pipeline,/"
    done
    stop
}

SUITE_TESTS=${SUITE_TESTS:-"ping_inline ping_mbulk set get incr lpush rpush lpop rpop sadd hset spop zadd zpopmin lrange_100 lrange_300 lrange_500 lrange_600 mset"}
# The depths the suite and its pilot run each test at.
PIPELINES=${PIPELINES:-"1 16"}

# One test's rate on the running server at one depth after a given number of
# requests, the list refill of an LRANGE test left out.
# The scale run's client: by default one single-threaded redis-benchmark per
# client CPU (quick_client), since one threaded process stops near 6.7
# million requests a second, below firn on 16 server CPUs (21 million with
# the processes, measured on the i9-14900K); SCALE_CLIENT=threads keeps the
# threaded process, whose rate and latencies redis-benchmark reports itself.
procs_client() {
    test "${SCALE_CLIENT:-procs}" != threads && test "$MODE" = scale && test "$2" = 16
}
pilot_rate() {
    if procs_client "$1" "$2"; then
        quick_client "$3" "$1"
        return
    fi
    taskset -c "$CLIENT_CPUS" redis-benchmark -p "$PORT" \
        --threads "$CLIENT_THREADS" -c 50 -n "$3" -r 100000 -t "$1" -P "$2" \
        --csv 2>/dev/null | grep -v '^"test"' | grep -v '^"LPUSH (needed' |
        head -1 | cut -d, -f2 | tr -d '"'
}

# The requests a suite run of one test at one depth sends: SECONDS_PER_RUN
# seconds at the faster of Redis's and firn's rate, so that every line runs at
# least that long at the rate of the faster of them and redis-benchmark's
# quarter-second clock reads its rate to within about 2 percent. Each rate is
# read in two steps, 100,000 requests and then about two seconds' worth, since
# the clock cannot read a shorter run. The pilot's rates are printed as pilot
# lines.
pilot() {
    rm -f "$OUT/pilot.csv"
    for line in reference "firn-$(cpu_count "$SERVER_CPUS")"; do
        start "$line"
        for pipeline in $PIPELINES; do
            for test in $SUITE_TESTS; do
                first=$(pilot_rate "$test" "$pipeline" 100000)
                requests=$(awk -v rate="$first" 'BEGIN {
                    n = int(rate * 2); if (n < 100000) n = 100000; print n }')
                rate=$(pilot_rate "$test" "$pipeline" "$requests")
                echo "$line,$pipeline,$test,$rate" >>"$OUT/pilot.csv"
            done
        done
        stop
    done
    sed 's/^/pilot,/' "$OUT/pilot.csv"
}

requests_for() {
    awk -F, -v test="$1" -v pipeline="$2" -v seconds="$SECONDS_PER_RUN" '
        $2 == pipeline && $3 == test { if ($4 + 0 > rate) rate = $4 + 0 }
        END { printf "%d\n", rate * seconds + 1 }' "$OUT/pilot.csv"
}

suite_run() {
    start "$1"
    for pipeline in $PIPELINES; do
        for test in $SUITE_TESTS; do
            requests=$(requests_for "$test" "$pipeline")
            if procs_client "$test" "$pipeline"; then
                echo "$1,$2,$3,pipeline $pipeline,\"$test\",\"$(quick_client "$requests" "$test")\",processes"
                continue
            fi
            taskset -c "$CLIENT_CPUS" redis-benchmark -p "$PORT" \
                --threads "$CLIENT_THREADS" -c 50 -n "$requests" -r 100000 \
                -t "$test" -P "$pipeline" --csv 2>/dev/null |
                grep -v '^"test"' | grep -v '^"LPUSH (needed' |
                sed "s/^/$1,$2,$3,pipeline $pipeline,/"
        done
    done
    stop
}

# One run of the quick comparison: <requests> of <test> from one
# single-threaded redis-benchmark per client CPU with 3 connections each,
# printing the rate as the requests over the wall time read outside the
# processes. A threaded redis-benchmark ends only on a tick of about 250 ms,
# so its short runs resolve nothing, and one process is the limit on 8 or
# more server CPUs. LRANGE_100 is sent as its command after 100,000 pushes
# outside the timed span, since the RPOP runs before it may empty the list.
quick_client() {
    case $2 in
        lrange_100)
            redis-benchmark -p "$PORT" -t lpush -n 100000 -P 16 -q >/dev/null 2>&1
            what="LRANGE mylist 0 99"
            ;;
        *) what="-t $2" ;;
    esac
    begin=$(date +%s%N)
    pids=
    for cpu in $(echo "$CLIENT_CPUS" | tr ',' ' '); do
        taskset -c "$cpu" redis-benchmark -p "$PORT" -c 3 \
            -n $(($1 / CLIENT_THREADS)) -r 100000 -P 16 -q $what >/dev/null 2>&1 &
        pids="$pids $!"
    done
    wait $pids
    end=$(date +%s%N)
    awk -v requests=$(($1 / CLIENT_THREADS * CLIENT_THREADS)) -v ns=$((end - begin)) \
        'BEGIN { printf "%d\n", requests / (ns / 1e9) }'
}

# Measures <line> on <tests>: a short run sizes each test to QUICK_SECONDS,
# then QUICK_RUNS runs of every test in turn; each run goes to
# quick-runs-<line>.csv and each test's median to <file> as line,test,rate.
quick_measure() {
    start "$1"
    runs="$OUT/quick-runs-$1.csv"
    : >"$runs"
    : >"$OUT/quick-requests.txt"
    for test in $3; do
        first=$(quick_client 1600000 "$test")
        echo "$test $((first * ${QUICK_SECONDS:-3}))" >>"$OUT/quick-requests.txt"
    done
    run=1
    while [ "$run" -le "${QUICK_RUNS:-3}" ]; do
        for test in $3; do
            requests=$(awk -v t="$test" '$1 == t { print $2 }' "$OUT/quick-requests.txt")
            echo "$1,$test,$run,$(quick_client "$requests" "$test")" >>"$runs"
        done
        run=$((run + 1))
    done
    stop
    for test in $3; do
        awk -F, -v t="$test" '$2 == t { print $4 }' "$runs" | sort -n |
            awk -v line="$1" -v t="$test" '
                { rate[NR] = $1 }
                END { print line "," t "," rate[int((NR + 1) / 2)] }' >>"$2"
    done
}

# The path IMAGES gives a compare line's name.
image_path() {
    for pair in $IMAGES; do
        if [ "${pair%%=*}" = "$1" ]; then
            echo "${pair#*=}"
            return
        fi
    done
    echo "no image named $1" >&2
    exit 1
}

# The server's CPU time so far in clock ticks, user and system together.
server_ticks() {
    sed 's/^.*) //' "/proc/$server/stat" | awk '{ print $12 + $13 }'
}

# One redis-benchmark run of <test> at depth <depth> for <requests> against
# the started server, its client threads on CLIENT_CPUS; prints the rate over
# the run's wall time, the server's CPU microseconds per request, and the
# client's p50 and p99. redis-benchmark's own rate divides by a clock that
# ticks every 250 ms, a step of 5% in a five-second run, so it is not used.
# COMPARE_CLIENT=threads runs one redis-benchmark with CLIENT_THREADS
# threads instead of one process per client CPU. With cpu_record set, it copies
# /proc/stat to compare-stat-before and compare-stat-after just outside the
# timed interval, for cpu_busy, and keeps the interval's start and end in
# nanoseconds since the epoch in compare-times, for compare_sample.
compare_client() {
    what="-t $1"
    case $1 in
        lrange_*)
            # redis-benchmark fills the list an LRANGE test reads inside its own
            # run, which the timed span would include, and prints that fill as
            # a row of its own. Fill it here, outside the span, and send the
            # test's command.
            redis-cli -p "$PORT" DEL mylist >/dev/null
            redis-benchmark -p "$PORT" -t lpush -n 100000 -P 16 -q >/dev/null 2>&1
            case $1 in
                lrange_100) last=99 ;;
                lrange_300) last=299 ;;
                lrange_500) last=449 ;;
                *) last=599 ;;
            esac
            what="LRANGE mylist 0 $last"
            ;;
        xadd_maxlen)
            # Appends that trim with ~ to about 1000 entries, removing whole
            # nodes as the stream passes each node's worth.
            redis-cli -p "$PORT" DEL mystream >/dev/null
            what="XADD mystream MAXLEN ~ 1000 * field __rand_int__"
            ;;
        xrange_10)
            # Reads of the first ten entries of a stream of 10,000 filled
            # outside the timed span.
            redis-cli -p "$PORT" DEL mystream >/dev/null
            redis-benchmark -p "$PORT" -n 10000 -P 16 -q XADD mystream '*' field value >/dev/null 2>&1
            what="XRANGE mystream - + COUNT 10"
            ;;
        sismember|srem)
            # Members of a set of 100000 filled outside the timed span. SREM
            # empties it within the first fraction of a run, so most of its
            # requests find nothing to remove; the same holds for every image.
            redis-cli -p "$PORT" DEL myset >/dev/null
            redis-benchmark -p "$PORT" -n 1000000 -r 100000 -P 16 -q SADD myset element:__rand_int__ >/dev/null 2>&1
            what="$(echo "$1" | tr a-z A-Z) myset element:__rand_int__"
            ;;
        hget|hdel)
            # Fields of a hash of 100000 filled outside the timed span; HDEL
            # drains it as SREM does.
            redis-cli -p "$PORT" DEL myhash >/dev/null
            redis-benchmark -p "$PORT" -n 1000000 -r 100000 -P 16 -q HSET myhash element:__rand_int__ xxx >/dev/null 2>&1
            what="$(echo "$1" | tr a-z A-Z) myhash element:__rand_int__"
            ;;
        zrange_100|zrangebyscore_100|zrank)
            # Reads of a sorted set of about 100000 members, each scored at
            # random below 100000, filled outside the timed span: the first
            # 100 by rank, 100 from the score 50000 up, and the rank of a
            # member that is mostly there. These are the reads that walk the
            # order tree's nodes.
            redis-cli -p "$PORT" DEL myzset >/dev/null
            redis-benchmark -p "$PORT" -n 1000000 -r 100000 -P 16 -q ZADD myzset __rand_int__ element:__rand_int__ >/dev/null 2>&1
            case $1 in
                zrange_100) what="ZRANGE myzset 0 99" ;;
                zrangebyscore_100) what="ZRANGEBYSCORE myzset 50000 100000 LIMIT 0 100" ;;
                *) what="ZRANK myzset element:__rand_int__" ;;
            esac
            ;;
    esac
    ticks=$(server_ticks)
    [ -z "$cpu_record" ] || cat /proc/stat >"$OUT/compare-stat-before"
    begin=$(date +%s%N)
    # $what is split into words but must not be globbed: XADD's * ID would
    # otherwise become the names of the files in the working directory.
    set -f
    if [ "${COMPARE_CLIENT:-procs}" = threads ]; then
        taskset -c "$CLIENT_CPUS" redis-benchmark -p "$PORT" --threads "$CLIENT_THREADS" \
            -c 50 -n "$3" -r 100000 -d 3 -P "$2" --csv $what >"$OUT/compare-client.csv" 2>"$OUT/compare-client.err"
    else
        # One process per client CPU, three connections each: one process's
        # threads stop near 6.6M requests a second on the 14900K, below what
        # four server CPUs answer. The first process's latencies are kept.
        pids=
        index=0
        for cpu in $(echo "$CLIENT_CPUS" | tr ',' ' '); do
            taskset -c "$cpu" redis-benchmark -p "$PORT" -c 3 -n $(($3 / CLIENT_THREADS)) \
                -r 100000 -d 3 -P "$2" --csv $what >"$OUT/compare-client-$index.csv" 2>"$OUT/compare-client.err" &
            pids="$pids $!"
            index=$((index + 1))
        done
        wait $pids
        cp "$OUT/compare-client-0.csv" "$OUT/compare-client.csv"
        set -- "$1" "$2" $(($3 / CLIENT_THREADS * CLIENT_THREADS))
    fi
    set +f
    end=$(date +%s%N)
    [ -z "$cpu_record" ] || cat /proc/stat >"$OUT/compare-stat-after"
    echo "$begin $end" >"$OUT/compare-times"
    ticks=$(($(server_ticks) - ticks))
    # The fields between the first and last quoted ones hold no quote.
    awk -F'","' -v n="$3" -v ns=$((end - begin)) -v ticks="$ticks" -v hz="$(getconf CLK_TCK)" '
        $1 != "\"test" {
            printf "%.0f,%.3f,%s,%s\n", n / (ns / 1e9), ticks / hz * 1e6 / n, $5, $7
        }' "$OUT/compare-client.csv"
}

# The profiler's run of <name> on <test> at <depth> for <requests>: cycles and
# retired instructions of the server, on PERF_CPU, as flat tables by symbol.
profile_image() {
    name=$1 ptest=$2 pdepth=$3 requests=$4
    start "$(compare_arg "$name")"
    # With PERF_CALLERS set, each sample carries a DWARF-unwound
    # stack, since firn keeps no frame pointers.
    taskset -c "$PERF_CPU" "$PERF" record -e cycles -e instructions ${PERF_CALLERS:+--call-graph dwarf,16384} \
        -F "${PERF_FREQUENCY:-4999}" -p "$server" -o "$OUT/perf-$name-$n-$ptest.data" >/dev/null 2>&1 &
    recorder=$!
    sleep 1
    echo "profile,$name,$ptest $pdepth,perf $(taskset -cp "$recorder" 2>&1 | tr '\n' ' ')"
    compare_client "$ptest" "$pdepth" "$requests" | sed "s/^/profiled,$name,$n,$ptest,/"
    kill -INT "$recorder"
    wait "$recorder" || true
    stop
    taskset -c "$PERF_CPU" "$PERF" report -i "$OUT/perf-$name-$n-$ptest.data" --stdio --no-children \
        --sort dso,symbol --percent-limit 0.01 -g none >"$OUT/profile-$name-$n-$ptest.txt" 2>/dev/null
    for symbol in $PERF_ANNOTATE; do
        taskset -c "$PERF_CPU" "$PERF" annotate -i "$OUT/perf-$name-$n-$ptest.data" --stdio -s "$symbol" \
            >"$OUT/annotate-$name-$n-$ptest-$symbol.txt" 2>/dev/null || true
    done
    if [ -n "$PERF_CALLERS" ]; then
        taskset -c "$PERF_CPU" "$PERF" report -i "$OUT/perf-$name-$n-$ptest.data" --stdio --no-children \
            --sort dso,symbol --percent-limit 0.3 -g caller,0.5,callee,function,percent \
            >"$OUT/callers-$name-$n-$ptest.txt" 2>/dev/null
    fi
    rm -f "$OUT/perf-$name-$n-$ptest.data"
}

# The comparison of prebuilt images: one slice of the engine's measurement (see
# the header). A line whose replies fail verify stops the run. A client run's
# seconds, rate and p99 are a row of measurement.csv; where /proc/stat exists
# each sample also gives compare-cpu.csv one side,round,piece,cpu,role,busy,
# user,system row per server and client CPU: the fraction of that CPU's time not
# idle over the client's run, and its user and kernel shares; and
# compare-limited.csv one side,round,piece,client_busy_mean,client_limited row:
# the mean busy fraction over the client CPUs, and 1 when it is above 0.90,
# which marks the cell client-limited. Each image's server log, which holds the
# Whitefoot runtime's per-driver counts when WF_SCHED_REPORT is set, is kept per
# round as compare-server-<side>-<cpus>-<round>.txt.
if [ "$MODE" = compare ]; then
    if [ -n "${COMPARE_MAXMEMORY:-}" ]; then
        case $COMPARE_MAXMEMORY in
            *[!0-9]*|0?*)
                echo "COMPARE_MAXMEMORY must be a nonnegative integer without leading zeros, not '$COMPARE_MAXMEMORY'" >&2
                exit 1
                ;;
        esac
        record_setting "maxmemory=$COMPARE_MAXMEMORY"
    fi
    case ${COMPARE_AOF:-} in
        ''|true|false) ;;
        *)
            echo "COMPARE_AOF must be true, false or empty, not '$COMPARE_AOF'" >&2
            exit 1
            ;;
    esac
    record_setting "aof=${COMPARE_AOF:-false}"
    # The client-limited reading is from /proc/stat, so a host without it
    # cannot compare.
    if [ ! -r /proc/stat ]; then
        echo "compare needs /proc/stat: the client-limited reading" >&2
        exit 1
    fi
    cpu_record="$OUT/compare-cpu.csv"
    echo 'side,round,piece,cpu,role,busy,user,system' >"$cpu_record"
    echo 'side,round,piece,client_busy_mean,client_limited' >"$OUT/compare-limited.csv"
    for pair in $IMAGES; do
        sha256sum "${pair#*=}" | sed "s/^/image,${pair%%=*},/"
    done
    compare_slice || exit 1
    cat "$OUT/measurement.csv"
    exit 0
fi

# Consumer workloads, isolated so the session RSS is not a mixed keyspace.
# Keep the client's exit status outside a pipeline or echo substitution: a
# RESP error, including one nested in EXEC, must fail the measurement, except
# for the exact OOM refusal counted by the eviction workload's miss SET.
if [ "$MODE" = workloads ]; then
    PATH="$HOME/.cargo/bin:$PATH"
    export PATH
    manifest="$ROOT/research/experiments/redis-bench/workload/Cargo.toml"
    target="$OUT/workload-target"
    cargo test --offline --locked --release --manifest-path "$manifest" --target-dir "$target"
    cargo build --offline --locked --release --manifest-path "$manifest" --target-dir "$target"
    client="$target/release/firn-workload"
    total=$(nproc)
    workloads=${WORKLOADS:-limiter-script limiter-tx setmany-tx session-set session-get}
    if [ -n "${WORKLOAD_IMAGES:-}" ] && [ -z "${IMAGES:-}" ]; then
        echo "WORKLOAD_IMAGES needs IMAGES, the name=path pairs of the images to measure" >&2
        exit 1
    fi
    memory_workloads=
    connection_workloads=
    pubsub_workloads=
    zset_workloads=
    scan_workloads=
    for workload in $workloads; do
        case $workload in
            limiter-script|limiter-tx|setmany-tx|session-set|session-get) ;;
            evict-zipf|session-set-limits|session-get-limits) memory_workloads=1 ;;
            handshake|client-list) connection_workloads=1 ;;
            pubsub-channel|pubsub-pattern) pubsub_workloads=1 ;;
            scan-set|scan-hash|scan-zset) scan_workloads=1 ;;
            zunionstore|zinterstore|zmpop) zset_workloads=1 ;;
            *) echo "unknown workload: $workload" >&2; exit 1 ;;
        esac
    done
    if [ -n "$memory_workloads$connection_workloads$pubsub_workloads$scan_workloads$zset_workloads" ]; then
        reference_version=$(redis-server --version)
        case " $reference_version " in
            *" v=7.2.16 "*) ;;
            *)
                if [ -n "$connection_workloads" ]; then
                    echo "handshake/client-list workloads require Redis 7.2.16: $reference_version" >&2
                elif [ -n "$pubsub_workloads" ]; then
                    echo "pub/sub workloads require Redis 7.2.16: $reference_version" >&2
                elif [ -n "$scan_workloads" ]; then
                    echo "scan workloads require Redis 7.2.16: $reference_version" >&2
                elif [ -n "$zset_workloads" ]; then
                    echo "sorted-set workloads require Redis 7.2.16: $reference_version" >&2
                else
                    echo "memory workloads require Redis 7.2.16: $reference_version" >&2
                fi
                exit 1
                ;;
        esac
    fi
    # Workflow's empty input leaves the default selection intact. A nonempty
    # selection must contain known, distinct names and at least one server.
    if [ -n "${WORKLOAD_SERVERS:-}" ]; then
        seen_servers=
        set -f
        for selected in $WORKLOAD_SERVERS; do
            case $selected in
                reference|redis-latest|firn|valkey|valkey-io|dragonfly|garnet) ;;
                valkey-latest|valkey-io-latest|dragonfly-latest|garnet-latest) ;;
                *) echo "unknown WORKLOAD_SERVERS name: $selected" >&2; exit 1 ;;
            esac
            case " $seen_servers " in
                *" $selected "*) echo "duplicate WORKLOAD_SERVERS name: $selected" >&2; exit 1 ;;
            esac
            seen_servers="$seen_servers $selected"
        done
        [ -n "$seen_servers" ] || { echo "WORKLOAD_SERVERS needs at least one server name" >&2; exit 1; }
    fi
    echo 'line,pass,cpus,workload,connections,requests,seconds,rate,p50_ms,p99_ms' >"$OUT/workloads.csv"
    echo 'line,pass,cpus,workload,sessions,rss_kib' >"$OUT/workloads-memory.csv"
    echo 'line,pass,cpus,workload,connections,pipeline,published,delivered,seconds,rate,p50_ms,p99_ms' >"$OUT/pubsub.csv"
    echo 'line,pass,cpus,workload,connections,pipeline,requests,seconds,rate,p50_ms,p99_ms' >"$OUT/zset.csv"
    echo 'line,pass,cpus,workload,connections,pipeline,calls,members,seconds,rate,p50_ms,p99_ms' >"$OUT/scan.csv"
    workload_cpu=
    if [ -r /proc/stat ]; then
        workload_cpu="$OUT/workload-cpu.csv"
        echo 'line,pass,cpus,test,depth,cpu,role,busy,user,system' >"$workload_cpu"
        echo 'line,pass,cpus,workload,connections,client_busy_mean,client_work_fraction,client_limited' >"$OUT/workload-limited.csv"
        echo 'line,pass,cpus,workload,connections,pipeline,client_busy_mean,client_work_fraction,client_limited' >"$OUT/pubsub-limited.csv"
        echo 'line,pass,cpus,workload,connections,pipeline,client_busy_mean,client_work_fraction,client_limited' >"$OUT/zset-limited.csv"
    else
        echo "skip,workload-cpu.csv,no /proc/stat"
    fi
    # Copies of /proc/stat just outside one client run, for cpu_busy: the run
    # includes the client's own connection setup and warm-up, which the
    # busy fraction therefore covers. workload_end takes <line> <connections>
    # and appends the sample's rows to workload-cpu.csv and workload-limited.csv;
    # with a third argument, the pipeline depth, to pubsub-limited.csv (the file
    # a fourth argument names instead) and workload-cpu.csv under that depth.
    # The rows carry $cell when it is set and $workload otherwise.
    workload_begin() {
        rm -f "$OUT/workload-work"
        [ -z "$workload_cpu" ] || cat /proc/stat >"$OUT/workload-stat-before"
    }
    workload_end() {
        # Every step exits on failure, so that a missing or malformed work
        # file never leaves a short row in workload-limited.csv.
        if [ -n "$workload_cpu" ]; then
            cat /proc/stat >"$OUT/workload-stat-after" || exit 1
            cpu_busy "$OUT/workload-stat-before" "$OUT/workload-stat-after" \
                "$SERVER_CPUS" "$CLIENT_CPUS" >"$OUT/workload-busy" || exit 1
            limited=$(client_limited "$OUT/workload-busy") || exit 1
            busy=${limited%%,*}
            work=$(work_limited "$OUT/workload-work") || exit 1
            if [ -n "${3:-}" ]; then
                echo "$1,$pass,$n,${cell:-$workload},$2,$3,$busy,$work" >>"$OUT/${4:-pubsub-limited.csv}"
                awk -v key="$1,$pass,$n,${cell:-$workload},$3" '{ print key "," $0 }' "$OUT/workload-busy" >>"$workload_cpu" || exit 1
            else
                echo "$1,$pass,$n,${cell:-$workload},$2,$busy,$work" >>"$OUT/workload-limited.csv"
                awk -v key="$1,$pass,$n,${cell:-$workload},$2" '{ print key "," $0 }' "$OUT/workload-busy" >>"$workload_cpu" || exit 1
            fi
        fi
    }
    echo 'line,pass,cpus,workload,connections,requests,seconds,rate,p50_ms,p99_ms,keys,zipf_s,value_size,seed,warmup_seconds,sample_ms,get_count,hits,misses,refused_sets,hit_rate,evicted_keys_delta,used_memory,used_memory_peak,maxmemory,prefill_used_memory,filled_used_memory,peak_at_measurement_start,lifetime_peak_excess_bytes,lifetime_peak_excess_fraction,sampled_max_memory,sampled_excess_bytes,sampled_excess_fraction,memory_samples,max_sample_gap_ms,mem_not_counted_for_evict,writer_connections,keys_at_start,keys_at_end' >"$OUT/evict-zipf.csv"
    echo 'line,pass,cpus,workload,connections,keys,value_size,seed,warmup_seconds,sample_ms,maxmemory' >"$OUT/session-limits-settings.csv"
    # Accept only the measurement parameters shared by these opt-in workloads;
    # the harness owns port, workload, duration, seed and maxmemory. Disable glob
    # expansion and never eval workflow input. The client checks numeric values.
    memory_options() {
        set -f
        set -- ${WORKLOAD_OPTIONS:-}
        while [ "$#" -gt 0 ]; do
            case $1 in
                --keys|--value-size|--zipf-s|--warmup-seconds|--sample-ms|--window|--prefill|--pop-count) ;;
                *) echo "unsupported WORKLOAD_OPTIONS flag: $1" >&2; exit 1 ;;
            esac
            [ "$#" -ge 2 ] || { echo "WORKLOAD_OPTIONS needs a value for $1" >&2; exit 1; }
            shift 2
        done
    }
    memory_options
    if [ -n "$connection_workloads" ]; then
        set -f
        set -- ${WORKLOAD_OPTIONS:-}
        while [ "$#" -gt 0 ]; do
            case $1 in
                --warmup-seconds|--sample-ms) ;;
                *) echo "handshake/client-list do not support WORKLOAD_OPTIONS flag: $1" >&2; exit 1 ;;
            esac
            [ "$#" -ge 2 ] || { echo "WORKLOAD_OPTIONS needs a value for $1" >&2; exit 1; }
            shift 2
        done
    fi
    if [ -n "$scan_workloads" ]; then
        set -f
        set -- ${WORKLOAD_OPTIONS:-}
        while [ "$#" -gt 0 ]; do
            case $1 in
                --warmup-seconds) ;;
                *) echo "scan workloads do not support WORKLOAD_OPTIONS flag: $1" >&2; exit 1 ;;
            esac
            [ "$#" -ge 2 ] || { echo "WORKLOAD_OPTIONS needs a value for $1" >&2; exit 1; }
            shift 2
        done
    fi
    if [ -n "$pubsub_workloads" ]; then
        set -f
        set -- ${WORKLOAD_OPTIONS:-}
        while [ "$#" -gt 0 ]; do
            case $1 in
                --warmup-seconds|--value-size|--window) ;;
                *) echo "pub/sub workloads do not support WORKLOAD_OPTIONS flag: $1" >&2; exit 1 ;;
            esac
            [ "$#" -ge 2 ] || { echo "WORKLOAD_OPTIONS needs a value for $1" >&2; exit 1; }
            shift 2
        done
    fi
    memory_run() {
        taskset -c "$CLIENT_CPUS" "$client" ${WORKLOAD_OPTIONS:-} \
            --port "$PORT" --threads "$CLIENT_THREADS" --connections "$conns" \
            --workload "$memory_workload" --seconds "${WORKLOAD_SECONDS:-10}" \
            --seed "$pass" "$@" || {
                memory_status=$?
                echo "memory workload failed: line=$line pass=$pass cpus=$n workload=$workload variant=$variant connections=$conns (exit $memory_status)" >&2
                return "$memory_status"
            }
    }
    # Only this mode changes cleanup; the workflow's registered-session cleanup
    # also handles cancellation on the shared runner.
    trap '[ -z "$server" ] || { kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; }' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    for n in ${WORKLOAD_CPUS:-1 2}; do
        placement_for_count "$n" "$((total - n < 1 ? 1 : total - n < 16 ? total - n : 16))" || continue
        pass=1
        while [ "$pass" -le "${WORKLOAD_PASSES:-3}" ]; do
            order="reference reference-aof firn-$n firn-aof-$n"
            if [ -n "${WORKLOAD_IMAGES:-}" ]; then
                order=reference
                for pair in $IMAGES; do
                    order="$order image-${pair%%=*}"
                done
            fi
            if [ -n "${WORKLOAD_SERVERS:-}" ]; then
                order=
                for selected in $WORKLOAD_SERVERS; do
                    case $selected in
                        firn)
                            if [ -n "${WORKLOAD_IMAGES:-}" ]; then
                                for pair in $IMAGES; do
                                    order="$order image-${pair%%=*}"
                                done
                            else
                                order="$order firn-$n"
                            fi
                            ;;
                        dragonfly|garnet|dragonfly-latest|garnet-latest) order="$order $selected-$n" ;;
                        *) order="$order $selected" ;;
                    esac
                done
                selected_order=
                for line in $order; do
                    if available "$line"; then
                        selected_order="$selected_order $line"
                    else
                        echo "skip,$line,no executable"
                    fi
                done
                [ -n "$selected_order" ] || {
                    echo "WORKLOAD_SERVERS has no available server to measure" >&2
                    exit 1
                }
                order=$selected_order
            fi
            if [ $((pass % 2)) -eq 0 ]; then
                reversed=
                for line in $order; do
                    reversed="$line $reversed"
                done
                order=$reversed
            fi
            for workload in $workloads; do
                workload_order=$order
                case $workload in
                    pubsub-channel|pubsub-pattern|scan-set|scan-hash|scan-zset)
                        case $workload in
                            scan-*) depth_csv=scan.csv; depth_label=scan ;;
                            *) depth_csv=pubsub.csv; depth_label=pub/sub ;;
                        esac
                        # The AOF lines add nothing to a command that is never
                        # written to the file.
                        if [ -z "${WORKLOAD_SERVERS:-}${WORKLOAD_IMAGES:-}" ]; then
                            workload_order="reference firn-$n"
                            if [ $((pass % 2)) -eq 0 ]; then
                                workload_order="firn-$n reference"
                            fi
                        fi
                        for line in $workload_order; do
                            if ! available "$line"; then
                                echo "skip,$line,no executable"
                                continue
                            fi
                            start "$line"
                            unsupported=
                            for conns in ${WORKLOAD_CONNECTIONS:-50}; do
                                for depth in ${WORKLOAD_DEPTHS:-16 1}; do
                                    [ -z "$unsupported" ] || continue
                                    workload_begin
                                    status=0
                                    result=$(taskset -c "$CLIENT_CPUS" "$client" ${WORKLOAD_OPTIONS:-} \
                                        --port "$PORT" --threads "$CLIENT_THREADS" --connections "$conns" \
                                        --workload "$workload" --seconds "${WORKLOAD_SECONDS:-10}" \
                                        --pipeline "$depth" --client-work-file "$OUT/workload-work") || status=$?
                                    if [ "$status" -eq 3 ]; then
                                        case $line in
                                            firn-*|image-*)
                                                echo "$line does not support $workload" >&2
                                                exit 1
                                                ;;
                                        esac
                                        echo "skip,$line,$workload unsupported"
                                        unsupported=1
                                        continue
                                    fi
                                    if [ "$status" -ne 0 ]; then
                                        echo "$depth_label workload failed: line=$line pass=$pass cpus=$n workload=$workload connections=$conns pipeline=$depth (exit $status)" >&2
                                        exit "$status"
                                    fi
                                    workload_end "$line" "$conns" "$depth"
                                    echo "$line,$pass,$n,$result" | tee -a "$OUT/$depth_csv"
                                done
                            done
                            # Profile only after every measured run on this
                            # server, so that no measured run follows an
                            # unmeasured one; a supported firn line, pass 1.
                            case $line in firn-*|image-*) profiled=1 ;; *) profiled= ;; esac
                            if [ -n "$PERF" ] && [ -n "$profiled" ] && [ "$pass" -eq 1 ]; then
                                for conns in ${WORKLOAD_CONNECTIONS:-50}; do
                                    for depth in ${WORKLOAD_DEPTHS:-16 1}; do
                                        name="$line-$n-$workload-$conns-$depth"
                                        "$PERF" record -F "${PERF_FREQUENCY:-4999}" -p "$server" \
                                            -o "$OUT/perf-$name.data" >/dev/null 2>&1 &
                                        recorder=$!
                                        sleep 1
                                        # The profile is evidence about a measured cell,
                                        # never part of it: a profile that cannot be
                                        # taken (no usable perf, a recorder that fails
                                        # to start) is reported and does not stop the
                                        # run, whose measurements are already written.
                                        taskset -c "$CLIENT_CPUS" "$client" ${WORKLOAD_OPTIONS:-} \
                                            --port "$PORT" --threads "$CLIENT_THREADS" --connections "$conns" \
                                            --workload "$workload" --seconds "${WORKLOAD_SECONDS:-10}" \
                                            --pipeline "$depth" >/dev/null ||
                                            echo "skip,profile,$name: the profiling client failed"
                                        kill -INT "$recorder" 2>/dev/null || true
                                        wait "$recorder" || true
                                        if "$PERF" report -i "$OUT/perf-$name.data" --stdio --no-children \
                                            --sort dso,symbol --percent-limit 0.5 -g none >"$OUT/profile-$name.txt" 2>/dev/null; then
                                            echo "== profile $name"
                                            grep -v '^#' "$OUT/profile-$name.txt" | grep -v '^$' | head -25
                                        else
                                            rm -f "$OUT/profile-$name.txt"
                                            echo "skip,profile,$name: perf report failed"
                                        fi
                                        rm -f "$OUT/perf-$name.data"
                                    done
                                done
                            fi
                            stop
                            server=
                        done
                        continue
                        ;;
                    zunionstore|zinterstore|zmpop)
                        # Every line runs without the append-only file, as in the
                        # pub/sub workloads, so that the default lines are the two
                        # of those.
                        if [ -z "${WORKLOAD_SERVERS:-}${WORKLOAD_IMAGES:-}" ]; then
                            workload_order="reference firn-$n"
                            if [ $((pass % 2)) -eq 0 ]; then
                                workload_order="firn-$n reference"
                            fi
                        fi
                        layouts=shared
                        case $workload in zunionstore|zinterstore) layouts="shared per-connection" ;; esac
                        for line in $workload_order; do
                            if ! available "$line"; then
                                echo "skip,$line,no executable"
                                continue
                            fi
                            for layout in $layouts; do
                                # A fresh server for each layout: the sets of
                                # the other layout are not left behind in it.
                                start "$line"
                                layout_option=
                                cell=$workload
                                case $workload in zunionstore|zinterstore) layout_option="--layout $layout"; cell=$workload-$layout ;; esac
                                for conns in ${WORKLOAD_CONNECTIONS:-50}; do
                                    for depth in ${WORKLOAD_DEPTHS:-16 1}; do
                                        workload_begin
                                        status=0
                                        # layout_option is two words, or none.
                                        result=$(taskset -c "$CLIENT_CPUS" "$client" ${WORKLOAD_OPTIONS:-} \
                                            --port "$PORT" --threads "$CLIENT_THREADS" --connections "$conns" \
                                            --workload "$workload" --seconds "${WORKLOAD_SECONDS:-10}" \
                                            --pipeline "$depth" $layout_option \
                                            --client-work-file "$OUT/workload-work") || status=$?
                                        if [ "$status" -ne 0 ]; then
                                            echo "sorted-set workload failed: line=$line pass=$pass cpus=$n workload=$cell connections=$conns pipeline=$depth (exit $status)" >&2
                                            exit "$status"
                                        fi
                                        workload_end "$line" "$conns" "$depth" zset-limited.csv
                                        # The client's row is workload,connections,
                                        # commands,seconds,rate,p50,p99.
                                        echo "$line,$pass,$n,$cell,$conns,$depth,$(printf '%s\n' "$result" | cut -d, -f3-)" | tee -a "$OUT/zset.csv"
                                    done
                                done
                                cell=
                                stop
                                server=
                            done
                        done
                        continue
                        ;;
                    handshake|client-list)
                        if [ -z "${WORKLOAD_SERVERS:-}${WORKLOAD_IMAGES:-}" ]; then
                            workload_order="reference firn-$n"
                            if [ $((pass % 2)) -eq 0 ]; then
                                workload_order="firn-$n reference"
                            fi
                        fi
                        for line in $workload_order; do
                            if ! available "$line"; then
                                echo "skip,$line,no executable"
                                continue
                            fi
                            start "$line"
                            for conns in ${WORKLOAD_CONNECTIONS:-50}; do
                                workload_begin
                                result=$(taskset -c "$CLIENT_CPUS" "$client" ${WORKLOAD_OPTIONS:-} \
                                    --port "$PORT" --threads "$CLIENT_THREADS" --connections "$conns" \
                                    --workload "$workload" --seconds "${WORKLOAD_SECONDS:-10}" \
                            --client-work-file "$OUT/workload-work")
                                workload_end "$line" "$conns"
                                echo "$line,$pass,$n,$result" | tee -a "$OUT/workloads.csv"
                            done
                            stop
                            server=
                        done
                        continue
                        ;;
                esac
                case $workload in
                    evict-zipf|session-set-limits|session-get-limits)
                        # Each sample starts with empty memory and a fresh AOF,
                        # including twins and additional connection counts.
                        memory_workload=${workload%-limits}
                        variants=eviction
                        if [ "$workload" != evict-zipf ]; then
                            variants="unlimited unlimited-twin nonbinding nonbinding-twin"
                            if [ $((pass % 2)) -eq 0 ]; then
                                variants="nonbinding-twin nonbinding unlimited-twin unlimited"
                            fi
                        fi
                        for conns in ${WORKLOAD_CONNECTIONS:-50}; do
                            for line in $workload_order; do
                                if ! available "$line"; then
                                    echo "skip,$line,no executable"
                                    continue
                                fi
                                for variant in $variants; do
                                    start "$line"
                                    if [ "$variant" = eviction ]; then
                                        result=$(memory_run)
                                        echo "$line,$pass,$n,$result" | tee -a "$OUT/evict-zipf.csv"
                                        rates=$(printf '%s\n' "$result" | cut -d, -f1-7)
                                        echo "$line,$pass,$n,$rates" | tee -a "$OUT/workloads.csv"
                                    else
                                        case $variant in
                                            unlimited*) limit=0 ;;
                                            nonbinding*) limit=68719476736 ;;
                                        esac
                                        result=$(memory_run --maxmemory "$limit")
                                        # Seven rate columns followed by the actual
                                        # parsed settings; keep both as CSV artifacts.
                                        rates=$(printf '%s\n' "$result" | cut -d, -f1-7)
                                        settings=$(printf '%s\n' "$result" | cut -d, -f8-)
                                        echo "$line-$variant,$pass,$n,$rates" | tee -a "$OUT/workloads.csv"
                                        echo "$line-$variant,$pass,$n,$memory_workload,$conns,$settings" | tee -a "$OUT/session-limits-settings.csv"
                                    fi
                                    stop
                                    server=
                                done
                            done
                        done
                        continue
                        ;;
                esac
                for line in $workload_order; do
                    if ! available "$line"; then
                        echo "skip,$line,no executable"
                        continue
                    fi
                    start "$line"
                    if [ "$workload" = session-get ]; then
                        taskset -c "$CLIENT_CPUS" "$client" --port "$PORT" --fill 1000000
                        rss=$(awk '/^VmRSS:/ { print $2; found=1 } END { if (!found) exit 1 }' "/proc/$server/status")
                        echo "$line,$pass,$n,$workload,1000000,$rss" | tee -a "$OUT/workloads-memory.csv"
                    fi
                    for conns in ${WORKLOAD_CONNECTIONS:-50}; do
                        workload_begin
                        result=$(taskset -c "$CLIENT_CPUS" "$client" --port "$PORT" \
                            --threads "$CLIENT_THREADS" --connections "$conns" \
                            --workload "$workload" --seconds "${WORKLOAD_SECONDS:-10}" \
                            --client-work-file "$OUT/workload-work")
                        workload_end "$line" "$conns"
                        echo "$line,$pass,$n,$result" | tee -a "$OUT/workloads.csv"
                    done
                    # Profile only after every measured run on this server, so
                    # no measured run follows an unmeasured one here.
                    case $line in firn-*|image-*) profiled=1 ;; *) profiled= ;; esac
                    if [ -n "$PERF" ] && [ -n "$profiled" ] && [ "$pass" -eq 1 ]; then
                        for conns in ${WORKLOAD_CONNECTIONS:-50}; do
                            name="$line-$n-$workload-$conns"
                            "$PERF" record -F "${PERF_FREQUENCY:-4999}" -p "$server" \
                                -o "$OUT/perf-$name.data" >/dev/null 2>&1 &
                            recorder=$!
                            sleep 1
                            taskset -c "$CLIENT_CPUS" "$client" --port "$PORT" \
                                --threads "$CLIENT_THREADS" --connections "$conns" \
                                --workload "$workload" --seconds "${WORKLOAD_SECONDS:-10}" >/dev/null
                            kill -INT "$recorder"
                            wait "$recorder" || true
                            "$PERF" report -i "$OUT/perf-$name.data" --stdio --no-children \
                                --sort dso,symbol --percent-limit 0.5 -g none >"$OUT/profile-$name.txt" 2>/dev/null
                            rm -f "$OUT/perf-$name.data"
                            echo "== profile $name"
                            grep -v '^#' "$OUT/profile-$name.txt" | grep -v '^$' | head -25
                        done
                    fi
                    stop
                    server=
                done
            done
            pass=$((pass + 1))
        done
    done
    exit 0
fi

# The quick comparison, for the loop of changing firn and measuring again:
# firn on QUICK_CPUS server CPUs against the fastest of Garnet and Dragonfly,
# which led every test of the scaling run. Those two are measured once per
# CPU count and client count and kept in quick-ref-<n>-<clients>.csv, with
# its CPU lists in the adjacent .placement file, until QUICK_REFRESH is set
# or the placement changes; nothing
# is verified. Its rates are its own: its client is not the suite's.
if [ "$MODE" = quick ]; then
    n=${QUICK_CPUS:-4}
    total=$(nproc)
    all="set get incr lpush rpop sadd hset zadd lrange_100 mset"
    select_placement "$n" "${QUICK_CLIENTS:-$((total - n < 1 ? 1 : total - n < 16 ? total - n : 16))}"
    reference="$OUT/quick-ref-$n-$CLIENT_THREADS.csv"
    reference_placement="$SERVER_CPUS/$CLIENT_CPUS"
    if [ -n "$QUICK_REFRESH" ] || [ ! -s "$reference" ] ||
        [ "$(cat "$reference.placement" 2>/dev/null || true)" != "$reference_placement" ]; then
        : >"$reference.new"
        for line in "garnet-$n" "dragonfly-$n"; do
            if available "$line"; then
                quick_measure "$line" "$reference.new" "$all"
            else
                echo "skip,$line,no executable"
            fi
        done
        mv "$reference.new" "$reference"
        echo "$reference_placement" >"$reference.placement"
    fi
    line=${QUICK_LINE:-firn}-$n
    : >"$OUT/quick-$n.csv"
    quick_measure "$line" "$OUT/quick-$n.csv" "${QUICK_TESTS:-$all}"
    # The ratio every test is asked to reach, the owner's aim of 2026-10-02.
    awk -F, -v target="${QUICK_TARGET:-1.4}" -v n="$n" -v line="$line" '
        FNR == NR { if ($3 + 0 > best[$2]) { best[$2] = $3 + 0; by[$2] = $1 } next }
        FNR == 1 {
            printf "%-11s %9s %9s %-12s %6s\n", "n=" n, line, "best", "", "ratio"
        }
        {
            ratio = $3 / best[$2]
            if (ratio < target) below++
            printf "%-11s %9.0f %9.0f %-12s %6.2f %s\n", $2, $3 / 1000,
                best[$2] / 1000, by[$2], ratio, (ratio < target ? "BELOW" : "")
        }
        END { printf "%d of %d below %s\n", below, FNR, target }' \
        "$reference" "$OUT/quick-$n.csv"
    exit 0
fi

# The scaling run: on each server CPU count n in SCALE, servers and clients
# occupy distinct physical cores selected by placement, with one client
# thread per client CPU up to 16; every line is checked on n CPUs, a pilot
# sizes the runs for n, and then PASSES passes measure the lines interleaved.
if [ "$MODE" = scale ]; then
    total=$(nproc)
    SUITE_TESTS=${SCALE_TESTS:-"set get incr lpush rpop sadd hset zadd lrange_100 mset"}
    PIPELINES=${SCALE_PIPELINES:-16}
    for n in ${SCALE:-2 4 8 16}; do
        # quick_client starts one process per client CPU and counts
        # CLIENT_THREADS of them, so the two must name the same CPUs.
        placement_for_count "$n" "$((total - n < 1 ? 1 : total - n < 16 ? total - n : 16))" || continue
        # The -latest lines run where REDIS_LATEST, VALKEY_LATEST,
        # DRAGONFLY_LATEST and GARNET_LATEST name their servers, and are
        # skipped as absent where they do not.
        lines="reference valkey-io dragonfly-$n garnet-$n firn-$n firn-base-$n redis-latest valkey-latest valkey-io-latest dragonfly-latest-$n garnet-latest-$n"
        for line in $lines; do
            if available "$line"; then
                verify_suite "$line"
            else
                echo "skip,$line,no executable"
            fi
        done
        pilot
        pass=1
        while [ "$pass" -le "$PASSES" ]; do
            for line in $lines; do
                if available "$line"; then
                    suite_run "$line" "pass $pass" "$n server CPUs"
                fi
            done
            pass=$((pass + 1))
        done
    done
    exit 0
fi

if [ "$MODE" = suite ]; then
    two="reference valkey valkey-io dragonfly-2 garnet-2 firn-2 firn-base-2"
    one="reference valkey dragonfly-1 garnet-1 firn-1 firn-base-1"
    for line in $two; do
        if available "$line"; then
            verify_suite "$line"
        else
            echo "skip,$line,no executable"
        fi
    done
    select_placement 2 2
    pilot
    pass=1
    while [ "$pass" -le "$PASSES" ]; do
        select_placement 2 2
        for line in $two; do
            if available "$line"; then
                suite_run "$line" "pass $pass" "2 server CPUs"
            fi
        done
        select_placement 1 3
        for line in $one; do
            if available "$line"; then
                suite_run "$line" "pass $pass" "1 server CPU"
            fi
        done
        pass=$((pass + 1))
    done
    exit 0
fi

lines="reference firn-2 firn-1 $baselines reference-aof firn-aof-2"
for line in $lines; do
    verify "$line"
done
for line in reference firn-2 reference-aof firn-aof-2; do
    verify_expiry "$line"
done
for line in reference-aof firn-aof-2; do
    verify_restart "$line"
done
for line in reference firn-2; do
    verify_idle "$line"
    verify_active "$line"
done
if [ "$MODE" = verify ]; then
    exit 0
fi
round=1
while [ "$round" -le "$ROUNDS" ]; do
    for line in $lines; do
        measure "$line" "$round"
    done
    round=$((round + 1))
done
