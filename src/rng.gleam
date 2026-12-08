//// Non-deterministic randomness on top of prng, whose generators are
//// deterministic: seeds come from the runtime's random number generator.

import gleam/int
import prng/random.{type Generator, type Seed}

/// A fresh, unpredictable seed.
pub fn random_seed() -> Seed {
  random.new_seed(int.random(random.max_int))
}

/// One value from a generator, using a fresh seed.
pub fn sample(generator: Generator(a)) -> a {
  let #(value, _) = random.step(generator, random_seed())
  value
}
