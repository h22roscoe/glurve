import gleam/float
import gleam/int
import gleam/list
import gleam/string
import lustre/attribute
import lustre/element
import lustre/element/svg
import player/colour

pub const tail_radius = 3.0

pub type TurnDirection {
  Left
  Right
  Straight
  /// Turn towards a point, given as fractions of the board's width and height.
  Facing(x: Float, y: Float)
}

pub fn to_svg_head(
  colour: colour.Colour,
  tip_x: Float,
  tip_y: Float,
  left_x: Float,
  left_y: Float,
  right_x: Float,
  right_y: Float,
) -> element.Element(a) {
  // Source triangle in the asset (viewBox 0 0 100 100):
  // tip=(90,50), left=(20,10), right=(20,90)
  let p0x = 90.0
  let p0y = 50.0
  let p1x = 20.0
  let p1y = 10.0
  let p2x = 20.0
  let p2y = 90.0

  let m00 = p1x -. p0x
  let m01 = p2x -. p0x
  let m10 = p1y -. p0y
  let m11 = p2y -. p0y
  let det = m00 *. m11 -. m01 *. m10

  // Inverse of M
  let inv00 = m11 /. det
  let inv01 = 0.0 -. m01 /. det
  let inv10 = 0.0 -. m10 /. det
  let inv11 = m00 /. det

  let n00 = left_x -. tip_x
  let n01 = right_x -. tip_x
  let n10 = left_y -. tip_y
  let n11 = right_y -. tip_y

  // A = N * inv(M)
  let a = n00 *. inv00 +. n01 *. inv10
  let c = n00 *. inv01 +. n01 *. inv11
  let b = n10 *. inv00 +. n11 *. inv10
  let d = n10 *. inv01 +. n11 *. inv11

  // t = Q0 - A * P0
  let e = tip_x -. a *. p0x -. c *. p0y
  let f = tip_y -. b *. p0x -. d *. p0y

  let matrix =
    "matrix("
    <> float.to_string(a)
    <> " "
    <> float.to_string(b)
    <> " "
    <> float.to_string(c)
    <> " "
    <> float.to_string(d)
    <> " "
    <> float.to_string(e)
    <> " "
    <> float.to_string(f)
    <> ")"

  let href = colour.to_svg_head_href(colour)

  svg.image([
    attribute.attribute("href", href),
    attribute.attribute("width", "100"),
    attribute.attribute("height", "100"),
    attribute.attribute("transform", matrix),
  ])
}

pub fn tail_polyline(
  points: List(#(Float, Float)),
  colour: colour.Colour,
) -> element.Element(a) {
  let coords =
    points
    |> list.map(fn(coord) {
      // A tenth of a unit is finer than the screen can show, and keeps
      // what is sent to the browser small.
      let #(x, y) = coord
      float.to_string(float.to_precision(x, 1))
      <> ","
      <> float.to_string(float.to_precision(y, 1))
    })
    |> string.join(" ")

  svg.polyline([
    colour.to_tail_styles(colour),
    attribute.attribute("points", coords),
    attribute.attribute(
      "stroke-width",
      float.round(tail_radius) |> int.to_string(),
    ),
    attribute.attribute("fill", "none"),
    attribute.attribute("stroke-linecap", "round"),
    attribute.attribute("stroke-linejoin", "round"),
  ])
}
