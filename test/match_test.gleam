import game/match
import gleam/dict
import gleam/option.{None, Some}

pub fn default_target_is_ten_per_opponent_test() {
  assert match.default_target(2) == 10
  assert match.default_target(4) == 30
  assert match.default_target(1) == 1
  assert match.new(["a", "b", "c"], None).target == 20
  assert match.new(["a", "b"], Some(3)).target == 3
  assert match.new(["a", "b"], Some(0)).target == 1
}

pub fn survivors_score_for_each_crash_test() {
  let m =
    match.new(["a", "b", "c", "d"], None)
    |> match.award(["d"], ["a", "b", "c"])
    |> match.award(["b", "c"], ["a"])
  assert dict.get(m.scores, "a") == Ok(3)
  assert dict.get(m.scores, "b") == Ok(1)
  assert dict.get(m.scores, "c") == Ok(1)
  assert dict.get(m.scores, "d") == Ok(0)
  let assert [first, ..] = match.standings(m)
  assert first == #("a", 3)
}

pub fn no_crashes_no_points_test() {
  let m = match.new(["a", "b"], None)
  assert match.award(m, [], ["a", "b"]) == m
}

pub fn the_match_is_won_by_reaching_the_target_alone_test() {
  let m = match.new(["a", "b"], Some(2))
  assert match.winner(m) == None
  let m = match.award(m, ["b"], ["a"])
  assert match.winner(m) == None
  let m = match.award(m, ["b"], ["a"])
  assert match.winner(m) == Some("a")
}

pub fn a_tie_at_the_top_plays_on_test() {
  let m =
    match.new(["a", "b", "c"], Some(1))
    |> match.award(["c"], ["a", "b"])
  assert match.winner(m) == None
}

pub fn rounds_count_up_test() {
  let m = match.new(["a"], None)
  assert m.round == 1
  assert match.next_round(m).round == 2
}
