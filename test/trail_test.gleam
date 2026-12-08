import game/trail
import gleam/int
import gleam/list

/// The whole numbers from `from` to `to`, inclusive.
fn range(from: Int, to: Int) -> List(Int) {
  int.range(from:, to: to + 1, with: [], run: list.prepend) |> list.reverse
}

fn line(trail: trail.Trail, from: Int, to: Int) -> trail.Trail {
  range(from, to)
  |> list.fold(trail, fn(trail, i) {
    trail.extend(trail, #(int.to_float(i), 0.0))
  })
}

pub fn full_chunks_are_finished_test() {
  let t = line(trail.new(), 1, trail.chunk_size + 1)
  let assert [first, second] = trail.chunks(t)
  assert first.length == trail.chunk_size
  assert first.index == 0
  // The next chunk starts with the point that ended the last one, then the
  // one point that didn't fit.
  assert second.index == 1
  assert second.points == [#(33.0, 0.0), #(32.0, 0.0)]
}

pub fn lifting_starts_a_new_segment_test() {
  let t =
    line(trail.new(), 1, 3)
    |> trail.lift
    |> line(10, 12)
  let assert [first, second] = trail.chunks(t)
  assert first.segment == 0
  assert second.segment == 1
  assert second.index == 0
  assert second.points == [#(12.0, 0.0), #(11.0, 0.0), #(10.0, 0.0)]
}

pub fn lifting_twice_leaves_no_empty_chunks_test() {
  let t = line(trail.new(), 1, 3) |> trail.lift |> trail.lift
  assert list.length(trail.chunks(t)) == 1
}

pub fn is_near_finds_points_in_any_chunk_test() {
  let t = line(trail.new(), 0, 100)
  assert trail.is_near(t, 5.0, 1.0, distance: 2.0, skip: 0)
  assert trail.is_near(t, 70.0, -1.5, distance: 2.0, skip: 0)
  assert !trail.is_near(t, 50.0, 5.0, distance: 2.0, skip: 0)
  assert !trail.is_near(t, 105.0, 0.0, distance: 2.0, skip: 0)
}

pub fn is_near_skips_the_newest_points_test() {
  let t = line(trail.new(), 0, 100)
  // The newest point is (100, 0); skipping 50 leaves points up to (50, 0).
  assert !trail.is_near(t, 100.0, 0.0, distance: 2.0, skip: 50)
  assert !trail.is_near(t, 60.0, 0.0, distance: 2.0, skip: 50)
  assert trail.is_near(t, 50.0, 0.0, distance: 2.0, skip: 50)
}

pub fn changes_rebuild_the_same_trail_test() {
  let changes = [
    trail.Extend(#(1.0, 1.0)),
    trail.Extend(#(2.0, 2.0)),
    trail.Lift,
    trail.Extend(#(5.0, 5.0)),
  ]
  let t = list.fold(changes, trail.new(), trail.apply)
  let expected =
    trail.new()
    |> trail.extend(#(1.0, 1.0))
    |> trail.extend(#(2.0, 2.0))
    |> trail.lift
    |> trail.extend(#(5.0, 5.0))
  assert t == expected
}
