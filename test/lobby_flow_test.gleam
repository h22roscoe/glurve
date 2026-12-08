import game/game_server
import game/match
import game/simulation
import gleam/erlang/process
import gleam/option.{None, Some}
import glubsub
import lobby/lobby
import player/colour

fn fast() -> lobby.Timing {
  lobby.Timing(
    game: game_server.Settings(
      countdown_from: 0,
      countdown_ms: 1,
      frame_ms: 1,
      steps_per_frame: 50,
      round_over_ms: 1,
      match_over_ms: 1,
    ),
    between_rounds: 2,
    tick_ms: 5,
  )
}

fn player(id: String) -> lobby.Player {
  lobby.Player(id:, name: id, colour: colour.Red, status: lobby.NotReady)
}

fn new_lobby() -> process.Subject(lobby.LobbyMsg) {
  let assert Ok(topic) = glubsub.new_topic()
  let started =
    lobby.start_with_timing("room", "a", 4, "", "", "", topic, fast())
  let room = started.data
  lobby.join_lobby(room, player("a"), "room")
  lobby.join_lobby(room, player("b"), "room")
  room
}

/// Asks the lobby for its info until `done` says it's what we want.
fn wait_until(
  room: process.Subject(lobby.LobbyMsg),
  done: fn(lobby.LobbyInfo) -> Bool,
  tries: Int,
) -> lobby.LobbyInfo {
  let info = lobby.get_lobby_info(room)
  case done(info), tries {
    True, _ -> info
    False, 0 -> panic as "the lobby never got there"
    False, _ -> {
      process.sleep(5)
      wait_until(room, done, tries - 1)
    }
  }
}

fn between_rounds(info: lobby.LobbyInfo) -> Bool {
  info.status == lobby.Playing && info.game == None
}

pub fn between_rounds_the_next_one_starts_by_itself_test() {
  let room = new_lobby()
  lobby.set_match_settings(room, player("a"), Some(30), simulation.NormalGaps)
  lobby.player_ready(room, player("a"))
  lobby.player_ready(room, player("b"))

  // After the first round, everyone is back in the room, not ready, with a
  // wait before the next round.
  let info = wait_until(room, between_rounds, 2000)
  let assert Some(m) = info.match
  assert m.round == 1
  assert info.next_round_in != None

  // Nobody readies up, and the next round starts anyway.
  let info =
    wait_until(
      room,
      fn(info) {
        case info.match {
          Some(m) -> m.round >= 2
          None -> False
        }
      },
      2000,
    )
  assert info.status == lobby.Playing
}

pub fn between_rounds_everyone_ready_starts_the_next_one_test() {
  let assert Ok(topic) = glubsub.new_topic()
  // A wait long enough that only readying up can start the next round.
  let timing = lobby.Timing(..fast(), between_rounds: 1000, tick_ms: 1000)
  let started =
    lobby.start_with_timing("room", "a", 4, "", "", "", topic, timing)
  let room = started.data
  lobby.join_lobby(room, player("a"), "room")
  lobby.join_lobby(room, player("b"), "room")
  lobby.set_match_settings(room, player("a"), Some(30), simulation.NormalGaps)
  lobby.player_ready(room, player("a"))
  lobby.player_ready(room, player("b"))
  let _ = wait_until(room, between_rounds, 2000)

  // The match settings are locked until it's over.
  lobby.set_match_settings(room, player("a"), Some(1), simulation.NormalGaps)
  lobby.player_ready(room, player("a"))
  lobby.player_ready(room, player("b"))
  let info =
    wait_until(
      room,
      fn(info) {
        case info.match {
          Some(m) -> m.round >= 2
          None -> False
        }
      },
      2000,
    )
  let assert Some(m) = info.match
  assert m.target == 30
}

pub fn the_match_ends_back_in_the_room_test() {
  let room = new_lobby()
  lobby.set_match_settings(room, player("a"), Some(2), simulation.NormalGaps)
  lobby.player_ready(room, player("a"))
  lobby.player_ready(room, player("b"))

  let info = wait_until(room, fn(info) { info.status == lobby.Waiting }, 20_000)
  let assert Some(m) = info.match
  assert match.winner(m) != None
  assert info.game == None
  assert info.next_round_in == None
}
