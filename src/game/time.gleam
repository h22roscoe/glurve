import gleam/erlang/atom.{type Atom}

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(unit: Atom) -> Int

/// Milliseconds of a clock that only goes forwards, for timing frames.
pub fn now_ms() -> Int {
  monotonic_time(atom.create("millisecond"))
}
