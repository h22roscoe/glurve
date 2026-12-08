import game/game_server
import game/match.{type Match}
import game/simulation.{type Gaps}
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
  type AppSharedMsg, LobbyClosed, LobbyJoined, LobbyLeft, LobbySharedMsg,
  LobbyUpdated, PlayerBecameNotReady, PlayerBecameReady, PlayerExitedGame,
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
  /// Only the host can change these. `None` means the default target.
  SetMatchSettings(player: Player, target: Option(Int), gaps: Gaps)
  /// From the round being played.
  GameEvent(game_server.Event)
  /// A second of the wait between rounds has passed. Ignored unless it's for
  /// the round that has just been played.
  Tick(round: Int)
}

/// How long things take. Tests make them quicker.
pub type Timing {
  Timing(
    game: game_server.Settings,
    /// Between rounds, the next one starts once everyone is ready, or after
    /// this many ticks.
    between_rounds: Int,
    tick_ms: Int,
  )
}

pub fn default_timing() -> Timing {
  Timing(
    game: game_server.default_settings(),
    between_rounds: 10,
    tick_ms: 1000,
  )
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
    /// This lobby's own subject, for the game to send events to.
    subject: Subject(LobbyMsg),
    /// The points needed to win a match, or `None` for the default.
    target: Option(Int),
    gaps: Gaps,
    /// The round being played, if one is.
    game: Option(Subject(game_server.Message)),
    /// The round and scores of the match being played, or the last one.
    match: Option(Match),
    /// Between rounds, the seconds until the next one starts anyway.
    next_round_in: Option(Int),
    timing: Timing,
  )
}

pub type LobbyStatus {
  Waiting
  Full
  /// A match is on, in a round or between rounds. Nobody can join.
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
  start_with_timing(
    name,
    host_id,
    max_players,
    map,
    mode,
    region,
    topic,
    default_timing(),
  )
}

pub fn start_with_timing(
  name: String,
  host_id: String,
  max_players: Int,
  map: String,
  mode: String,
  region: String,
  topic: Topic(AppSharedMsg(LobbyMsg)),
  timing: Timing,
) -> Started(Subject(LobbyMsg)) {
  let assert Ok(actor) =
    actor.new_with_initialiser(1000, fn(subject) {
      LobbyInfo(
        code: room_code(),
        name:,
        players: set.new(),
        max_players:,
        status: Waiting,
        host_id:,
        map:,
        mode:,
        region:,
        topic:,
        subject:,
        target: None,
        gaps: simulation.NormalGaps,
        game: None,
        match: None,
        next_round_in: None,
        timing:,
      )
      |> actor.initialised
      |> actor.returning(subject)
      |> Ok
    })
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
            glubsub.broadcast(
              state.topic,
              LobbySharedMsg(LobbyClosed(state.name)),
            )
          actor.stop()
        }
        False -> {
          let assert Ok(_) =
            glubsub.broadcast(state.topic, LobbySharedMsg(LobbyLeft(player.id)))
          actor.continue(new_info)
        }
      }
    }
    // Nobody readies up during a round.
    PlayerReady(_) if state.game != None -> actor.continue(state)
    PlayerReady(player) -> {
      let new_players =
        set.map(state.players, fn(p) {
          case p.id == player.id {
            True -> Player(..p, status: Ready)
            False -> p
          }
        })
      let state = LobbyInfo(..state, players: new_players)
      let all_ready =
        set.to_list(new_players)
        |> list.all(fn(p) { p.status == Ready })

      case all_ready, state.match, state.status {
        // Between rounds: on to the next.
        True, Some(match), Playing ->
          actor.continue(start_round(state, match.next_round(match)))
        True, _, _ -> actor.continue(start_match(state))
        False, _, _ -> {
          let assert Ok(_) =
            glubsub.broadcast(
              state.topic,
              LobbySharedMsg(PlayerBecameReady(player.id)),
            )
          actor.continue(state)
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
    // The settings can't change during a match.
    SetMatchSettings(player, target, gaps)
      if player.id == state.host_id && state.status != Playing
    -> {
      let new_state = LobbyInfo(..state, target:, gaps:)
      broadcast_updated(new_state)
      actor.continue(new_state)
    }
    SetMatchSettings(..) -> actor.continue(state)
    GameEvent(game_server.ScoresChanged(match)) -> {
      let new_state = LobbyInfo(..state, match: Some(match))
      broadcast_updated(new_state)
      actor.continue(new_state)
    }
    // Back to the room, to see the scores. The next round starts when
    // everyone is ready, or after a short wait.
    GameEvent(game_server.RoundFinished(match, match_over: False)) -> {
      process.send_after(state.subject, state.timing.tick_ms, Tick(match.round))
      let new_state =
        LobbyInfo(
          ..state,
          players: set.map(state.players, fn(p) {
            Player(..p, status: NotReady)
          }),
          game: None,
          match: Some(match),
          next_round_in: Some(state.timing.between_rounds),
        )
      broadcast_updated(new_state)
      actor.continue(new_state)
    }
    // Back to the room for good: everyone readies up again for a new match.
    GameEvent(game_server.RoundFinished(match, match_over: True)) -> {
      let players =
        set.map(state.players, fn(p) { Player(..p, status: NotReady) })
      let status = case set.size(players) >= state.max_players {
        True -> Full
        False -> Waiting
      }
      let new_state =
        LobbyInfo(
          ..state,
          players:,
          status:,
          game: None,
          match: Some(match),
          next_round_in: None,
        )
      broadcast_updated(new_state)
      actor.continue(new_state)
    }
    Tick(round) ->
      case state.match, state.next_round_in, state.game {
        Some(match), Some(left), None if match.round == round ->
          case left <= 1 {
            True -> actor.continue(start_round(state, match.next_round(match)))
            False -> {
              process.send_after(
                state.subject,
                state.timing.tick_ms,
                Tick(round),
              )
              let new_state = LobbyInfo(..state, next_round_in: Some(left - 1))
              broadcast_updated(new_state)
              actor.continue(new_state)
            }
          }
        _, _, _ -> actor.continue(state)
      }
    CloseLobby -> {
      stop_game(state.game)
      let assert Ok(_) =
        glubsub.broadcast(state.topic, LobbySharedMsg(LobbyClosed(state.name)))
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

pub fn set_match_settings(
  subject: Subject(LobbyMsg),
  player: Player,
  target: Option(Int),
  gaps: Gaps,
) -> Nil {
  actor.send(subject, SetMatchSettings(player, target, gaps))
}

/// The points needed to win, once the match has started or as things stand.
pub fn target(info: LobbyInfo) -> Int {
  case info.match, info.status {
    Some(match), Playing -> match.target
    _, _ ->
      option.unwrap(info.target, match.default_target(set.size(info.players)))
  }
}

pub fn close_lobby(subject: Subject(LobbyMsg)) -> Nil {
  actor.send(subject, CloseLobby)
}

/// A new match, with the settings as they are now.
fn start_match(state: LobbyInfo) -> LobbyInfo {
  let ids = state.players |> set.to_list |> list.map(fn(p) { p.id })
  start_round(state, match.new(ids, state.target))
}

/// Puts everyone in a game playing this round of the match.
fn start_round(state: LobbyInfo, match: Match) -> LobbyInfo {
  stop_game(state.game)
  let players = set.map(state.players, fn(p) { Player(..p, status: InGame) })
  let lobby = state.subject
  let started =
    game_server.start(
      players
        |> set.to_list
        |> list.map(fn(p) {
          game_server.Player(id: p.id, name: p.name, colour: p.colour)
        }),
      match,
      state.gaps,
      state.timing.game,
      fn(event) { process.send(lobby, GameEvent(event)) },
    )
  let new_state =
    LobbyInfo(
      ..state,
      players:,
      status: Playing,
      game: option.from_result(started),
      match: Some(match),
      next_round_in: None,
    )
  broadcast_updated(new_state)
  new_state
}

fn broadcast_updated(state: LobbyInfo) -> Nil {
  let assert Ok(_) =
    glubsub.broadcast(state.topic, LobbySharedMsg(LobbyUpdated(state.name)))
  Nil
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
