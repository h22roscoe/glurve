//// A player's trail, stored in chunks of a fixed number of points.
////
//// Only the newest chunk ever changes. Finished chunks can be drawn once and
//// reused, and collision checks can skip any chunk whose bounding box is too
//// far away.

import gleam/float
import gleam/list

/// The most points in a chunk. The first point of a chunk repeats the last
/// point of the one before, so the drawn line has no breaks.
pub const chunk_size = 32

pub type Point =
  #(Float, Float)

pub type Chunk {
  Chunk(
    /// Which unbroken stretch of trail, between gaps, this chunk is part of.
    segment: Int,
    /// Where this chunk comes in its segment.
    index: Int,
    /// Newest first.
    points: List(Point),
    length: Int,
    min_x: Float,
    min_y: Float,
    max_x: Float,
    max_y: Float,
  )
}

pub type Trail {
  /// `current` is the chunk being added to; `finished` is newest first.
  Trail(current: Chunk, finished: List(Chunk))
}

/// How a trail changed in one step of the game.
pub type Change {
  /// A point was added to the end of the trail.
  Extend(Point)
  /// The trail was lifted to leave a gap: the next point starts a new segment.
  Lift
}

pub fn new() -> Trail {
  Trail(current: empty_chunk(0, 0), finished: [])
}

fn empty_chunk(segment: Int, index: Int) -> Chunk {
  Chunk(
    segment:,
    index:,
    points: [],
    length: 0,
    min_x: 0.0,
    min_y: 0.0,
    max_x: 0.0,
    max_y: 0.0,
  )
}

pub fn apply(trail: Trail, change: Change) -> Trail {
  case change {
    Extend(point) -> extend(trail, point)
    Lift -> lift(trail)
  }
}

pub fn extend(trail: Trail, point: Point) -> Trail {
  let current = add_point(trail.current, point)
  case current.length >= chunk_size {
    False -> Trail(..trail, current:)
    True ->
      Trail(
        current: add_point(
          empty_chunk(current.segment, current.index + 1),
          point,
        ),
        finished: [current, ..trail.finished],
      )
  }
}

fn add_point(chunk: Chunk, point: Point) -> Chunk {
  let #(x, y) = point
  case chunk.points {
    [] ->
      Chunk(
        ..chunk,
        points: [point],
        length: 1,
        min_x: x,
        min_y: y,
        max_x: x,
        max_y: y,
      )
    points ->
      Chunk(
        ..chunk,
        points: [point, ..points],
        length: chunk.length + 1,
        min_x: float.min(chunk.min_x, x),
        min_y: float.min(chunk.min_y, y),
        max_x: float.max(chunk.max_x, x),
        max_y: float.max(chunk.max_y, y),
      )
  }
}

pub fn lift(trail: Trail) -> Trail {
  let next = empty_chunk(trail.current.segment + 1, 0)
  case trail.current.points {
    [] -> Trail(..trail, current: next)
    _ -> Trail(current: next, finished: [trail.current, ..trail.finished])
  }
}

/// Every chunk with at least one point, oldest first.
pub fn chunks(trail: Trail) -> List(Chunk) {
  case trail.current.points {
    [] -> list.reverse(trail.finished)
    _ -> list.reverse([trail.current, ..trail.finished])
  }
}

/// Whether any point of the trail is closer than `distance` to `(x, y)`,
/// ignoring the newest `skip` points.
pub fn is_near(
  trail: Trail,
  x: Float,
  y: Float,
  distance distance: Float,
  skip skip: Int,
) -> Bool {
  chunks_near([trail.current, ..trail.finished], x, y, distance, skip)
}

fn chunks_near(
  chunks: List(Chunk),
  x: Float,
  y: Float,
  distance: Float,
  skip: Int,
) -> Bool {
  case chunks {
    [] -> False
    [chunk, ..rest] ->
      case skip >= chunk.length {
        True -> chunks_near(rest, x, y, distance, skip - chunk.length)
        False ->
          case skip == 0 && !in_box(chunk, x, y, distance) {
            True -> chunks_near(rest, x, y, distance, 0)
            False ->
              points_near(list.drop(chunk.points, skip), x, y, distance)
              || chunks_near(rest, x, y, distance, 0)
          }
      }
  }
}

fn in_box(chunk: Chunk, x: Float, y: Float, distance: Float) -> Bool {
  x >. chunk.min_x -. distance
  && x <. chunk.max_x +. distance
  && y >. chunk.min_y -. distance
  && y <. chunk.max_y +. distance
}

fn points_near(
  points: List(Point),
  x: Float,
  y: Float,
  distance: Float,
) -> Bool {
  let limit = distance *. distance
  list.any(points, fn(point) {
    let dx = x -. point.0
    let dy = y -. point.1
    dx *. dx +. dy *. dy <. limit
  })
}
