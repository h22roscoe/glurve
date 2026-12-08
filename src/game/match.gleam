//// Scoring across the rounds of a match.
////
//// Whenever players crash, everyone still alive scores a point for each of
//// them, so the last player standing in a round scores once for every other
//// player. The match ends after a round in which one player, alone at the
//// top, has reached the target.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string

pub type Match {
  Match(round: Int, target: Int, scores: Dict(String, Int))
}

/// Ten points for each other player, as in the original game.
pub fn default_target(players: Int) -> Int {
  int.max(1, 10 * { players - 1 })
}

pub fn new(players: List(String), target: Option(Int)) -> Match {
  let target = case target {
    Some(target) -> int.max(1, target)
    None -> default_target(list.length(players))
  }
  Match(
    round: 1,
    target:,
    scores: players |> list.map(fn(id) { #(id, 0) }) |> dict.from_list,
  )
}

/// Everyone in `alive` scores a point for each player in `crashed`.
pub fn award(
  match: Match,
  crashed: List(String),
  alive: List(String),
) -> Match {
  let points = list.length(crashed)
  case points {
    0 -> match
    _ ->
      Match(
        ..match,
        scores: list.fold(alive, match.scores, fn(scores, id) {
          dict.upsert(scores, id, fn(score) { option.unwrap(score, 0) + points })
        }),
      )
  }
}

pub fn next_round(match: Match) -> Match {
  Match(..match, round: match.round + 1)
}

/// Players and their scores, highest first.
pub fn standings(match: Match) -> List(#(String, Int)) {
  match.scores
  |> dict.to_list
  |> list.sort(fn(a, b) {
    int.compare(b.1, a.1) |> order.break_tie(string.compare(a.0, b.0))
  })
}

/// The winner, if one player is alone at the top and has reached the target.
pub fn winner(match: Match) -> Option(String) {
  case standings(match) {
    [#(id, top)] if top >= match.target -> Some(id)
    [#(id, top), #(_, second), ..] if top >= match.target && top > second ->
      Some(id)
    _ -> None
  }
}
