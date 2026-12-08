import game/game_server
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor.{type Started}
import gleam/result
import gleam/set.{type Set}
import glubsub.{type Topic}
import gluid
import player/colour
import prng/random
import rng
import shared_messages.{
  type AppSharedMsg, AllPlayersReady, LobbyClosed, LobbyJoined, LobbyLeft,
  LobbySharedMsg, PlayerBecameNotReady, PlayerBecameReady, PlayerExitedGame,
  PlayerHasPickedColour, PlayerIsChangingColour,
}

pub type Player {
  Player(id: String, name: String, colour: colour.Colour, status: PlayerStatus)
}

pub type PlayerStatus {
  Ready
  NotReady
  PickingColour
  SettingName
  InGame
}

pub type LobbyMsg {
  JoinLobby(player: Player, lobby_id: String)
  LeaveLobby(player: Player)
  PlayerReady(player: Player)
  PlayerNotReady(player: Player)
  PlayerChangingColour(player: Player)
  PlayerPickedColour(player: Player, colour: colour.Colour)
  ExitGame(player: Player)
  GetLobbyInfo(reply_with: Subject(LobbyInfo))
  CloseLobby
}

pub type LobbyInfo {
  LobbyInfo(
    code: String,
    name: String,
    players: Set(Player),
    max_players: Int,
    status: LobbyStatus,
    host_id: String,
    map: String,
    mode: String,
    region: String,
    topic: Topic(AppSharedMsg(LobbyMsg)),
    /// The game being played, or the last one played.
    game: Option(Subject(game_server.Message)),
  )
}

pub type LobbyStatus {
  Waiting
  Full
  Playing
}

pub fn start(
  name: String,
  host_id: String,
  max_players: Int,
  map: String,
  mode: String,
  region: String,
  topic: Topic(AppSharedMsg(LobbyMsg)),
) -> Started(Subject(LobbyMsg)) {
  let state =
    LobbyInfo(
      room_code(),
      name,
      set.new(),
      max_players,
      Waiting,
      host_id,
      map,
      mode,
      region,
      topic,
      None,
    )
  let assert Ok(actor) =
    actor.new(state)
    |> actor.on_message(handle_lobby_msg)
    |> actor.start()
  actor
}

pub fn status_to_string(status: LobbyStatus) -> String {
  case status {
    Waiting -> "Waiting"
    Full -> "Full"
    Playing -> "Playing"
  }
}

pub fn player_status_to_string(status: PlayerStatus) -> String {
  case status {
    Ready -> "Ready"
    NotReady -> "Not Ready"
    PickingColour -> "Picking Colour"
    SettingName -> "Setting Name"
    InGame -> "In Game"
  }
}

fn handle_lobby_msg(
  state: LobbyInfo,
  msg: LobbyMsg,
) -> actor.Next(LobbyInfo, LobbyMsg) {
  case msg {
    JoinLobby(player, lobby_id) if lobby_id == state.name -> {
      let colour = random_free_colour(taken_colours(state.players, player.id))
      let new_player = Player(..player, colour: colour)

      case state.status {
        Waiting -> {
          let new_info =
            LobbyInfo(..state, players: set.insert(state.players, new_player))
          let num_players = set.size(new_info.players)
          let assert Ok(_) =
            glubsub.broadcast(
              state.topic,
              LobbySharedMsg(LobbyJoined(new_player.id, state.name)),
            )
          case num_players {
            _ if num_players >= state.max_players -> {
              actor.continue(LobbyInfo(..new_info, status: Full))
            }
            _ -> actor.continue(new_info)
          }
        }
        _ -> actor.continue(state)
      }
    }
    JoinLobby(_, _) -> {
      actor.continue(state)
    }
    LeaveLobby(player) -> {
      let is_host = player.id == state.host_id
      let new_players = set.delete(state.players, player)
      let new_status = case set.size(new_players) < state.max_players {
        True -> Waiting
        False -> state.status
      }
      let new_info =
        LobbyInfo(..state, players: new_players, status: new_status)
      case is_host {
        True -> {
          stop_game(state.game)
          let assert Ok(_) =
            glubsub.broadcast(state.topic, LobbySharedMsg(LobbyClosed))
          actor.stop()
        }
        False -> {
          let assert Ok(_) =
            glubsub.broadcast(state.topic, LobbySharedMsg(LobbyLeft(player.id)))
          actor.continue(new_info)
        }
      }
    }
    PlayerReady(player) -> {
      let new_players =
        set.map(state.players, fn(p) {
          case p.id == player.id {
            True -> Player(..p, status: Ready)
            False -> p
          }
        })

      let all_ready =
        set.to_list(new_players)
        |> list.all(fn(p) { p.status == Ready })

      case all_ready {
        True -> {
          let assert Ok(_) =
            glubsub.broadcast(state.topic, LobbySharedMsg(AllPlayersReady))
          let players_in_game =
            set.map(new_players, fn(p) { Player(..p, status: InGame) })
          let game = start_game(state.game, players_in_game)
          let new_state =
            LobbyInfo(
              ..state,
              players: players_in_game,
              status: Playing,
              game: game,
            )
          actor.continue(new_state)
        }
        False -> {
          let assert Ok(_) =
            glubsub.broadcast(
              state.topic,
              LobbySharedMsg(PlayerBecameReady(player.id)),
            )
          actor.continue(LobbyInfo(..state, players: new_players))
        }
      }
    }
    PlayerNotReady(player) -> {
      let new_players =
        set.map(state.players, fn(p) {
          case p.id == player.id {
            True -> Player(..p, status: NotReady)
            False -> p
          }
        })
      let new_info = LobbyInfo(..state, players: new_players)
      let assert Ok(_) =
        glubsub.broadcast(
          state.topic,
          LobbySharedMsg(PlayerBecameNotReady(player.id)),
        )
      actor.continue(new_info)
    }
    PlayerChangingColour(player) -> {
      let new_players =
        set.map(state.players, fn(p) {
          case p.id == player.id {
            True -> Player(..p, status: PickingColour)
            False -> p
          }
        })
      let assert Ok(_) =
        glubsub.broadcast(
          state.topic,
          LobbySharedMsg(PlayerIsChangingColour(player.id)),
        )
      actor.continue(LobbyInfo(..state, players: new_players))
    }
    PlayerPickedColour(player, colour) -> {
      // Another player may have taken the colour since the picker was drawn;
      // if so, keep the player's current colour.
      let colour = case
        set.contains(taken_colours(state.players, player.id), colour)
      {
        True ->
          state.players
          |> set.to_list()
          |> list.find(fn(p) { p.id == player.id })
          |> result.map(fn(p) { p.colour })
          |> result.unwrap(player.colour)
        False -> colour
      }
      let new_players =
        set.map(state.players, fn(p) {
          case p.id == player.id {
            True -> Player(..p, colour: colour, status: NotReady)
            False -> p
          }
        })
      let assert Ok(_) =
        glubsub.broadcast(
          state.topic,
          LobbySharedMsg(PlayerHasPickedColour(player.id, colour)),
        )
      actor.continue(LobbyInfo(..state, players: new_players))
    }
    ExitGame(player) -> {
      let new_players =
        set.map(state.players, fn(p) {
          case p.id == player.id {
            True -> Player(..p, status: NotReady)
            False -> p
          }
        })
      let new_info = LobbyInfo(..state, players: new_players)
      let assert Ok(_) =
        glubsub.broadcast(
          state.topic,
          LobbySharedMsg(PlayerExitedGame(player.id)),
        )
      actor.continue(new_info)
    }
    GetLobbyInfo(reply_with) -> {
      process.send(reply_with, state)
      actor.continue(state)
    }
    CloseLobby -> {
      stop_game(state.game)
      let assert Ok(_) =
        glubsub.broadcast(state.topic, LobbySharedMsg(LobbyClosed))
      actor.stop()
    }
  }
}

pub fn join_lobby(
  subject: Subject(LobbyMsg),
  player: Player,
  lobby_id: String,
) -> Nil {
  actor.send(subject, JoinLobby(player, lobby_id))
}

pub fn leave_lobby(subject: Subject(LobbyMsg), player: Player) -> Nil {
  actor.send(subject, LeaveLobby(player))
}

pub fn player_ready(subject: Subject(LobbyMsg), player: Player) -> Nil {
  actor.send(subject, PlayerReady(player))
}

pub fn player_not_ready(subject: Subject(LobbyMsg), player: Player) -> Nil {
  actor.send(subject, PlayerNotReady(player))
}

pub fn player_changing_colour(
  subject: Subject(LobbyMsg),
  player: Player,
) -> Nil {
  actor.send(subject, PlayerChangingColour(player))
}

pub fn player_picked_colour(
  subject: Subject(LobbyMsg),
  player: Player,
  colour: colour.Colour,
) -> Nil {
  actor.send(subject, PlayerPickedColour(player, colour))
}

pub fn exit_game(subject: Subject(LobbyMsg), player: Player) -> Nil {
  actor.send(subject, ExitGame(player))
}

pub fn get_lobby_info(subject: Subject(LobbyMsg)) -> LobbyInfo {
  actor.call(subject, 1000, GetLobbyInfo)
}

pub fn close_lobby(subject: Subject(LobbyMsg)) -> Nil {
  actor.send(subject, CloseLobby)
}

/// Replaces the last game, if any, with a new one for these players.
fn start_game(
  last_game: Option(Subject(game_server.Message)),
  players: Set(Player),
) -> Option(Subject(game_server.Message)) {
  stop_game(last_game)
  let players = players |> set.to_list |> list.map(fn(p) { #(p.id, p.colour) })
  case game_server.start(players, game_server.default_settings()) {
    Ok(game) -> Some(game)
    Error(_) -> None
  }
}

fn stop_game(game: Option(Subject(game_server.Message))) -> Nil {
  case game {
    Some(game) -> game_server.stop(game)
    None -> Nil
  }
}

/// The colours the other players in the lobby are using.
pub fn taken_colours(
  players: Set(Player),
  player_id: String,
) -> Set(colour.Colour) {
  players
  |> set.to_list()
  |> list.filter(fn(p) { p.id != player_id })
  |> list.map(fn(p) { p.colour })
  |> set.from_list()
}

/// The colours nobody is using, or every colour if they are all taken.
pub fn free_colours(taken: Set(colour.Colour)) -> List(colour.Colour) {
  case set.difference(colour.all(), taken) |> set.to_list() {
    [] -> colour.all() |> set.to_list()
    free -> free
  }
}

fn random_free_colour(taken: Set(colour.Colour)) -> colour.Colour {
  let assert [first, ..rest] = free_colours(taken)
  rng.sample(random.uniform(first, rest))
}

fn room_code() -> String {
  gluid.guidv4()
}
