//! Sorted-set reads over order trees of many nodes against Redis 7.2.16.
//!
//! Each case sends the same commands to firn and to the redis-server
//! `REDIS_SERVER` names, which `support::redis_oracle` checks is 7.2.16, and
//! compares every reply byte for byte. The sets hold 300 members, many more
//! than one node of the order tree holds, so the reads seek their start across
//! nodes, count ranks across subtrees and step from one node to the next. Both
//! servers keep the sets in the listpack encoding (`zset-max-listpack-entries`
//! 1000), the walk firn follows, so that by-member reads over scores that
//! differ answer alike. Three sets cover the walks that can find their start
//! by comparison and those that cannot: distinct scores, scores shared by runs
//! of 7 members, and one score for all.

use super::*;
use super::streams::{compare, firn_in, redis, stop, words};

const MEMBERS: u64 = 300;

const RANKS: [(i64, i64); 13] = [
    (0, -1), (0, 0), (0, 14), (14, 15), (15, 29), (29, 30), (100, 200), (-1, -1), (-20, -1),
    (250, 400), (299, 299), (300, 400), (5, 3),
];

const SCORE_BOUNDS: [&str; 26] = [
    "-inf", "+inf", "(0", "0", "(1", "1", "5", "(5", "6", "(41", "42", "49", "(49", "50", "(50", "51",
    "(299", "299", "300", "(300", "(919", "919", "(999", "999", "1000", "-5",
];

const LEX_BOUNDS: [&str; 16] = [
    "-", "+", "[m000", "(m000", "[m007", "(m007", "[m014", "(m015", "[m100", "(m150", "[m299", "(m299",
    "[m300", "[a", "[zzz", "[m0",
];

const LIMITS: [&str; 6] = ["", "LIMIT 0 5", "LIMIT 3 -1", "LIMIT 40 10", "LIMIT 0 0", "LIMIT 299 5"];

/// A command's words; an empty option such as no LIMIT leaves no argument.
fn line(text: &str) -> Vec<String> {
    text.split_whitespace().map(str::to_owned).collect()
}

fn member(index: u64) -> String {
    format!("m{index:03}")
}

/// A sorted set filled in a scrambled order, so that the nodes of its order
/// tree split at places the member order does not suggest.
fn fill(key: &str, score: impl Fn(u64) -> u64) -> Vec<Vec<String>> {
    let mut commands = vec![words(&format!("DEL {key}"))];
    for chunk in 0..MEMBERS / 10 {
        let mut text = format!("ZADD {key}");
        for offset in 0..10 {
            let index = ((chunk * 10 + offset) * 137) % MEMBERS;
            text.push_str(&format!(" {} {}", score(index), member(index)));
        }
        commands.push(words(&text));
    }
    commands.push(words(&format!("ZCARD {key}")));
    commands
}

/// The reads of one set: by rank, by score and by member, each forward and
/// reversed, with offsets and limits, and the counts and ranks.
fn reads(key: &str) -> Vec<Vec<String>> {
    let mut texts = Vec::new();
    texts.push(format!("ZRANGE {key} 0 -1 WITHSCORES"));
    for (low, high) in RANKS {
        texts.push(format!("ZRANGE {key} {low} {high}"));
        texts.push(format!("ZRANGE {key} {low} {high} REV WITHSCORES"));
        texts.push(format!("ZREVRANGE {key} {low} {high}"));
    }
    for (row, low) in SCORE_BOUNDS.iter().enumerate() {
        for (column, high) in SCORE_BOUNDS.iter().enumerate() {
            let limit = LIMITS[(row * 7 + column) % LIMITS.len()];
            texts.push(format!("ZRANGE {key} {low} {high} BYSCORE {limit}"));
            texts.push(format!("ZRANGE {key} {high} {low} BYSCORE REV WITHSCORES {limit}"));
            texts.push(format!("ZREVRANGEBYSCORE {key} {high} {low} {limit}"));
            texts.push(format!("ZCOUNT {key} {low} {high}"));
        }
    }
    for (row, low) in LEX_BOUNDS.iter().enumerate() {
        for (column, high) in LEX_BOUNDS.iter().enumerate() {
            let limit = LIMITS[(row * 5 + column) % LIMITS.len()];
            texts.push(format!("ZRANGE {key} {low} {high} BYLEX {limit}"));
            texts.push(format!("ZRANGE {key} {high} {low} BYLEX REV {limit}"));
            texts.push(format!("ZLEXCOUNT {key} {low} {high}"));
        }
    }
    for index in (0..MEMBERS).step_by(7).chain([MEMBERS - 1]) {
        let name = member(index);
        texts.push(format!("ZRANK {key} {name}"));
        texts.push(format!("ZREVRANK {key} {name} WITHSCORE"));
        texts.push(format!("ZSCORE {key} {name}"));
    }
    for name in ["m300", "zzz", "m"] {
        texts.push(format!("ZRANK {key} {name}"));
        texts.push(format!("ZREVRANK {key} {name}"));
    }
    texts.iter().map(|text| line(text)).collect()
}

/// Removals and pops on a copy of the set, each followed by what is left.
fn changes(key: &str) -> Vec<Vec<String>> {
    let mut texts = Vec::new();
    for (index, (low, high)) in [
        ("0", "5"), ("(5", "(49"), ("42", "+inf"), ("-inf", "(0"), ("(300", "999"), ("50", "50"),
    ].into_iter().enumerate() {
        texts.push(format!("ZRANGESTORE c{index} {key} 0 -1"));
        texts.push(format!("ZREMRANGEBYSCORE c{index} {low} {high}"));
        texts.push(format!("ZRANGE c{index} 0 -1"));
    }
    for (index, (low, high)) in [
        ("-", "+"), ("[m007", "(m100"), ("(m000", "[m014"), ("[m299", "+"), ("[a", "[m005"),
    ].into_iter().enumerate() {
        texts.push(format!("ZRANGESTORE d{index} {key} 0 -1"));
        texts.push(format!("ZREMRANGEBYLEX d{index} {low} {high}"));
        texts.push(format!("ZRANGE d{index} 0 -1"));
    }
    for (index, (low, high)) in [(0, 0), (3, 40), (-5, -1), (100, 299), (290, 400)].into_iter().enumerate() {
        texts.push(format!("ZRANGESTORE e{index} {key} 0 -1"));
        texts.push(format!("ZREMRANGEBYRANK e{index} {low} {high}"));
        texts.push(format!("ZRANGE e{index} 0 -1"));
    }
    texts.push(format!("ZRANGESTORE p {key} 0 -1"));
    for text in ["ZPOPMIN p 17", "ZPOPMAX p 40", "ZRANGE p 0 -1", "ZPOPMIN p 1", "ZPOPMAX p 1000", "EXISTS p"] {
        texts.push(text.to_owned());
    }
    for text in [
        format!("ZRANGESTORE s {key} (5 (60 BYSCORE LIMIT 2 9"), "ZRANGE s 0 -1".to_owned(),
        format!("ZRANGESTORE s {key} [m100 (m180 BYLEX"), "ZRANGE s 0 -1".to_owned(),
        format!("ZRANGESTORE s {key} 250 10 REV"), "ZRANGE s 0 -1".to_owned(),
    ] {
        texts.push(text);
    }
    texts.iter().map(|text| line(text)).collect()
}

#[test]
fn sorted_set_reads_across_many_nodes_answer_as_redis_does() {
    let directory = fixture_directory();
    let program = CompiledProgram::from_environment();
    let mut oracle = redis(directory.path(), false);
    let mut server = firn_in(&program, false);
    compare(&mut server, &mut oracle, &[
        words("CONFIG SET zset-max-listpack-entries 1000"),
        words("CONFIG SET zset-max-listpack-value 64"),
    ]);
    let distinct: fn(u64) -> u64 = |index| index * 919 % 1000;
    let runs: fn(u64) -> u64 = |index| index / 7;
    let equal: fn(u64) -> u64 = |_| 0;
    for (key, score) in [("u", distinct), ("d", runs), ("e", equal)] {
        compare(&mut server, &mut oracle, &fill(key, score));
        compare(&mut server, &mut oracle, &reads(key));
        compare(&mut server, &mut oracle, &changes(key));
    }
    stop(server);
    stop(oracle);
}
