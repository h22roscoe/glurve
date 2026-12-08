//// One round of a match, run by one process for everyone in a lobby.
////
//// Each player's screen joins the round and is sent a snapshot of it so far,
//// then a small update every frame: where the heads are and how the trails
//// changed. Turns go to this process, so every player sees the same game.
//// Players score as others crash. When the round is over, its result stays on
//// the board for a moment, then the lobby is told and the process stops.

import game/match.{type Match}
import game/simulation.{type Gaps, type Simulation, type Snake}
import game/time
import game/trail
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Pid, type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import player/colour.{type Colour}
import player/player.{type TurnDirection}
import rng

pub type Settings {
  Settings(
    /// Each round's countdown starts here and goes down by one every
    /// `countdown_ms`.
    countdown_from: Int,
    countdown_ms: Int,
    /// Updates are sent every `frame_ms`, each after `steps_per_frame` steps
    /// of the simulation.
    frame_ms: Int,
    steps_per_frame: Int,
    /// How long the result of a round, and of the match, stays on the board.
    round_over_ms: Int,
    match_over_ms: Int,
  )
}

/// A 3 second countdown, then 50 frames a second of 2 steps each: the
/// simulation runs 100 steps a second.
pub fn default_settings() -> Settings {
  Settings(
    countdown_from: 3,
    countdown_ms: 1000,
    frame_ms: 20,
    steps_per_frame: 2,
    round_over_ms: 2000,
    match_over_ms: 3000,
  )
}

pub type Player {
  Player(id: String, name: String, colour: Colour)
}

pub type Phase {
  Countdown(Int)
  Playing
  /// The round's winner, if there is one.
  RoundOver(Option(String))
  /// The match's winner, if there is one.
  MatchOver(Option(String))
}

pub type Head {
  Head(id: String, x: Float, y: Float, angle: Float, alive: Bool)
}

pub type Update {
  /// The whole round so far. Sent when a screen joins.
  Snapshot(
    phase: Phase,
    match: Match,
    names: Dict(String, String),
    size: Int,
    snakes: List(Snake),
  )
  /// What changed since the last update.
  Frame(
    phase: Phase,
    match: Match,
    heads: List(Head),
    changes: List(#(String, trail.Change)),
  )
}

/// What the lobby is told about the round.
pub type Event {
  /// Someone crashed and the others scored.
  ScoresChanged(Match)
  /// The round is over and its result has been shown, and the game has
  /// stopped. The match is over too if someone has won it, or if there was
  /// only one player.
  RoundFinished(match: Match, match_over: Bool)
}

pub type Message {
  /// Start sending updates to this subject, beginning with a snapshot.
  Join(Subject(Update))
  Turn(player_id: String, direction: TurnDirection)
  Stop
  Advance
  SubscriberDown(Pid)
  Ignore
}

type State {
  State(
    self: Subject(Message),
    settings: Settings,
    players: List(Player),
    on_event: fn(Event) -> Nil,
    match: Match,
    simulation: Simulation,
    phase: Phase,
    subscribers: List(#(Pid, Subject(Update))),
    /// When the next frame is due, in milliseconds of monotonic time.
    next_frame_at: Int,
  )
}

/// Starts the match's current round for these players, on a fresh board.
/// `on_event` is called from the game's process. The game isn't linked to the
/// caller, so a crash in one game can't take down the lobby that started it.
pub fn start(
  players: List(Player),
  match: Match,
  gaps: Gaps,
  settings: Settings,
  on_event: fn(Event) -> Nil,
) -> Result(Subject(Message), actor.StartError) {
  let started =
    actor.new_with_initialiser(1000, fn(self) {
      let selector =
        process.new_selector()
        |> process.select(self)
        |> process.select_monitors(fn(down) {
          case down {
            process.ProcessDown(pid:, ..) -> SubscriberDown(pid)
            process.PortDown(..) -> Ignore
          }
        })
      let state =
        State(
          self:,
          settings:,
          players:,
          on_event:,
          match:,
          simulation: new_board(players, gaps),
          phase: Countdown(settings.countdown_from),
          subscribers: [],
          next_frame_at: 0,
        )
      actor.initialised(start_countdown(state))
      |> actor.selecting(selector)
      |> actor.returning(self)
      |> Ok
    })
    |> actor.on_message(handle_message)
    |> actor.start
  case started {
    Ok(actor.Started(pid:, data: subject)) -> {
      process.unlink(pid)
      Ok(subject)
    }
    Error(error) -> Error(error)
  }
}

pub fn join(game: Subject(Message), subscriber: Subject(Update)) -> Nil {
  process.send(game, Join(subscriber))
}

pub fn turn(
  game: Subject(Message),
  player_id: String,
  direction: TurnDirection,
) -> Nil {
  process.send(game, Turn(player_id, direction))
}

pub fn stop(game: Subject(Message)) -> Nil {
  process.send(game, Stop)
}

fn handle_message(
  state: State,
  message: Message,
) -> actor.Next(State, Message) {
  case message {
    Join(subscriber) -> {
      let subscribers = case process.subject_owner(subscriber) {
        Ok(pid) -> {
          let _monitor = process.monitor(pid)
          [#(pid, subscriber), ..state.subscribers]
        }
        Error(_) -> state.subscribers
      }
      process.send(subscriber, snapshot(state))
      actor.continue(State(..state, subscribers:))
    }

    SubscriberDown(pid) ->
      actor.continue(
        State(
          ..state,
          subscribers: list.filter(state.subscribers, fn(s) { s.0 != pid }),
        ),
      )

    Turn(player_id, direction) ->
      actor.continue(
        State(
          ..state,
          simulation: simulation.set_turning(
            state.simulation,
            player_id,
            direction,
          ),
        ),
      )

    Advance ->
      case state.phase {
        RoundOver(_) -> {
          state.on_event(RoundFinished(state.match, match_over: False))
          actor.stop()
        }
        MatchOver(_) -> {
          state.on_event(RoundFinished(state.match, match_over: True))
          actor.stop()
        }
        _ -> actor.continue(advance(state))
      }

    Stop -> actor.stop()

    Ignore -> actor.continue(state)
  }
}

fn new_board(players: List(Player), gaps: Gaps) -> Simulation {
  players
  |> list.map(fn(p) { #(p.id, p.colour) })
  |> simulation.new(gaps, rng.random_seed())
}

fn snapshot(state: State) -> Update {
  Snapshot(
    phase: state.phase,
    match: state.match,
    names: state.players
      |> list.map(fn(p) { #(p.id, p.name) })
      |> dict.from_list,
    size: state.simulation.size,
    snakes: simulation.snakes(state.simulation),
  )
}

fn advance(state: State) -> State {
  case state.phase {
    Countdown(n) if n <= 1 -> start_playing(state)
    Countdown(n) -> {
      process.send_after(state.self, state.settings.countdown_ms, Advance)
      let state = State(..state, phase: Countdown(n - 1))
      broadcast(state, [])
      state
    }
    Playing -> play_frame(state)
    RoundOver(_) | MatchOver(_) -> state
  }
}

fn start_countdown(state: State) -> State {
  case state.settings.countdown_from <= 0 {
    True -> start_playing(state)
    False -> {
      process.send_after(state.self, state.settings.countdown_ms, Advance)
      state
    }
  }
}

fn start_playing(state: State) -> State {
  let state = State(..state, phase: Playing, next_frame_at: time.now_ms())
  broadcast(state, [])
  schedule_frame(state)
}

fn play_frame(state: State) -> State {
  let #(simulation, match, changes) =
    steps(state.simulation, state.match, state.settings.steps_per_frame, [])
  let phase = case simulation.result(simulation) {
    None -> Playing
    Some(round_winner) ->
      case match.winner(match), list.length(state.players) <= 1 {
        Some(match_winner), _ -> MatchOver(Some(match_winner))
        // Alone, there is nothing to score: the match is one round.
        None, True -> MatchOver(None)
        None, False -> RoundOver(round_winner)
      }
  }
  let scored = match.scores != state.match.scores
  let state = State(..state, simulation:, match:, phase:)
  broadcast(state, changes)
  case phase {
    Playing -> {
      case scored {
        True -> state.on_event(ScoresChanged(match))
        False -> Nil
      }
      schedule_frame(state)
    }
    RoundOver(_) -> {
      state.on_event(ScoresChanged(match))
      process.send_after(state.self, state.settings.round_over_ms, Advance)
      state
    }
    MatchOver(_) -> {
      state.on_event(ScoresChanged(match))
      process.send_after(state.self, state.settings.match_over_ms, Advance)
      state
    }
    Countdown(_) -> state
  }
}

/// Runs up to `n` steps, stopping early if the round ends, and scores any
/// crashes.
fn steps(
  sim: Simulation,
  match: Match,
  n: Int,
  changes: List(List(#(String, trail.Change))),
) -> #(Simulation, Match, List(#(String, trail.Change))) {
  case n <= 0 || simulation.result(sim) != None {
    True -> #(sim, match, changes |> list.reverse |> list.flatten)
    False -> {
      let alive_before = simulation.alive(sim)
      let #(sim, step_changes) = simulation.step(sim)
      let alive = simulation.alive(sim)
      let crashed =
        list.filter(alive_before, fn(id) { !list.contains(alive, id) })
      let match = match.award(match, crashed, alive)
      steps(sim, match, n - 1, [step_changes, ..changes])
    }
  }
}

/// Frames are due every `frame_ms` from when play started, so a slow frame
/// doesn't push every later one back.
fn schedule_frame(state: State) -> State {
  let next_frame_at = state.next_frame_at + state.settings.frame_ms
  let delay = int.max(0, next_frame_at - time.now_ms())
  process.send_after(state.self, delay, Advance)
  State(..state, next_frame_at:)
}

fn broadcast(state: State, changes: List(#(String, trail.Change))) -> Nil {
  let heads =
    simulation.snakes(state.simulation)
    |> list.map(fn(s) {
      Head(id: s.id, x: s.x, y: s.y, angle: s.angle, alive: s.alive)
    })
  let frame = Frame(phase: state.phase, match: state.match, heads:, changes:)
  list.each(state.subscribers, fn(s) { process.send(s.1, frame) })
}
