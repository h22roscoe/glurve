import gleam/list
import gleam/set
import lobby/lobby
import player/colour

pub fn free_colours_skips_taken_colours_test() {
  let free = lobby.free_colours(set.from_list([colour.Red, colour.Blue]))
  assert !list.contains(free, colour.Red)
  assert !list.contains(free, colour.Blue)
  assert list.length(free) == set.size(colour.all()) - 2
}

pub fn free_colours_falls_back_to_all_colours_test() {
  let free = lobby.free_colours(colour.all())
  assert list.length(free) == set.size(colour.all())
}

pub fn taken_colours_ignores_the_player_themselves_test() {
  let me = lobby.Player("me", "Me", colour.Red, lobby.NotReady)
  let them = lobby.Player("them", "Them", colour.Blue, lobby.NotReady)
  assert lobby.taken_colours(set.from_list([me, them]), "me")
    == set.from_list([colour.Blue])
}
