import game/simulation.{Simulation, Snake, Solid}
import game/trail
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import player/colour
import player/player
import prng/random

/// The whole numbers from `from` to `to`, inclusive.
fn range(from: Int, to: Int) -> List(Int) {
  int.range(from:, to: to + 1, with: [], run: list.prepend) |> list.reverse
}

fn seed(n: Int) -> random.Seed {
  random.new_seed(n)
}

fn players(n: Int) -> List(#(String, colour.Colour)) {
  range(1, n)
  |> list.map(fn(i) { #("p" <> int.to_string(i), colour.Red) })
}

/// A simulation with snakes placed by hand.
fn with_snakes(
  size: Int,
  snakes: List(simulation.Snake),
) -> simulation.Simulation {
  Simulation(
    size:,
    step: 0,
    snakes: snakes |> list.map(fn(s) { #(s.id, s) }) |> dict.from_list,
    seed: seed(1),
    gaps: simulation.NormalGaps,
  )
}

fn snake(id: String, x: Float, y: Float, angle: Float) -> simulation.Snake {
  Snake(
    id:,
    colour: colour.Blue,
    x:,
    y:,
    angle:,
    turning: player.Straight,
    alive: True,
    gap: Solid(1_000_000),
    trail: trail.new(),
  )
}

fn run(sim: simulation.Simulation, steps: Int) -> simulation.Simulation {
  case steps {
    0 -> sim
    _ -> run(simulation.step(sim).0, steps - 1)
  }
}

pub fn start_positions_are_spread_out_and_on_the_board_test() {
  range(1, 50)
  |> list.each(fn(n) {
    let sim = simulation.new(players(4), simulation.NormalGaps, seed(n))
    let size = int.to_float(sim.size)
    let snakes = simulation.snakes(sim)
    assert list.length(snakes) == 4
    list.each(snakes, fn(s) {
      assert s.x >. size *. 0.2 && s.x <. size *. 0.8
      assert s.y >. size *. 0.2 && s.y <. size *. 0.8
      assert s.alive
    })
    list.combination_pairs(snakes)
    |> list.each(fn(pair) {
      let #(a, b) = pair
      let dx = a.x -. b.x
      let dy = a.y -. b.y
      assert dx *. dx +. dy *. dy >. size *. size *. 0.04
    })
  })
}

pub fn games_differ_by_seed_test() {
  let a = simulation.new(players(2), simulation.NormalGaps, seed(1))
  let b = simulation.new(players(2), simulation.NormalGaps, seed(2))
  assert simulation.snakes(a) != simulation.snakes(b)
}

pub fn snakes_move_and_leave_a_trail_test() {
  let sim = with_snakes(480, [snake("a", 100.0, 100.0, 0.0)])
  let #(sim, changes) = simulation.step(sim)
  let assert Ok(a) = dict.get(sim.snakes, "a")
  assert a.x == 101.0
  assert a.y == 100.0
  assert changes == [#("a", trail.Extend(#(101.0, 100.0)))]
}

pub fn turning_changes_the_angle_test() {
  let sim =
    with_snakes(480, [snake("a", 100.0, 100.0, 0.0)])
    |> simulation.set_turning("a", player.Right)
    |> run(10)
  let assert Ok(a) = dict.get(sim.snakes, "a")
  assert a.angle >. 0.49 && a.angle <. 0.51
}

pub fn leaving_the_board_crashes_test() {
  let sim = with_snakes(480, [snake("a", 478.5, 100.0, 0.0)]) |> run(2)
  assert simulation.alive(sim) == []
  assert simulation.result(sim) == Some(None)
}

pub fn crossing_a_trail_crashes_test() {
  // b heads down into the trail a has just left at x = 110.
  let sim =
    with_snakes(480, [
      snake("a", 100.0, 100.0, 0.0),
      snake("b", 110.0, 80.0, 1.5707963267948966),
    ])
    |> run(60)
  assert simulation.alive(sim) == ["a"]
  assert simulation.result(sim) == Some(Some("a"))
}

pub fn head_on_collisions_crash_both_test() {
  let sim =
    with_snakes(480, [
      snake("a", 100.0, 100.0, 0.0),
      snake("b", 120.0, 100.0, 3.141592653589793),
    ])
    |> run(15)
  assert simulation.alive(sim) == []
  assert simulation.result(sim) == Some(None)
}

pub fn a_full_circle_crashes_into_your_own_trail_test() {
  let sim =
    with_snakes(480, [snake("a", 240.0, 240.0, 0.0)])
    |> simulation.set_turning("a", player.Right)
    |> run(200)
  assert simulation.alive(sim) == []
}

pub fn the_game_goes_on_while_two_are_alive_test() {
  let sim =
    with_snakes(480, [
      snake("a", 100.0, 100.0, 0.0),
      snake("b", 100.0, 300.0, 0.0),
    ])
    |> run(50)
  assert simulation.result(sim) == None
}

pub fn gaps_lift_the_trail_and_put_it_down_again_test() {
  let sim =
    with_snakes(480, [
      Snake(..snake("a", 10.0, 240.0, 0.0), gap: Solid(5)),
    ])
  let #(sim, changes) =
    range(1, 200)
    |> list.fold(#(sim, []), fn(acc, _) {
      let #(sim, all) = acc
      let #(sim, changes) = simulation.step(sim)
      #(sim, list.append(all, changes))
    })
  assert list.contains(changes, #("a", trail.Lift))
  let assert Ok(a) = dict.get(sim.snakes, "a")
  // Points before the gap, then a new segment after it.
  let segments =
    trail.chunks(a.trail) |> list.map(fn(c) { c.segment }) |> list.unique
  assert segments == [0, 1]
}

pub fn board_size_grows_with_players_test() {
  assert simulation.board_size(2) == 480
  assert simulation.board_size(4) == 560
  assert simulation.board_size(100) == 900
}

pub fn no_gaps_means_one_unbroken_trail_test() {
  let sim =
    simulation.new([#("a", colour.Red)], simulation.NoGaps, seed(3))
    |> run(400)
  let snakes = simulation.snakes(sim)
  list.each(snakes, fn(s) {
    let segments =
      trail.chunks(s.trail) |> list.map(fn(c) { c.segment }) |> list.unique
    assert segments == [0] || segments == []
  })
}

pub fn gap_settings_round_trip_test() {
  list.each(simulation.all_gaps, fn(gaps) {
    assert simulation.gaps_from_string(simulation.gaps_to_string(gaps))
      == Ok(gaps)
  })
}
