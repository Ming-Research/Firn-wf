//! Adversarial cases for the order-tree walks that read sorted sets and stream
//! node trees through the ordered map's cursors (board item 453), beyond the
//! 300-member and 60-entry cases of `zset_ranges.rs` and `streams.rs`.
//!
//! The reference is Redis 7.2.16: the redis-server `REDIS_SERVER` names gets
//! the same commands as firn, and every reply is compared byte for byte
//! (`support::redis_oracle` checks the version). The cases add what those two
//! do not reach: trees of thousands of members or nodes, so deeper than two
//! levels; trees reshaped by removals, score updates and pops, whose nodes are
//! partly empty; every set size from one member up, built in three insertion
//! orders, to cross each point where a node splits; infinite, negative, zero
//! and fractional scores with members that are empty, prefixes of each other
//! or not ASCII; offsets and counts at the limits of a 64-bit integer; and
//! stream IDs at the top of their range.

use super::*;
use super::streams::{compare, firn_in, redis, stop, words};

/// A small deterministic generator, so that a failing case repeats.
struct Lcg(u64);

impl Lcg {
    fn next(&mut self, below: u64) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 33) % below
    }
}

fn line(text: &str) -> Vec<String> {
    text.split_whitespace().map(str::to_owned).collect()
}

fn lines(texts: &[String]) -> Vec<Vec<String>> {
    texts.iter().map(|text| line(text)).collect()
}

fn parts(items: &[&str]) -> Vec<String> {
    items.iter().map(|item| (*item).to_owned()).collect()
}

/// Runs the commands against firn and Redis, which both start empty.
fn against_redis(commands: &[Vec<String>]) {
    let directory = fixture_directory();
    let program = CompiledProgram::from_environment();
    let mut oracle = redis(directory.path(), false);
    let mut server = firn_in(&program, false);
    compare(&mut server, &mut oracle, commands);
    stop(server);
    stop(oracle);
}

const POOL: u64 = 2500;

fn pooled(index: u64) -> String {
    format!("m{index:05}")
}

/// A random score bound: a number below `top`, open about a quarter of the
/// time, and sometimes an infinity.
fn score_bound(rng: &mut Lcg, top: u64) -> String {
    match rng.next(14) {
        0 => "-inf".to_owned(),
        1 => "+inf".to_owned(),
        _ => {
            let open = if rng.next(4) == 0 { "(" } else { "" };
            format!("{open}{}", rng.next(top))
        }
    }
}

/// The reads of the churned set: by rank, by score, by member, the counts and
/// the ranks of members that may or may not be in it.
fn churn_reads(rng: &mut Lcg) -> Vec<String> {
    let mut texts = vec![
        "ZCARD z".to_owned(), "ZRANGE z 0 -1 WITHSCORES".to_owned(), "ZREVRANGE z 0 -1".to_owned(),
        "ZRANGE z -1 -1".to_owned(), "ZRANGE z 0 0 REV".to_owned(),
    ];
    for _ in 0..25 {
        let low = rng.next(2700) as i64 - 100;
        let high = rng.next(2700) as i64 - 100;
        texts.push(format!("ZRANGE z {low} {high}"));
        texts.push(format!("ZRANGE z {low} {high} REV WITHSCORES"));
    }
    for _ in 0..25 {
        let low = score_bound(rng, 100_000);
        let high = score_bound(rng, 100_000);
        let offset = rng.next(120);
        let count = rng.next(70) as i64 - 5;
        texts.push(format!("ZRANGE z {low} {high} BYSCORE LIMIT {offset} {count}"));
        texts.push(format!("ZRANGE z {high} {low} BYSCORE REV WITHSCORES LIMIT {offset} {count}"));
        texts.push(format!("ZRANGE z {low} {high} BYSCORE WITHSCORES"));
        texts.push(format!("ZCOUNT z {low} {high}"));
    }
    for _ in 0..8 {
        let low = pooled(rng.next(POOL + 600));
        let high = pooled(rng.next(POOL + 600));
        texts.push(format!("ZRANGE z [{low} ({high} BYLEX LIMIT 3 40"));
        texts.push(format!("ZLEXCOUNT z ({low} [{high}"));
    }
    for _ in 0..40 {
        let name = pooled(rng.next(POOL + 600));
        texts.push(format!("ZRANK z {name}"));
        texts.push(format!("ZREVRANK z {name} WITHSCORE"));
        texts.push(format!("ZSCORE z {name}"));
    }
    texts
}

/// A set of 2500 members, whose order tree is several levels deep, thinned
/// out, updated and popped in four rounds, each followed by reads. Removals
/// and score updates leave nodes partly empty and move members between nodes,
/// shapes that a set only filled never has.
#[test]
fn sorted_set_reads_follow_a_deep_tree_reshaped_by_removals_updates_and_pops() {
    let mut rng = Lcg(7);
    let mut commands = vec![
        words("CONFIG SET zset-max-listpack-entries 4000"),
        words("CONFIG SET zset-max-listpack-value 64"),
        words("DEL z"),
    ];
    let mut order: Vec<u64> = (0..POOL).collect();
    for index in (1..order.len()).rev() {
        let other = rng.next(index as u64 + 1) as usize;
        order.swap(index, other);
    }
    for chunk in order.chunks(50) {
        let mut text = "ZADD z".to_owned();
        for index in chunk {
            text.push_str(&format!(" {} {}", rng.next(100_000), pooled(*index)));
        }
        commands.push(line(&text));
    }
    commands.extend(lines(&churn_reads(&mut rng)));
    for round in 0..4 {
        let mut texts = Vec::new();
        for _ in 0..8 {
            let mut text = "ZREM z".to_owned();
            for _ in 0..50 {
                text.push_str(&format!(" {}", pooled(rng.next(POOL + 500))));
            }
            texts.push(text);
        }
        for _ in 0..100 {
            let delta = rng.next(10_000) as i64 - 5_000;
            texts.push(format!("ZINCRBY z {delta} {}", pooled(rng.next(POOL + 500))));
        }
        for _ in 0..6 {
            let mut text = "ZADD z".to_owned();
            for _ in 0..50 {
                text.push_str(&format!(" {} {}", rng.next(100_000), pooled(POOL + rng.next(600))));
            }
            texts.push(text);
        }
        texts.push("ZPOPMIN z 40".to_owned());
        texts.push("ZPOPMAX z 25".to_owned());
        for turn in 0..30 {
            texts.push(if turn % 2 == 0 { "ZPOPMIN z".to_owned() } else { "ZPOPMAX z".to_owned() });
        }
        let low = rng.next(500);
        texts.push(format!("ZREMRANGEBYRANK z {low} {}", low + rng.next(120)));
        let first = rng.next(90_000);
        texts.push(format!("ZREMRANGEBYSCORE z {first} {}", first + rng.next(3_000)));
        texts.push(format!("ZRANGESTORE c{round} z 0 -1"));
        texts.push(format!("ZREMRANGEBYRANK c{round} 1 -2"));
        texts.push(format!("ZRANGE c{round} 0 -1 WITHSCORES"));
        commands.extend(lines(&texts));
        commands.extend(lines(&churn_reads(&mut rng)));
    }
    commands.extend(lines(&[
        "ZRANDMEMBER z 100000 WITHSCORES".to_owned(), "ZRANDMEMBER z 100000".to_owned(),
        "ZRANGESTORE all z 0 -1".to_owned(), "ZREMRANGEBYSCORE all -inf +inf".to_owned(), "EXISTS all".to_owned(),
        "ZPOPMIN z 5000".to_owned(), "EXISTS z".to_owned(), "ZRANGE z 0 -1".to_owned(),
    ]));
    against_redis(&commands);
}

/// The member names of the edge-value sets: empty, prefixes of each other,
/// long, and with bytes above ASCII, each made unique by its index.
fn edge_name(index: u64) -> String {
    match index {
        0 => String::new(),
        _ => match index % 6 {
            0 => format!("k{index:03}"),
            1 => format!("k{index:03}{}", "z".repeat((index % 50) as usize)),
            2 => format!("\u{e9}{index:03}"),
            3 => format!("{}{index}", "a".repeat(1 + (index % 40) as usize)),
            4 => format!("\u{7f}{index}"),
            _ => format!("k{}", index),
        },
    }
}

const EDGE_MEMBERS: u64 = 300;

fn edge_score(index: u64) -> &'static str {
    ["-inf", "+inf", "-5", "-0.5", "0", "0.1", "0.25", "3.5", "1e10", "1e300"][(index % 10) as usize]
}

fn edge_fill(key: &str, score: impl Fn(u64) -> String) -> Vec<Vec<String>> {
    let mut commands = vec![words(&format!("DEL {key}"))];
    for step in 0..EDGE_MEMBERS {
        let index = (step * 137) % EDGE_MEMBERS;
        commands.push(vec!["ZADD".to_owned(), key.to_owned(), score(index), edge_name(index)]);
    }
    commands.push(words(&format!("ZCARD {key}")));
    commands
}

/// Scores of every kind, shared by many members, against bounds of every kind,
/// then every member's rank; and a set whose members all score +inf, read by
/// member with bounds that are empty, prefixes of members or not ASCII.
#[test]
fn sorted_set_reads_over_infinite_negative_and_fractional_scores_and_odd_members() {
    const BOUNDS: [&str; 25] = [
        "-inf", "+inf", "inf", "(-inf", "(+inf", "-5", "(-5", "-0.5", "0", "(0", "-0", "0.1", "(0.1", "0.25",
        "1", "(1", "3.5", "(3.5", "1e10", "(1e10", "1e300", "(1e300", "-1e300", "abc", "(",
    ];
    const LIMITS: [&str; 5] = ["", "LIMIT 0 7", "LIMIT 5 -1", "LIMIT 101 20", "LIMIT 0 0"];
    let mut commands = vec![
        words("CONFIG SET zset-max-listpack-entries 1000"),
        words("CONFIG SET zset-max-listpack-value 1000"),
    ];
    commands.extend(edge_fill("w", |index| edge_score(index).to_owned()));
    commands.extend(edge_fill("q", |_| "+inf".to_owned()));
    for (row, low) in BOUNDS.iter().enumerate() {
        for (column, high) in BOUNDS.iter().enumerate() {
            let limit = LIMITS[(row * 3 + column) % LIMITS.len()];
            commands.push(line(&format!("ZRANGE w {low} {high} BYSCORE WITHSCORES {limit}")));
            commands.push(line(&format!("ZRANGE w {high} {low} BYSCORE REV {limit}")));
            commands.push(line(&format!("ZCOUNT w {low} {high}")));
        }
    }
    for name in (0..EDGE_MEMBERS).map(edge_name) {
        commands.push(vec!["ZRANK".to_owned(), "w".to_owned(), name.clone()]);
        commands.push(vec!["ZREVRANK".to_owned(), "q".to_owned(), name.clone(), "WITHSCORE".to_owned()]);
    }
    let mut bounds: Vec<String> = ["-", "+", "[", "("].iter().map(|text| (*text).to_owned()).collect();
    for index in (0..EDGE_MEMBERS).step_by(31) {
        let name = edge_name(index);
        bounds.push(format!("[{name}"));
        bounds.push(format!("({name}"));
    }
    bounds.push("[zzzz".to_owned());
    bounds.push("[\u{7f}".to_owned());
    for (row, low) in bounds.iter().enumerate() {
        for (column, high) in bounds.iter().enumerate() {
            let limit = LIMITS[(row + column * 2) % LIMITS.len()];
            let mut forward = vec!["ZRANGE".to_owned(), "q".to_owned(), low.clone(), high.clone(), "BYLEX".to_owned()];
            let mut backward = vec!["ZRANGE".to_owned(), "q".to_owned(), high.clone(), low.clone(), "BYLEX".to_owned(), "REV".to_owned()];
            for extra in limit.split_whitespace() {
                forward.push(extra.to_owned());
                backward.push(extra.to_owned());
            }
            commands.push(forward);
            commands.push(backward);
            commands.push(vec!["ZLEXCOUNT".to_owned(), "q".to_owned(), low.clone(), high.clone()]);
        }
    }
    commands.push(parts(&["ZRANGE", "w", "", "x", "BYLEX"]));
    commands.push(parts(&["ZRANGE", "w", "[", "+", "BYLEX"]));
    against_redis(&commands);
}

/// Offsets, counts and ranks at the limits of a 64-bit integer, and the
/// commands that read a set whole or empty one, on sets that are walked by
/// comparison (distinct scores, one score) and ones that are not (runs).
#[test]
fn sorted_set_limits_and_whole_set_reads_at_the_extremes_answer_as_redis_does() {
    const OFFSETS: [&str; 10] = [
        "-1", "0", "1", "119", "120", "121", "1000", "9223372036854775807", "9223372036854775808", "abc",
    ];
    const COUNTS: [&str; 9] = [
        "-1", "0", "1", "5", "119", "120", "1000", "9223372036854775807", "-9223372036854775808",
    ];
    const RANKS: [&str; 8] = [
        "-9223372036854775808", "-121", "-120", "-1", "119", "120", "9223372036854775807", "9223372036854775808",
    ];
    let mut commands = vec![
        words("CONFIG SET zset-max-listpack-entries 1000"),
        words("CONFIG SET zset-max-listpack-value 64"),
    ];
    for (key, score) in [("u", 0), ("r", 1), ("e", 2)] {
        commands.push(words(&format!("DEL {key}")));
        for step in 0..120_u64 {
            let index = (step * 77) % 120;
            let value = match score { 0 => index * 7 % 200, 1 => index / 9, _ => 0 };
            commands.push(line(&format!("ZADD {key} {value} m{index:03}")));
        }
        for offset in OFFSETS {
            for count in COUNTS {
                commands.push(line(&format!("ZRANGE {key} -inf +inf BYSCORE LIMIT {offset} {count}")));
                commands.push(line(&format!("ZRANGE {key} +inf -inf BYSCORE REV WITHSCORES LIMIT {offset} {count}")));
                commands.push(line(&format!("ZRANGEBYSCORE {key} (5 150 LIMIT {offset} {count}")));
                commands.push(line(&format!("ZRANGE {key} - + BYLEX LIMIT {offset} {count}")));
                commands.push(line(&format!("ZRANGE {key} + - BYLEX REV LIMIT {offset} {count}")));
                commands.push(line(&format!("ZRANGE {key} [m010 (m100 BYLEX LIMIT {offset} {count}")));
                commands.push(line(&format!("ZRANGESTORE x {key} -inf +inf BYSCORE LIMIT {offset} {count}")));
                commands.push(line("ZRANGE x 0 -1"));
            }
        }
        for low in RANKS {
            for high in RANKS {
                commands.push(line(&format!("ZRANGE {key} {low} {high}")));
                commands.push(line(&format!("ZRANGE {key} {low} {high} REV WITHSCORES")));
            }
        }
        for text in [
            "ZRANDMEMBER KEY 120", "ZRANDMEMBER KEY 121 WITHSCORES", "ZRANDMEMBER KEY 100000", "ZRANDMEMBER KEY 100000 WITHSCORES",
            "ZRANDMEMBER KEY -0", "ZRANDMEMBER KEY 0", "ZRANGESTORE y KEY 0 -1", "ZMPOP 2 KEY y MIN COUNT 3",
            "ZMPOP 2 KEY y MAX COUNT 200", "ZPOPMIN KEY 0", "ZPOPMIN KEY -1", "ZPOPMAX KEY 1000", "EXISTS KEY",
            "ZRANGE KEY 0 -1", "ZPOPMIN KEY", "ZRANDMEMBER KEY 5", "ZREMRANGEBYRANK KEY 0 -1",
            "ZREMRANGEBYSCORE KEY -inf +inf", "ZREMRANGEBYLEX KEY - +", "ZCOUNT KEY -inf +inf",
        ] {
            commands.push(line(&text.replace("KEY", key)));
        }
    }
    against_redis(&commands);
}

/// Every size from one member to seventy, filled in ascending, descending and
/// scrambled order, so that a read meets a node tree at each point where a
/// node splits and in each shape the order of insertion gives it.
#[test]
fn sorted_sets_of_every_small_size_answer_as_redis_does() {
    let mut commands = vec![
        words("CONFIG SET zset-max-listpack-entries 1000"),
        words("CONFIG SET zset-max-listpack-value 64"),
    ];
    for size in 1..=70_u64 {
        for style in 0..3_u64 {
            commands.push(words("DEL s"));
            for step in 0..size {
                let index = match style {
                    0 => step,
                    1 => size - 1 - step,
                    _ => (step * 29 + 3) % size.max(1),
                };
                // The scrambled style is a permutation of the indexes unless
                // the size is a multiple of 29; then some members repeat and
                // some are missing, which the reads cover as well.
                commands.push(line(&format!("ZADD s {} m{index:03}", index / 2)));
            }
            let last = size - 1;
            let middle = size / 2;
            let high = size / 2 + 3;
            let mut texts = vec![
                "ZCARD s".to_owned(), "ZRANGE s 0 -1 WITHSCORES".to_owned(), "ZREVRANGE s 0 -1".to_owned(),
                "ZRANGE s 1 -2".to_owned(), "ZRANGE s -2 1 REV".to_owned(),
                format!("ZRANGE s {high} 0 BYSCORE REV LIMIT 1 3"),
                format!("ZRANGE s +inf {middle} BYSCORE REV WITHSCORES"),
                format!("ZRANGE s ({high} ({middle} BYSCORE REV"),
                format!("ZRANGE s {middle} {high} BYSCORE WITHSCORES"),
                format!("ZRANGE s ({middle} +inf BYSCORE LIMIT 1 -1"),
                format!("ZCOUNT s (1 ({last}"), format!("ZRANK s m{:03}", 0),
                format!("ZRANK s m{last:03}"), format!("ZRANK s m{middle:03}"),
                format!("ZREVRANK s m{middle:03} WITHSCORE"), format!("ZREVRANK s m{last:03}"),
                "ZRANGE s - + BYLEX LIMIT 1 4".to_owned(),
                "ZRANGESTORE t s 0 -1".to_owned(), "ZREMRANGEBYRANK t 1 -2".to_owned(), "ZRANGE t 0 -1".to_owned(),
                "ZRANGESTORE t s 1 -2".to_owned(), "ZREMRANGEBYSCORE t 1 3".to_owned(), "ZRANGE t 0 -1".to_owned(),
                "ZPOPMIN s".to_owned(), "ZPOPMAX s 2".to_owned(), "ZRANGE s 0 -1".to_owned(),
                format!("ZRANK s m{middle:03}"), "ZRANDMEMBER s 100 WITHSCORES".to_owned(),
            ];
            if size % 5 == 0 {
                for index in 0..size {
                    texts.push(format!("ZRANK s m{index:03}"));
                }
            }
            commands.extend(lines(&texts));
        }
    }
    against_redis(&commands);
}

/// A random stream ID bound at or beyond the range of `top` milliseconds.
fn stream_bound(rng: &mut Lcg, top: u64) -> String {
    match rng.next(14) {
        0 => "-".to_owned(),
        1 => "+".to_owned(),
        _ => {
            let open = if rng.next(4) == 0 { "(" } else { "" };
            format!("{open}{}-{}", rng.next(top + 8), rng.next(3))
        }
    }
}

fn stream_reads(rng: &mut Lcg, top: u64) -> Vec<String> {
    const COUNTS: [&str; 7] = ["", "COUNT 1", "COUNT 2", "COUNT 3", "COUNT 10", "COUNT 50", "COUNT 100000"];
    let mut texts = vec![
        "XLEN s".to_owned(), "XRANGE s - + COUNT 40".to_owned(), "XREVRANGE s + - COUNT 40".to_owned(),
        "XRANGE s - +".to_owned(), "XREVRANGE s + -".to_owned(),
    ];
    for _ in 0..60 {
        let low = stream_bound(rng, top);
        let high = stream_bound(rng, top);
        let count = COUNTS[rng.next(COUNTS.len() as u64) as usize];
        texts.push(format!("XRANGE s {low} {high} {count}"));
        texts.push(format!("XREVRANGE s {high} {low} {count}"));
    }
    for _ in 0..12 {
        let count = COUNTS[rng.next(COUNTS.len() as u64) as usize];
        texts.push(format!("XREAD {count} STREAMS s {}-{}", rng.next(top + 8), rng.next(3)));
    }
    texts
}

/// Streams of more than a thousand nodes, so that their node tree is several
/// levels deep, at node limits from one entry to seven and by bytes, with
/// deletions of present and absent IDs, trims by length and by ID (`~` too,
/// whose results depend on where every node starts), appends after the tail was
/// deleted or trimmed, and a stream deleted to its end and filled again.
#[test]
fn streams_of_a_deep_node_tree_answer_as_redis_does_after_deletes_trims_and_appends() {
    const TOP: u64 = 1200;
    let mut rng = Lcg(11);
    let mut commands = Vec::new();
    for (entries, bytes) in [("1", "4096"), ("2", "4096"), ("3", "150"), ("7", "4096")] {
        commands.push(words(&format!("CONFIG SET stream-node-max-entries {entries}")));
        commands.push(words(&format!("CONFIG SET stream-node-max-bytes {bytes}")));
        commands.push(words("DEL s"));
        let mut texts = Vec::new();
        for index in 1..=TOP {
            texts.push(format!("XADD s {}-0 f {index}", index * 3));
            if index % 7 == 0 {
                texts.push(format!("XADD s {}-1 g some-longer-value-{index}", index * 3));
            }
        }
        for _ in 0..30 {
            let mut text = "XDEL s".to_owned();
            for _ in 0..12 {
                text.push_str(&format!(" {}-{}", 3 * rng.next(TOP + 10), rng.next(3)));
            }
            texts.push(text);
        }
        texts.extend(stream_reads(&mut rng, TOP * 3));
        texts.push(format!("XTRIM s MINID ~ {}-0", 3 * rng.next(100)));
        texts.push(format!("XTRIM s MAXLEN ~ 1000 LIMIT {}", 20 + rng.next(60)));
        texts.push(format!("XTRIM s MINID {}-0", 3 * (100 + rng.next(100))));
        texts.push(format!("XTRIM s MAXLEN = {}", 600 + rng.next(100)));
        texts.push("XTRIM s MAXLEN ~ 300 LIMIT 1000".to_owned());
        texts.extend(stream_reads(&mut rng, TOP * 3));
        let tail = TOP * 3;
        texts.push(format!("XADD s {}-0 a b", tail + 5));
        texts.push(format!("XADD s {}-* c d", tail + 6));
        texts.push(format!("XADD s MAXLEN ~ 300 {}-0 e f", tail + 7));
        texts.push(format!("XDEL s {}-0 {}-0 {}-0 {}-1", tail + 5, tail + 6, tail + 7, tail + 6));
        texts.push(format!("XADD s {}-0 g h", tail + 8));
        texts.push(format!("XSETID s {}-0", tail + 100));
        texts.push(format!("XADD s {}-1 i j", tail + 100));
        texts.extend(stream_reads(&mut rng, TOP * 3));
        texts.push(format!("XTRIM s MINID {}-0", tail + 100));
        texts.push("XRANGE s - +".to_owned());
        texts.push(format!("XADD s {}-0 k l", tail + 101));
        texts.push("XTRIM s MAXLEN = 0".to_owned());
        texts.push("XRANGE s - +".to_owned());
        texts.push("XREVRANGE s + -".to_owned());
        texts.push("XLEN s".to_owned());
        texts.push(format!("XADD s {}-0 m n", tail + 200));
        texts.push("XRANGE s - +".to_owned());
        commands.extend(lines(&texts));
    }
    against_redis(&commands);
}

/// Streams whose IDs lie at the top of their range, where the node walk's
/// bound and its seek compare the greatest IDs, and at its bottom.
#[test]
fn stream_ranges_at_the_top_and_bottom_of_the_id_range_answer_as_redis_does() {
    const IDS: [&str; 14] = [
        "0-1", "0-2", "1-0", "5-18446744073709551615", "6-0", "18446744073709551613-7",
        "18446744073709551614-0", "18446744073709551614-18446744073709551615", "18446744073709551615-0",
        "18446744073709551615-5", "18446744073709551615-18446744073709551614", "0-0", "-", "+",
    ];
    let mut commands = Vec::new();
    for entries in ["1", "2", "100"] {
        commands.push(words(&format!("CONFIG SET stream-node-max-entries {entries}")));
        commands.push(words("DEL s"));
        for id in &IDS[..11] {
            commands.push(words(&format!("XADD s {id} f v")));
        }
        commands.push(words("XADD s 18446744073709551615-18446744073709551615 f v"));
        commands.push(words("XADD s 18446744073709551615-18446744073709551615 f v"));
        commands.push(words("XADD s 18446744073709551615-* f v"));
        commands.push(words("XADD s * f v"));
        commands.push(words("XLEN s"));
        for low in IDS {
            for high in IDS {
                commands.push(words(&format!("XRANGE s {low} {high}")));
                commands.push(words(&format!("XREVRANGE s {high} {low} COUNT 3")));
                commands.push(words(&format!("XRANGE s ({low} {high} COUNT 2")));
                commands.push(words(&format!("XREVRANGE s ({high} {low}")));
            }
            commands.push(words(&format!("XREAD COUNT 4 STREAMS s {low}")));
        }
        for text in [
            "XDEL s 18446744073709551615-18446744073709551615 18446744073709551614-0 0-1",
            "XRANGE s - +", "XREVRANGE s + - COUNT 4", "XTRIM s MINID 18446744073709551614-0",
            "XRANGE s - +", "XTRIM s MAXLEN = 1", "XRANGE s - +", "XADD s 18446744073709551615-18446744073709551615 f v",
            "XRANGE s - +", "XTRIM s MAXLEN = 0", "XRANGE s - +", "XADD s 18446744073709551615-18446744073709551615 f v",
            "XRANGE s - +", "DEL s",
        ] {
            commands.push(words(text));
        }
    }
    against_redis(&commands);
}
