import game/game_server
import game/match
import game/simulation
import gleam/dict
import gleam/erlang/process
import gleam/option.{None, Some}
import player/colour

/// Everything as fast as it can go.
fn fast() -> game_server.Settings {
  game_server.Settings(
    countdown_from: 0,
    countdown_ms: 1,
    frame_ms: 1,
    steps_per_frame: 50,
    round_over_ms: 1,
    match_over_ms: 1,
  )
}

fn wait_for_round(
  events: process.Subject(game_server.Event),
) -> #(match.Match, Bool) {
  case process.receive(events, 20_000) {
    Ok(game_server.RoundFinished(match, match_over)) -> #(match, match_over)
    Ok(game_server.ScoresChanged(_)) -> wait_for_round(events)
    Error(_) -> panic as "the round didn't finish"
  }
}

fn two_players() -> List(game_server.Player) {
  [
    game_server.Player("a", "Ada", colour.Red),
    game_server.Player("b", "Bo", colour.Blue),
  ]
}

pub fn a_round_plays_until_one_player_is_left_test() {
  let events = process.new_subject()
  let m = match.new(["a", "b"], Some(10))
  let assert Ok(game) =
    game_server.start(two_players(), m, simulation.NormalGaps, fast(), fn(e) {
      process.send(events, e)
    })

  // A screen joining gets a snapshot with everyone's names first.
  let updates = process.new_subject()
  game_server.join(game, updates)
  let assert Ok(game_server.Snapshot(names:, ..)) =
    process.receive(updates, 1000)
  assert names == dict.from_list([#("a", "Ada"), #("b", "Bo")])

  // Nobody steers, so both crash. Whoever lasts longer scores a point,
  // unless they crash at the same moment, and the match goes on.
  let #(finished, match_over) = wait_for_round(events)
  assert !match_over
  assert finished.round == 1
  let assert [#(_, top), #(_, bottom)] = match.standings(finished)
  assert top <= 1 && bottom == 0
}

pub fn the_round_that_reaches_the_target_ends_the_match_test() {
  let events = process.new_subject()
  // One point from the target: the first player to outlast the other wins.
  let m =
    match.new(["a", "b"], Some(1))
    |> match.award([], ["a", "b"])
  let assert Ok(_game) =
    game_server.start(two_players(), m, simulation.NoGaps, fast(), fn(e) {
      process.send(events, e)
    })
  let #(finished, match_over) = wait_for_round(events)
  assert match_over == { match.winner(finished) != None }
}

pub fn a_match_alone_is_one_round_test() {
  let events = process.new_subject()
  let assert Ok(_game) =
    game_server.start(
      [game_server.Player("a", "Ada", colour.Red)],
      match.new(["a"], None),
      simulation.NoGaps,
      fast(),
      fn(e) { process.send(events, e) },
    )
  let #(_, match_over) = wait_for_round(events)
  assert match_over
}
