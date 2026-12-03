#!/bin/sh
# Runs a command with TMPDIR set to a private root and leaves nothing behind.
#
#   clean-tmp.sh COMMAND [ARGUMENT...]
#   clean-tmp.sh --self-test
#
# Every file a test or a program under test makes through the host's temporary
# directory lies under the root. A case that must keep its files in memory
# makes them under a second private root in /dev/shm, which the command finds
# in FIRN_TESTS_SHM (FIRN_TESTS_SHM_BASE names another directory for /dev/shm);
# it is the same root in every rule below, and has the lock's name. When the
# command ends, the run fails if anything is left in a root, and the roots are
# removed either way. On SIGINT, SIGTERM or SIGHUP the command gets a few
# seconds to end itself, and then the processes known to belong to this run are
# stopped before the roots are removed. A run that SIGKILL ends leaves its
# roots for the next run, which removes the roots of every run whose lock
# nobody holds.
#
# A process is known to belong to a run in two ways only: it descended from the
# command while the command still ran (recorded with its start time, so that a
# number a later process has taken is not matched), or its working directory,
# executable or an open file lies under a root of the run, a path made unique
# by mktemp. A process is never found by the command's number after the command
# ended, by name, by session or by process group.
#
# Needs Linux: /proc, flock and setsid.

unset CDPATH

# Prints the resolved path of the directory $1, the form in which /proc names
# the files of a process, or fails if there is no such directory.
canonical_directory() {
    cd -- "$1" 2>/dev/null && pwd -P
}

# Prints "pid start" for the process $1 and each of its descendants, in any
# process group.
snapshot() {
    cat /proc/[0-9]*/stat 2>/dev/null | awk -v root="$1" '
        {
            pid = $1
            rest = $0
            sub(/^[0-9]+ \(.*\) /, "", rest)
            split(rest, field, " ")
            parent[pid] = field[2]
            start[pid] = field[20]
        }
        END {
            wanted[root] = 1
            do {
                grew = 0
                for (pid in parent)
                    if (!(pid in wanted) && (parent[pid] in wanted)) {
                        wanted[pid] = 1
                        grew = 1
                    }
            } while (grew)
            for (pid in wanted)
                if (pid in start)
                    print pid, start[pid]
        }'
}

# Prints the pids of the processes of the snapshot file $1 that still run: the
# same start time, and not a zombie.
snapshot_alive() {
    [ -s "$1" ] || return 0
    cat /proc/[0-9]*/stat 2>/dev/null | awk '
        NR == FNR { want[$1] = $2; next }
        {
            pid = $1
            rest = $0
            sub(/^[0-9]+ \(.*\) /, "", rest)
            split(rest, field, " ")
            if ((pid in want) && field[20] == want[pid] && field[1] != "Z")
                print pid
        }' "$1" -
}

# Prints the pids, other than this shell's, of the processes whose working
# directory, executable or an open file lies under the directory $1.
holders() {
    find /proc/[0-9]*/ -maxdepth 2 \( -path '*/cwd' -o -path '*/exe' -o -path '*/fd/*' \) \
        -printf '%p\t%l\n' 2>/dev/null | awk -F '\t' -v dir="$1" -v self="$$" '
        {
            split($1, part, "/")
            pid = part[3]
            target = $2
            if (pid != self && (target == dir || index(target, dir "/") == 1 \
                || target == dir " (deleted)" || index(target, dir " (deleted)/") == 1))
                seen[pid] = 1
        }
        END { for (pid in seen) print pid }'
}

# Ends the processes that belong to a run: those of the snapshot file $1, if one
# is given, and those that hold one of the roots $2... Prints them and returns
# 1 if there were any.
reap_processes() {
    rp_snapshot=$1
    shift
    rp_round=0
    rp_stopped=
    while [ "$rp_round" -lt 20 ]; do
        rp_pids=$({
            [ -z "$rp_snapshot" ] || snapshot_alive "$rp_snapshot"
            for rp_root in "$@"; do holders "$rp_root"; done
        } | sort -u | tr '\n' ' ')
        [ -n "${rp_pids% }" ] || break
        rp_stopped="$rp_stopped $rp_pids"
        # shellcheck disable=SC2086
        kill -KILL $rp_pids 2>/dev/null
        rp_round=$((rp_round + 1))
        sleep 0.1
    done
    [ -z "$rp_stopped" ] && return 0
    echo "clean-tmp: stopped processes of the run that were still alive:$rp_stopped" >&2
    return 1
}

# Removes the directory $1 and, if it cannot, says what it holds and returns 1.
remove_root() {
    [ -e "$1" ] || return 0
    rm -rf "$1" 2>/dev/null || { sleep 0.2; rm -rf "$1" 2>/dev/null; }
    [ ! -e "$1" ] && return 0
    echo "clean-tmp: cannot remove $1; it holds:" >&2
    ls -la "$1" >&2
    return 1
}

# Removes the roots of each run whose lock nobody holds.
sweep() {
    for sweep_lock in "$base"/firn-tests-root.??????; do
        [ -f "$sweep_lock" ] || continue
        (
            flock -n 9 || exit 0
            sweep_shm=
            [ -z "$shm_base" ] || sweep_shm=$shm_base/${sweep_lock##*/}.d
            reap_processes "" "$sweep_lock.d" ${sweep_shm:+"$sweep_shm"}
            remove_root "$sweep_lock.d"
            [ -z "$sweep_shm" ] || remove_root "$sweep_shm"
            rm -f "$sweep_lock"
        ) 9<"$sweep_lock"
    done
}

# Ends the run: stops the processes that are its own, requires the roots to be
# empty, removes them. $1 is the snapshot file of the command, or empty.
# Returns 1 if the run left a process or a file behind.
finish() {
    finish_status=0
    reap_processes "$1" "$root" ${shm_root:+"$shm_root"} || finish_status=1
    left=$(find "$root" ${shm_root:+"$shm_root"} -mindepth 1 -maxdepth 2 2>/dev/null | head -n 50)
    if [ -n "$left" ]; then
        echo "clean-tmp: the run left these under its temporary root $root${shm_root:+ and $shm_root}:" >&2
        echo "$left" >&2
        finish_status=1
    fi
    remove_root "$root" || finish_status=1
    [ -z "$shm_root" ] || remove_root "$shm_root" || finish_status=1
    rm -f "$lock"
    return "$finish_status"
}

# Prints the command's pid while it has not ended.
command_running() {
    awk '{ rest = $0; sub(/^[0-9]+ \(.*\) /, "", rest); split(rest, field, " ")
           if (field[1] != "Z") print $1 }' "/proc/$command_pid/stat" 2>/dev/null
}

# A stop signal reached the run: the command still runs and is not yet reaped,
# so what descends from it is recorded before anything is stopped.
stop_run() {
    trap - INT TERM HUP
    snapshot "$command_pid" > "$lock.snapshot" 2>/dev/null
    /bin/kill -s TERM -- "-$command_pid" 2>/dev/null || kill -s TERM -- "-$command_pid" 2>/dev/null
    stop_wait=0
    while [ "$stop_wait" -lt 50 ] && [ -n "$(command_running)" ]; do
        stop_wait=$((stop_wait + 1))
        sleep 0.1
    done
    finish "$lock.snapshot"
    rm -f "$lock.snapshot"
    exit 1
}

run() {
    [ -d /proc/self ] || { echo "clean-tmp: needs Linux's /proc" >&2; exit 2; }
    command -v flock > /dev/null && command -v setsid > /dev/null \
        || { echo "clean-tmp: needs flock and setsid" >&2; exit 2; }
    # /proc names a file by its resolved path, which the roots must match.
    base=$(canonical_directory "${TMPDIR:-/tmp}") \
        || { echo "clean-tmp: cannot enter the temporary directory ${TMPDIR:-/tmp}" >&2; exit 2; }
    shm_base=$(canonical_directory "${FIRN_TESTS_SHM_BASE-/dev/shm}") && [ -w "$shm_base" ] || shm_base=
    sweep
    attempt=0
    while :; do
        lock=$(mktemp "$base/firn-tests-root.XXXXXX") || exit 2
        exec 9>>"$lock"
        # A sweep may take a lock of a run that has not locked it yet, and
        # remove it: then the run starts over.
        if flock -n 9 && [ -e "$lock" ]; then
            if [ -z "$shm_base" ]; then
                shm_root=
                break
            fi
            # The in-memory root has the lock's name, so that the next run finds
            # it from the lock. A name taken there is another run's: start over.
            shm_root=$shm_base/${lock##*/}.d
            mkdir "$shm_root" 2>/dev/null && break
            rm -f "$lock"
        fi
        attempt=$((attempt + 1))
        [ "$attempt" -lt 20 ] || { echo "clean-tmp: cannot take a lock under $base" >&2; exit 2; }
    done
    root="$lock.d"
    mkdir "$root" || exit 2
    trap 'stop_run' INT TERM HUP
    # setsid gives the command a process group of its own, which a stop signal
    # reaches whole. The lock, fd 9, is not passed on: a program under test
    # counts its open files.
    TMPDIR=$root FIRN_TESTS_SHM=$shm_root setsid "$@" 9>&- &
    command_pid=$!
    status=0
    wait "$command_pid" || status=$?
    trap - INT TERM HUP
    finish "" || [ "$status" -ne 0 ] || status=1
    exit "$status"
}

# ---- the self-test ----

failures=0
ok=true

# Reports the case named by $check_name as passed if $ok is still true, with
# the seconds since the case before it ended.
report() {
    report_now=$(date +%s.%N)
    report_took=$(awk -v from="$case_start" -v to="$report_now" 'BEGIN { printf "%.1f", to - from }')
    if $ok; then
        echo "ok: $check_name (${report_took} s)"
    else
        echo "FAILED: $check_name (${report_took} s)" >&2
        failures=$((failures + 1))
    fi
    ok=true
    case_start=$report_now
}

# Fails the case unless the arguments, run as a command, succeed.
require() {
    "$@" || { ok=false; echo "  required, and not so: $*" >&2; }
}

empty_directory() {
    [ -z "$(ls -A "$1")" ]
}

alive() {
    awk '{ rest = $0; sub(/^[0-9]+ \(.*\) /, "", rest); split(rest, field, " ")
           exit (field[1] == "Z") }' "/proc/$1/stat" 2>/dev/null
}

# Waits up to 10 s for a non-empty file under the directory $1 whose path below
# it matches the glob $2. The glob is expanded on every poll: the root of a run
# is made after the run starts, so a glob expanded once at the call, before the
# root exists, would stay as typed and never match.
wait_for_file() {
    wait_n=0
    while [ "$wait_n" -lt 100 ]; do
        for wait_file in "$1"/$2; do
            [ -s "$wait_file" ] && return 0
        done
        wait_n=$((wait_n + 1))
        sleep 0.1
    done
    return 1
}

contains() {
    case $1 in *"$2"*) return 0 ;; *) return 1 ;; esac
}

# Makes the root of a dead run named firn-tests-root.$1 in the sandbox, with a
# writer under it in a process group of its own, and runs the script with
# TMPDIR=$2. Leaves in dead_writer the writer's pid for the case to check.
dead_run_found_through() {
    : > "$sandbox/firn-tests-root.$1"
    mkdir "$sandbox/firn-tests-root.$1.d"
    (
        cd "$sandbox/firn-tests-root.$1.d" || exit 1
        setsid sh -c 'echo $$ > ../dead-writer; while :; do echo x >> data; sleep 0.05; done' > /dev/null 2>&1 &
    )
    wait_for_file "$sandbox" dead-writer
    dead_writer=$(cat "$sandbox/dead-writer" 2>/dev/null)
    TMPDIR=$2 sh "$script" true > /dev/null 2>&1
    rm -f "$sandbox/dead-writer"
    require test -n "$dead_writer"
    require empty_directory "$sandbox"
    if alive "$dead_writer"; then ok=false; kill -KILL "$dead_writer" 2>/dev/null; fi
}

self_test() {
    script=$0
    case $script in /*) ;; *) script=$PWD/$script ;; esac
    sandbox=$(mktemp -d) || exit 2
    case_start=$(date +%s.%N)
    cd / || exit 2
    sleep 300 &
    bystander=$!
    # The in-memory base of every run of the self-test lies beside the sandbox,
    # so that no case touches the host's /dev/shm.
    mkdir "$sandbox.shm" || exit 2
    FIRN_TESTS_SHM_BASE=$sandbox.shm
    export FIRN_TESTS_SHM_BASE
    trap 'kill "$bystander" 2>/dev/null; rm -rf "$sandbox" "$sandbox.shm" "$sandbox.link" "$sandbox.leftover-pid"' EXIT

    check_name="a file left in the root fails the run, which lists it and leaves nothing"
    out=$(TMPDIR=$sandbox sh "$script" sh -c 'echo x > "$TMPDIR/left-over"' 2>&1)
    rc=$?
    require test "$rc" -ne 0
    require contains "$out" left-over
    require empty_directory "$sandbox"
    report

    check_name="a clean command passes and leaves nothing"
    TMPDIR=$sandbox sh "$script" sh -c 'echo x > "$TMPDIR/f"; rm "$TMPDIR/f"' > /dev/null 2>&1
    rc=$?
    require test "$rc" -eq 0
    require empty_directory "$sandbox"
    report

    check_name="the command's own failure status is kept"
    TMPDIR=$sandbox sh "$script" sh -c 'exit 3' > /dev/null 2>&1
    rc=$?
    require test "$rc" -eq 3
    require empty_directory "$sandbox"
    report

    check_name="SIGTERM stops a writer in a process group of its own and removes the root"
    TMPDIR=$sandbox sh "$script" sh -c '
        test -d "$FIRN_TESTS_SHM" && echo x > "$FIRN_TESTS_SHM/state"
        setsid sh -c "echo \$\$ > \"\$TMPDIR/writer\"; cd \"\$TMPDIR\"; while :; do echo x >> data; sleep 0.05; done" &
        wait' > /dev/null 2>&1 &
    wrapper=$!
    wait_for_file "$sandbox" "firn-tests-root.??????.d/writer"
    writer=$(cat "$sandbox"/firn-tests-root.??????.d/writer 2>/dev/null)
    kill -TERM "$wrapper"
    wait "$wrapper"
    rc=$?
    require test "$rc" -ne 0
    require test -n "$writer"
    require empty_directory "$sandbox"
    require empty_directory "$sandbox.shm"
    if alive "$writer"; then ok=false; kill -KILL "$writer" 2>/dev/null; fi
    report

    check_name="the next run removes the root of a dead run and stops the writer under it"
    : > "$sandbox/firn-tests-root.DEAD01"
    mkdir "$sandbox/firn-tests-root.DEAD01.d"
    (
        cd "$sandbox/firn-tests-root.DEAD01.d" || exit 1
        setsid sh -c 'echo $$ > ../dead-writer; while :; do echo x >> data; sleep 0.05; done' > /dev/null 2>&1 &
    )
    wait_for_file "$sandbox" dead-writer
    dead_writer=$(cat "$sandbox/dead-writer" 2>/dev/null)
    TMPDIR=$sandbox sh "$script" true > /dev/null 2>&1
    rm -f "$sandbox/dead-writer"
    require test -n "$dead_writer"
    require empty_directory "$sandbox"
    if alive "$dead_writer"; then ok=false; kill -KILL "$dead_writer" 2>/dev/null; fi
    report

    check_name="the next run keeps the root of a live run and every other name"
    sh -c 'exec 9>"$1"; flock -n 9; exec sleep 300' sh "$sandbox/firn-tests-root.LIVE01" &
    holder=$!
    mkdir "$sandbox/firn-tests-root.LIVE01.d" "$sandbox/other.d"
    echo x > "$sandbox/firn-tests-root.LIVE01.d/kept"
    mkdir "$sandbox.shm/firn-tests-root.LIVE01.d" "$sandbox.shm/other.d"
    echo x > "$sandbox.shm/firn-tests-root.LIVE01.d/kept"
    : > "$sandbox/firn-tests-rootX"
    wait_n=0
    while flock -n "$sandbox/firn-tests-root.LIVE01" true && [ "$wait_n" -lt 50 ]; do
        wait_n=$((wait_n + 1))
        sleep 0.1
    done
    TMPDIR=$sandbox sh "$script" true > /dev/null 2>&1
    rc=$?
    require test "$rc" -eq 0
    require test -f "$sandbox/firn-tests-root.LIVE01.d/kept"
    require test -f "$sandbox/firn-tests-root.LIVE01"
    require test -d "$sandbox/other.d"
    require test -f "$sandbox/firn-tests-rootX"
    require test -f "$sandbox.shm/firn-tests-root.LIVE01.d/kept"
    require test -d "$sandbox.shm/other.d"
    require alive "$holder"
    report
    kill "$holder" 2>/dev/null
    wait "$holder" 2>/dev/null
    rm -rf "$sandbox/firn-tests-root.LIVE01" "$sandbox/firn-tests-root.LIVE01.d" "$sandbox/other.d" "$sandbox/firn-tests-rootX" \
        "$sandbox.shm/firn-tests-root.LIVE01.d" "$sandbox.shm/other.d"

    check_name="a process still running when the command ends fails the run and is stopped"
    leftover_file=$sandbox.leftover-pid
    TMPDIR=$sandbox LEFTOVER_PID_FILE=$leftover_file sh "$script" sh -c '
        setsid sh -c "cd \"\$TMPDIR\" && echo \$\$ > \"\$LEFTOVER_PID_FILE\"; while :; do echo x >> data; sleep 0.05; done" > /dev/null 2>&1 &
        n=0
        while [ ! -s "$LEFTOVER_PID_FILE" ] && [ "$n" -lt 100 ]; do n=$((n + 1)); sleep 0.05; done' > /dev/null 2>&1
    rc=$?
    leftover=$(cat "$leftover_file" 2>/dev/null)
    rm -f "$leftover_file"
    require test "$rc" -ne 0
    require test -n "$leftover"
    require empty_directory "$sandbox"
    if alive "$leftover"; then ok=false; kill -KILL "$leftover" 2>/dev/null; fi
    report

    check_name="a root is found through a TMPDIR that ends in a slash"
    dead_run_found_through SLASH1 "$sandbox/"
    report

    check_name="a root is found through a TMPDIR that is a symbolic link"
    ln -s "$sandbox" "$sandbox.link"
    dead_run_found_through LINK01 "$sandbox.link"
    rm -f "$sandbox.link"
    report

    check_name="the command gets an in-memory root of its own, which must be empty when it ends"
    TMPDIR=$sandbox sh "$script" sh -c 'test -d "$FIRN_TESTS_SHM"' > /dev/null 2>&1
    rc=$?
    require test "$rc" -eq 0
    require empty_directory "$sandbox"
    require empty_directory "$sandbox.shm"
    out=$(TMPDIR=$sandbox sh "$script" sh -c 'test -d "$FIRN_TESTS_SHM" && echo x > "$FIRN_TESTS_SHM/left-in-memory"' 2>&1)
    rc=$?
    require test "$rc" -ne 0
    require contains "$out" left-in-memory
    require empty_directory "$sandbox"
    require empty_directory "$sandbox.shm"
    report

    check_name="the next run removes the in-memory root of a dead run and stops the writer in it"
    : > "$sandbox/firn-tests-root.DEAD02"
    mkdir "$sandbox/firn-tests-root.DEAD02.d" "$sandbox.shm/firn-tests-root.DEAD02.d"
    (
        cd "$sandbox.shm/firn-tests-root.DEAD02.d" || exit 1
        setsid sh -c 'echo $$ > "$1"; while :; do echo x >> data; sleep 0.05; done' sh "$sandbox/dead-writer" > /dev/null 2>&1 &
    )
    wait_for_file "$sandbox" dead-writer
    dead_writer=$(cat "$sandbox/dead-writer" 2>/dev/null)
    TMPDIR=$sandbox sh "$script" true > /dev/null 2>&1
    rm -f "$sandbox/dead-writer"
    require test -n "$dead_writer"
    require empty_directory "$sandbox"
    require empty_directory "$sandbox.shm"
    if alive "$dead_writer"; then ok=false; kill -KILL "$dead_writer" 2>/dev/null; fi
    report

    check_name="a process that belongs to no run survives every case"
    require alive "$bystander"
    report

    if [ "$failures" -ne 0 ]; then
        echo "clean-tmp: $failures self-test cases failed" >&2
        exit 1
    fi
    echo "clean-tmp: self-test passed"
}

case ${1-} in
    --self-test) self_test ;;
    '') echo "usage: clean-tmp.sh COMMAND [ARGUMENT...] | --self-test" >&2; exit 2 ;;
    *) run "$@" ;;
esac
