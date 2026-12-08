//// The rules of the game, as pure functions: where everyone starts, how they
//// move and leave trails and gaps, and who crashes.
////
//// The game server runs one simulation per game and sends what changes to
//// every player, so everyone sees the same game.

import game/trail.{type Trail}
import gleam/dict.{type Dict}
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam_community/maths
import player/colour.{type Colour}
import player/player.{type TurnDirection, Facing, Left, Right, Straight}
import prng/random.{type Seed}

/// Distance moved each step. The game runs 100 steps a second.
pub const speed = 1.0

/// Radians turned each step while turning.
pub const turn_rate = 0.05

/// Half the width of a trail: a head this close to another trail crashes.
pub const trail_radius = 3.0

/// A head can't crash into the newest part of its own trail, which it is
/// always touching.
const own_trail_grace_points = 50

/// How often trails have gaps in them.
pub type Gaps {
  NoGaps
  RareGaps
  NormalGaps
  FrequentGaps
}

pub fn gaps_to_string(gaps: Gaps) -> String {
  case gaps {
    NoGaps -> "Off"
    RareGaps -> "Rare"
    NormalGaps -> "Normal"
    FrequentGaps -> "Often"
  }
}

pub fn gaps_from_string(gaps: String) -> Result(Gaps, Nil) {
  case gaps {
    "Off" -> Ok(NoGaps)
    "Rare" -> Ok(RareGaps)
    "Normal" -> Ok(NormalGaps)
    "Often" -> Ok(FrequentGaps)
    _ -> Error(Nil)
  }
}

pub const all_gaps = [NoGaps, RareGaps, NormalGaps, FrequentGaps]

pub type Gap {
  /// Leaving a trail until the given step.
  Solid(until: Int)
  /// Leaving a gap until the given step.
  Gapping(until: Int)
}

pub type Snake {
  Snake(
    id: String,
    colour: Colour,
    x: Float,
    y: Float,
    angle: Float,
    turning: TurnDirection,
    alive: Bool,
    gap: Gap,
    trail: Trail,
  )
}

pub type Simulation {
  Simulation(
    size: Int,
    step: Int,
    snakes: Dict(String, Snake),
    seed: Seed,
    gaps: Gaps,
  )
}

/// The board is square, and bigger for more players.
pub fn board_size(players: Int) -> Int {
  int.clamp(480 + int.max(0, players - 2) * 40, min: 480, max: 900)
}

pub fn new(
  players: List(#(String, Colour)),
  gaps: Gaps,
  seed: Seed,
) -> Simulation {
  let size = board_size(list.length(players))
  let #(snakes, seed) =
    list.fold(players, #([], seed), fn(acc, player) {
      let #(snakes, seed) = acc
      let #(id, colour) = player
      let #(#(x, y), seed) = start_position(size, snakes, seed)
      let #(angle, seed) = start_angle(size, x, y, seed)
      let #(solid_for, seed) = random.step(solid_for(gaps), seed)
      let snake =
        Snake(
          id:,
          colour:,
          x:,
          y:,
          angle:,
          turning: Straight,
          alive: True,
          gap: Solid(solid_for),
          trail: trail.new(),
        )
      #([snake, ..snakes], seed)
    })
  let snakes = snakes |> list.map(fn(s) { #(s.id, s) }) |> dict.from_list
  Simulation(size:, step: 0, snakes:, seed:, gaps:)
}

/// Somewhere in the middle 60% of the board, not too close to anyone else.
fn start_position(
  size: Int,
  others: List(Snake),
  seed: Seed,
) -> #(#(Float, Float), Seed) {
  let size = int.to_float(size)
  let coordinate = random.float(size *. 0.2, size *. 0.8)
  let point = {
    use x <- random.then(coordinate)
    use y <- random.map(coordinate)
    #(x, y)
  }
  let far_enough = fn(p: #(Float, Float)) {
    list.all(others, fn(s) {
      let dx = s.x -. p.0
      let dy = s.y -. p.1
      dx *. dx +. dy *. dy >. size *. size *. 0.04
    })
  }
  try_start_position(point, far_enough, seed, 50)
}

fn try_start_position(
  point: random.Generator(#(Float, Float)),
  far_enough: fn(#(Float, Float)) -> Bool,
  seed: Seed,
  attempts: Int,
) -> #(#(Float, Float), Seed) {
  let #(p, seed) = random.step(point, seed)
  case attempts <= 1 || far_enough(p) {
    True -> #(p, seed)
    False -> try_start_position(point, far_enough, seed, attempts - 1)
  }
}

/// Roughly towards the middle of the board, so nobody starts facing a wall.
fn start_angle(size: Int, x: Float, y: Float, seed: Seed) -> #(Float, Seed) {
  let middle = int.to_float(size) /. 2.0
  let towards_middle = maths.atan2(middle -. y, middle -. x)
  let #(offset, seed) =
    random.step(random.float(maths.pi() /. -2.0, maths.pi() /. 2.0), seed)
  #(towards_middle +. offset, seed)
}

/// How many steps a stretch of trail lasts before the next gap.
fn solid_for(gaps: Gaps) -> random.Generator(Int) {
  case gaps {
    // Longer than any game: in 10 minutes there are 60,000 steps.
    NoGaps -> random.constant(1_000_000_000)
    RareGaps -> random.int(400, 900)
    NormalGaps -> random.int(150, 500)
    FrequentGaps -> random.int(80, 250)
  }
}

/// How many steps a gap lasts.
fn gapping_for() -> random.Generator(Int) {
  random.int(30, 80)
}

pub fn set_turning(
  simulation: Simulation,
  id: String,
  turning: TurnDirection,
) -> Simulation {
  case dict.get(simulation.snakes, id) {
    Ok(snake) if snake.alive ->
      Simulation(
        ..simulation,
        snakes: dict.insert(simulation.snakes, id, Snake(..snake, turning:)),
      )
    _ -> simulation
  }
}

pub fn snakes(simulation: Simulation) -> List(Snake) {
  dict.values(simulation.snakes)
}

/// Moves everyone still alive one step, then works out who crashed. Returns
/// how each trail changed, by player id.
pub fn step(
  simulation: Simulation,
) -> #(Simulation, List(#(String, trail.Change))) {
  let #(moved, changes, seed) =
    simulation.snakes
    |> dict.values
    |> list.fold(#([], [], simulation.seed), fn(acc, snake) {
      let #(moved, changes, seed) = acc
      case snake.alive {
        False -> #([snake, ..moved], changes, seed)
        True -> {
          let #(snake, change, seed) = move(snake, simulation, seed)
          let changes = case change {
            Some(change) -> [#(snake.id, change), ..changes]
            None -> changes
          }
          #([snake, ..moved], changes, seed)
        }
      }
    })

  let crashed =
    moved
    |> list.filter(fn(snake) {
      snake.alive && has_crashed(snake, moved, simulation.size)
    })
    |> list.map(fn(snake) { snake.id })

  let snakes =
    moved
    |> list.map(fn(snake) {
      case list.contains(crashed, snake.id) {
        True -> #(snake.id, Snake(..snake, alive: False, turning: Straight))
        False -> #(snake.id, snake)
      }
    })
    |> dict.from_list

  #(
    Simulation(..simulation, step: simulation.step + 1, snakes:, seed:),
    list.reverse(changes),
  )
}

fn move(
  snake: Snake,
  simulation: Simulation,
  seed: Seed,
) -> #(Snake, Option(trail.Change), Seed) {
  let step = simulation.step
  let size = simulation.size
  let angle = turn(snake, size)
  let x = snake.x +. maths.cos(angle) *. speed
  let y = snake.y +. maths.sin(angle) *. speed

  let #(gap, seed) = case snake.gap {
    Solid(until) if step >= until -> {
      let #(steps, seed) = random.step(gapping_for(), seed)
      #(Gapping(step + steps), seed)
    }
    Gapping(until) if step >= until -> {
      let #(steps, seed) = random.step(solid_for(simulation.gaps), seed)
      #(Solid(step + steps), seed)
    }
    gap -> #(gap, seed)
  }

  let change = case snake.gap, gap {
    _, Solid(_) -> Some(trail.Extend(#(x, y)))
    Solid(_), Gapping(_) -> Some(trail.Lift)
    Gapping(_), Gapping(_) -> None
  }
  let trail = case change {
    Some(change) -> trail.apply(snake.trail, change)
    None -> snake.trail
  }

  #(Snake(..snake, x:, y:, angle:, gap:, trail:), change, seed)
}

fn turn(snake: Snake, size: Int) -> Float {
  case snake.turning {
    Straight -> snake.angle
    Left -> snake.angle -. turn_rate
    Right -> snake.angle +. turn_rate
    // Turn towards a point, given as a fraction of the board's size.
    Facing(x, y) -> {
      let dx = x *. int.to_float(size) -. snake.x
      let dy = y *. int.to_float(size) -. snake.y
      case dx *. dx +. dy *. dy <. 1.0e-12 {
        True -> snake.angle
        False -> {
          let fx = maths.cos(snake.angle)
          let fy = maths.sin(snake.angle)
          // The smallest signed angle from straight ahead to the point.
          let delta = maths.atan2(fx *. dy -. fy *. dx, fx *. dx +. fy *. dy)
          snake.angle +. float.clamp(delta, 0.0 -. turn_rate, turn_rate)
        }
      }
    }
  }
}

fn has_crashed(snake: Snake, everyone: List(Snake), size: Int) -> Bool {
  let size = int.to_float(size)
  let off_board =
    snake.x <=. 0.0 || snake.x >=. size || snake.y <=. 0.0 || snake.y >=. size
  off_board
  || trail.is_near(
    snake.trail,
    snake.x,
    snake.y,
    distance: trail_radius *. 2.0,
    skip: own_trail_grace_points,
  )
  || list.any(everyone, fn(other) {
    other.id != snake.id
    && {
      head_on(snake, other)
      || trail.is_near(
        other.trail,
        snake.x,
        snake.y,
        distance: trail_radius,
        skip: 0,
      )
    }
  })
}

fn head_on(snake: Snake, other: Snake) -> Bool {
  let dx = snake.x -. other.x
  let dy = snake.y -. other.y
  other.alive && dx *. dx +. dy *. dy <. trail_radius *. trail_radius
}

/// The ids of everyone still alive.
pub fn alive(simulation: Simulation) -> List(String) {
  simulation.snakes
  |> dict.values
  |> list.filter(fn(snake) { snake.alive })
  |> list.map(fn(snake) { snake.id })
}

/// A game with others ends when at most one player is left; a game alone
/// ends when you crash. The winner is whoever is left, if anyone.
pub fn result(simulation: Simulation) -> Option(Option(String)) {
  let players = dict.size(simulation.snakes)
  case alive(simulation) {
    [] -> Some(None)
    [winner] if players > 1 -> Some(Some(winner))
    _ -> None
  }
}
