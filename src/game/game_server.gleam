//// One game, run by one process for everyone in a lobby.
////
//// Each player's screen joins the game and is sent a snapshot of everything
//// so far, then a small update every frame: where the heads are and how the
//// trails changed. Turns go to this process, so every player sees the same
//// game.

import game/simulation.{type Simulation, type Snake}
import game/time
import game/trail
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
    /// The countdown starts here and goes down by one every `countdown_ms`.
    countdown_from: Int,
    countdown_ms: Int,
    /// Updates are sent every `frame_ms`, each after `steps_per_frame` steps
    /// of the simulation.
    frame_ms: Int,
    steps_per_frame: Int,
    /// How long a finished game waits to be replaced before stopping itself.
    linger_ms: Int,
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
    linger_ms: 10 * 60 * 1000,
  )
}

pub type Phase {
  Countdown(Int)
  Playing
  /// The winner, if there is one.
  Ended(Option(String))
}

pub type Head {
  Head(id: String, x: Float, y: Float, angle: Float, alive: Bool)
}

pub type Update {
  /// Everything so far. Sent once, when a screen joins.
  Snapshot(phase: Phase, size: Int, snakes: List(Snake))
  /// What changed since the last update.
  Frame(phase: Phase, heads: List(Head), changes: List(#(String, trail.Change)))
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
    simulation: Simulation,
    phase: Phase,
    subscribers: List(#(Pid, Subject(Update))),
    /// When the next frame is due, in milliseconds of monotonic time.
    next_frame_at: Int,
  )
}

/// Starts a game for these players. The game isn't linked to the caller, so
/// a crash in one game can't take down the lobby that started it.
pub fn start(
  players: List(#(String, Colour)),
  settings: Settings,
) -> Result(Subject(Message), actor.StartError) {
  let simulation =
    simulation.new(players, simulation.NormalGaps, rng.random_seed())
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
          simulation:,
          phase: Countdown(settings.countdown_from),
          subscribers: [],
          next_frame_at: 0,
        )
      let state = case settings.countdown_from <= 0 {
        True -> start_playing(state)
        False -> {
          process.send_after(self, settings.countdown_ms, Advance)
          state
        }
      }
      actor.initialised(state)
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
      process.send(
        subscriber,
        Snapshot(
          phase: state.phase,
          size: state.simulation.size,
          snakes: simulation.snakes(state.simulation),
        ),
      )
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

    Advance -> actor.continue(advance(state))

    Stop -> actor.stop()

    Ignore -> actor.continue(state)
  }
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
    Ended(_) -> state
  }
}

fn start_playing(state: State) -> State {
  let state = State(..state, phase: Playing, next_frame_at: time.now_ms())
  broadcast(state, [])
  schedule_frame(state)
}

fn play_frame(state: State) -> State {
  let #(simulation, changes) =
    steps(state.simulation, state.settings.steps_per_frame, [])
  let phase = case simulation.result(simulation) {
    Some(winner) -> Ended(winner)
    None -> Playing
  }
  let state = State(..state, simulation:, phase:)
  broadcast(state, changes)
  case phase {
    Ended(_) -> {
      process.send_after(state.self, state.settings.linger_ms, Stop)
      state
    }
    _ -> schedule_frame(state)
  }
}

/// Runs up to `n` steps, stopping early if the game ends.
fn steps(
  sim: Simulation,
  n: Int,
  changes: List(List(#(String, trail.Change))),
) -> #(Simulation, List(#(String, trail.Change))) {
  case n <= 0 || simulation.result(sim) != None {
    True -> #(sim, changes |> list.reverse |> list.flatten)
    False -> {
      let #(sim, step_changes) = simulation.step(sim)
      steps(sim, n - 1, [step_changes, ..changes])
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
  let frame = Frame(phase: state.phase, heads:, changes:)
  list.each(state.subscribers, fn(s) { process.send(s.1, frame) })
}
