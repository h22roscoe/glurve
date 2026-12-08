//// Development entry point: `gleam dev` runs the game with hot reloading.
//// It lives in dev/ because radiate is a dev dependency, which production
//// code may not import.

import glurve
import radiate

pub fn main() {
  let _ =
    radiate.new()
    |> radiate.add_dir(".")
    |> radiate.start()
  glurve.main()
}
