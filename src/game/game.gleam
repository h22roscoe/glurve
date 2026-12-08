//// One player's view of a game. The game itself runs in the game server:
//// this component joins it, keeps a copy of the heads and trails up to date
//// from each update, draws them, and sends the player's turns.

import game/game_server.{
  type Head, type Phase, type Update, Countdown, Frame, Head, MatchOver, Playing,
  RoundOver, Snapshot,
}
import game/match.{type Match}
import game/trail.{type Trail}
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam_community/maths
import lustre.{type App}
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/keyed
import lustre/element/svg
import lustre/event
import lustre/server_component
import player/colour.{type Colour}
import player/player.{type TurnDirection}

const head_size = 10.0

pub type StartArgs {
  StartArgs(user_id: String, game: Subject(game_server.Message))
}

pub fn component() -> App(StartArgs, Model, GameMsg) {
  lustre.application(init, update, view)
}

pub type TouchEvent {
  TouchEvent(client_x: Float, client_y: Float, pressed: Bool)
}

pub type GameMsg {
  ReceivedUpdate(Update)
  KeyDown(String)
  KeyUp(String)
  TouchDown(TouchEvent)
  NoOp
}

pub type Model {
  Model(
    player_id: String,
    game: Subject(game_server.Message),
    /// Nothing to draw until the game has sent its snapshot.
    board: Option(Board),
  )
}

pub type Board {
  Board(
    phase: Phase,
    match: Match,
    names: Dict(String, String),
    size: Int,
    colours: Dict(String, Colour),
    heads: Dict(String, Head),
    trails: Dict(String, Trail),
  )
}

fn init(args: StartArgs) -> #(Model, Effect(GameMsg)) {
  #(
    Model(player_id: args.user_id, game: args.game, board: None),
    join(args.game),
  )
}

/// Joins the game with a subject owned by this component, so the game sends
/// the snapshot and then every frame, in order, straight here.
fn join(game: Subject(game_server.Message)) -> Effect(GameMsg) {
  use _dispatch, subject <- server_component.select
  game_server.join(game, subject)
  process.new_selector()
  |> process.select_map(subject, ReceivedUpdate)
}

fn update(model: Model, msg: GameMsg) -> #(Model, Effect(GameMsg)) {
  case msg {
    ReceivedUpdate(update) -> #(
      Model(..model, board: Some(apply(model.board, update))),
      effect.none(),
    )
    KeyDown("ArrowLeft") -> turn(model, player.Left)
    KeyDown("ArrowRight") -> turn(model, player.Right)
    KeyUp("ArrowLeft") | KeyUp("ArrowRight") -> turn(model, player.Straight)
    TouchDown(TouchEvent(x, y, True)) -> turn(model, player.Facing(x, y))
    TouchDown(TouchEvent(_, _, False)) -> turn(model, player.Straight)
    KeyDown(_) | KeyUp(_) | NoOp -> #(model, effect.none())
  }
}

fn turn(model: Model, direction: TurnDirection) -> #(Model, Effect(GameMsg)) {
  #(model, {
    use _dispatch <- effect.from
    game_server.turn(model.game, model.player_id, direction)
  })
}

fn apply(board: Option(Board), update: Update) -> Board {
  case update, board {
    Snapshot(phase:, match:, names:, size:, snakes:), _ ->
      Board(
        phase:,
        match:,
        names:,
        size:,
        colours: snakes
          |> list.map(fn(s) { #(s.id, s.colour) })
          |> dict.from_list,
        heads: snakes
          |> list.map(fn(s) {
            #(
              s.id,
              Head(id: s.id, x: s.x, y: s.y, angle: s.angle, alive: s.alive),
            )
          })
          |> dict.from_list,
        trails: snakes
          |> list.map(fn(s) { #(s.id, s.trail) })
          |> dict.from_list,
      )
    Frame(phase:, match:, heads:, changes:), Some(board) ->
      Board(
        ..board,
        phase:,
        match:,
        heads: heads |> list.map(fn(h) { #(h.id, h) }) |> dict.from_list,
        trails: list.fold(changes, board.trails, fn(trails, change) {
          let #(id, change) = change
          dict.upsert(trails, id, fn(trail) {
            trail.apply(option.unwrap(trail, trail.new()), change)
          })
        }),
      )
    // The game sends the snapshot before any frame, from the same process,
    // so this can't happen.
    Frame(..), None -> panic as "game frame before snapshot"
  }
}

// EVENTS ----------------------------------------------------------------------

fn mouse_decoder() -> decode.Decoder(TouchEvent) {
  use buttons <- decode.optional_field("buttons", 1, decode.int)
  use client_x <- decode.field("offsetX", decode.int)
  use client_y <- decode.field("offsetY", decode.int)
  use height <- decode.subfield(
    ["currentTarget", "attributes", "data-height-vp", "value"],
    decode.one_of(decode.float, [
      decode.int |> decode.map(int.to_float),
      decode.string
        |> decode.map(fn(s) {
          case float.parse(s) {
            Ok(f) -> f
            Error(_) -> {
              let int_attempt = int.parse(s)
              case int_attempt {
                Ok(i) -> int.to_float(i)
                Error(_) -> 0.0
              }
            }
          }
        }),
    ]),
  )
  use width <- decode.subfield(
    ["currentTarget", "attributes", "data-width-vp", "value"],
    decode.one_of(decode.float, [
      decode.int |> decode.map(int.to_float),
      decode.string
        |> decode.map(fn(s) {
          case float.parse(s) {
            Ok(f) -> f
            Error(_) -> {
              let int_attempt = int.parse(s)
              case int_attempt {
                Ok(i) -> int.to_float(i)
                Error(_) -> 0.0
              }
            }
          }
        }),
    ]),
  )

  TouchEvent(
    client_x: int.to_float(client_x) /. width,
    client_y: int.to_float(client_y) /. height,
    pressed: buttons % 2 == 1,
  )
  |> decode.success
}

fn touch_decoder() -> decode.Decoder(TouchEvent) {
  use client_x <- decode.subfield(
    ["targetTouches", "0", "clientX"],
    decode.one_of(decode.float, [decode.int |> decode.map(int.to_float)]),
  )
  use client_y <- decode.subfield(
    ["targetTouches", "0", "clientY"],
    decode.one_of(decode.float, [decode.int |> decode.map(int.to_float)]),
  )
  use left <- decode.subfield(
    ["currentTarget", "attributes", "data-left-vp", "value"],
    decode.one_of(decode.float, [
      decode.int |> decode.map(int.to_float),
      decode.string
        |> decode.map(fn(s) {
          case float.parse(s) {
            Ok(f) -> f
            Error(_) -> {
              let int_attempt = int.parse(s)
              case int_attempt {
                Ok(i) -> int.to_float(i)
                Error(_) -> 0.0
              }
            }
          }
        }),
    ]),
  )
  use top <- decode.subfield(
    ["currentTarget", "attributes", "data-top-vp", "value"],
    decode.one_of(decode.float, [
      decode.int |> decode.map(int.to_float),
      decode.string
        |> decode.map(fn(s) {
          case float.parse(s) {
            Ok(f) -> f
            Error(_) -> {
              let int_attempt = int.parse(s)
              case int_attempt {
                Ok(i) -> int.to_float(i)
                Error(_) -> 0.0
              }
            }
          }
        }),
    ]),
  )
  use width <- decode.subfield(
    ["currentTarget", "attributes", "data-width-vp", "value"],
    decode.one_of(decode.float, [
      decode.int |> decode.map(int.to_float),
      decode.string
        |> decode.map(fn(s) {
          case float.parse(s) {
            Ok(f) -> f
            Error(_) -> {
              let int_attempt = int.parse(s)
              case int_attempt {
                Ok(i) -> int.to_float(i)
                Error(_) -> 0.0
              }
            }
          }
        }),
    ]),
  )
  use height <- decode.subfield(
    ["currentTarget", "attributes", "data-height-vp", "value"],
    decode.one_of(decode.float, [
      decode.int |> decode.map(int.to_float),
      decode.string
        |> decode.map(fn(s) {
          case float.parse(s) {
            Ok(f) -> f
            Error(_) -> {
              let int_attempt = int.parse(s)
              case int_attempt {
                Ok(i) -> int.to_float(i)
                Error(_) -> 0.0
              }
            }
          }
        }),
    ]),
  )

  TouchEvent(
    client_x: float.max(0.0, { client_x -. left }) /. width,
    client_y: float.max(0.0, { client_y -. top }) /. height,
    pressed: True,
  )
  |> decode.success
}

// VIEW ------------------------------------------------------------------------

fn view(model: Model) -> Element(GameMsg) {
  case model.board {
    None -> element.none()
    Some(board) -> view_board(model, board)
  }
}

fn view_board(model: Model, board: Board) -> Element(GameMsg) {
  let on_key_down =
    event.on_keydown(fn(key) {
      case key {
        "ArrowLeft" | "A" | "a" -> KeyDown("ArrowLeft")
        "ArrowRight" | "D" | "d" -> KeyDown("ArrowRight")
        _ -> NoOp
      }
    })

  let on_key_up =
    event.on_keyup(fn(key) {
      case key {
        "ArrowLeft" | "A" | "a" -> KeyUp("ArrowLeft")
        "ArrowRight" | "D" | "d" -> KeyUp("ArrowRight")
        _ -> NoOp
      }
    })

  let on_touch_move =
    event.on("touchmove", {
      use touch_event <- decode.then(touch_decoder())
      decode.success(TouchDown(touch_event))
    })
    |> event.prevent_default()
    |> event.throttle(100)

  let on_mouse_move =
    event.on("mousemove", {
      use touch_event <- decode.then(mouse_decoder())
      decode.success(TouchDown(touch_event))
    })
    |> event.prevent_default()
    |> event.throttle(100)

  let trails =
    board.trails
    |> dict.to_list
    |> list.flat_map(fn(entry) {
      let #(id, trail) = entry
      draw_trail(id, trail, colour_of(board, id))
    })
  let heads =
    board.heads
    |> dict.values
    |> list.map(fn(head) { draw_head(head, colour_of(board, head.id)) })

  // The trails stay on the board at the end, under the result.
  let me = Some(model.player_id)
  let round = int.to_string(board.match.round)
  let name = fn(id) {
    dict.get(board.names, id) |> option.from_result |> option.unwrap("Someone")
  }
  let next_round = "Next round in a moment"
  let overlay = case board.phase {
    Countdown(count) -> [
      #("countdown", draw_countdown(count)),
      #("banner", banner("Round " <> round, "Get ready", y: 22)),
    ]
    Playing -> []
    RoundOver(winner) if winner == me -> [
      #("banner", banner("You win round " <> round <> "!", next_round, y: 50)),
    ]
    RoundOver(Some(winner)) -> [
      #(
        "banner",
        banner(name(winner) <> " wins round " <> round, next_round, y: 50),
      ),
    ]
    RoundOver(None) -> [
      #("banner", banner("Nobody wins round " <> round, next_round, y: 50)),
    ]
    MatchOver(winner) if winner == me -> [
      #("banner", banner("You win the match!", back_to_room, y: 50)),
    ]
    MatchOver(Some(winner)) -> [
      #(
        "banner",
        banner(name(winner) <> " wins the match", back_to_room, y: 50),
      ),
    ]
    MatchOver(None) -> [#("banner", banner("Game over", back_to_room, y: 50))]
  }

  let size = int.to_string(board.size)
  let svg_attributes = [
    attribute.id("game-svg"),
    attribute.attribute("viewBox", "0 0 " <> size <> " " <> size),
    // Ensure the SVG can receive focus for keyboard controls
    attribute.tabindex(0),
    attribute.autofocus(True),
    attribute.attribute("width", "100%"),
    attribute.attribute("height", "100%"),
    attribute.style("outline", "none!important"),
    server_component.include(on_key_down, ["key"]),
    server_component.include(on_key_up, ["key"]),
    server_component.include(on_mouse_move, [
      "offsetX",
      "offsetY",
      "buttons",
      "currentTarget.attributes.data-height-vp.value",
      "currentTarget.attributes.data-width-vp.value",
    ]),
    server_component.include(on_touch_move, [
      "targetTouches.0.clientX",
      "targetTouches.0.clientY",
      "currentTarget.attributes.data-left-vp.value",
      "currentTarget.attributes.data-top-vp.value",
      "currentTarget.attributes.data-width-vp.value",
      "currentTarget.attributes.data-height-vp.value",
    ]),
  ]

  element.fragment([
    keyed.namespaced(
      "http://www.w3.org/2000/svg",
      "svg",
      svg_attributes,
      list.flatten([colour.svg_defs(), trails, heads, overlay]),
    ),
    html.script(
      [],
      "
(function () {
  const el = document.querySelector('lustre-server-component').shadowRoot.querySelector('lustre-server-component').shadowRoot.querySelector('#game-svg');
  if (!el) return;

  function update() {
    const r = el.getBoundingClientRect();
    // viewport coords
    el.setAttribute('data-left-vp', String(r.left));
    el.setAttribute('data-top-vp',  String(r.top));
    el.setAttribute('data-width-vp',  String(r.width));
    el.setAttribute('data-height-vp',  String(r.height));
  }

  // Run once when DOM is ready
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', update, { once: true });
  } else {
    update();
  }

  // Keep fresh on scroll/resize
  window.addEventListener('scroll',  update, { passive: true });
  window.addEventListener('resize',  update);

  // If the SVGs size/position can change due to content, observe it
  if ('ResizeObserver' in window) {
    new ResizeObserver(update).observe(el);
  }

  // If transforms/layout change a lot, a rAF tick can keep it precise:
  // let rafId;
  // function tick(){ update(); rafId = requestAnimationFrame(tick); }
  // tick();
})();",
    ),
  ])
}

fn colour_of(board: Board, id: String) -> Colour {
  case dict.get(board.colours, id) {
    Ok(colour) -> colour
    Error(_) -> colour.Red
  }
}

/// One polyline per chunk. Finished chunks never change, so they're memoised:
/// only the newest chunk of each trail is redrawn and sent each frame.
fn draw_trail(
  id: String,
  trail: Trail,
  colour: Colour,
) -> List(#(String, Element(GameMsg))) {
  trail.chunks(trail)
  |> list.map(fn(chunk) {
    let key =
      "trail-"
      <> id
      <> "-"
      <> int.to_string(chunk.segment)
      <> "-"
      <> int.to_string(chunk.index)
    let polyline = case chunk == trail.current {
      True -> player.tail_polyline(chunk.points, colour)
      False ->
        element.memo([element.ref(chunk)], fn() {
          player.tail_polyline(chunk.points, colour)
        })
    }
    #(key, polyline)
  })
}

/// A triangle "head" at the head's position, facing its angle.
fn draw_head(head: Head, colour: Colour) -> #(String, Element(GameMsg)) {
  let angle = head.angle
  let tip_x = head.x +. maths.cos(angle) *. head_size
  let tip_y = head.y +. maths.sin(angle) *. head_size
  let left_angle = angle +. maths.pi() *. 2.0 /. 3.0
  let left_x = head.x +. maths.cos(left_angle) *. { head_size /. 1.5 }
  let left_y = head.y +. maths.sin(left_angle) *. { head_size /. 1.5 }
  let right_angle = angle -. maths.pi() *. 2.0 /. 3.0
  let right_x = head.x +. maths.cos(right_angle) *. { head_size /. 1.5 }
  let right_y = head.y +. maths.sin(right_angle) *. { head_size /. 1.5 }
  #(
    "head-" <> head.id,
    player.to_svg_head(colour, tip_x, tip_y, left_x, left_y, right_x, right_y),
  )
}

const back_to_room = "Back to the room shortly"

/// A band across the board, `y` percent of the way down, with a title and a
/// smaller line under it. It sits over the trails, so it has a solid
/// background to stay readable.
fn banner(title: String, subtitle: String, y y: Int) -> Element(GameMsg) {
  let at = fn(offset) { int.to_string(y + offset) <> "%" }
  svg.g([attribute.class("banner")], [
    svg.rect([
      attribute.class("banner-band"),
      attribute.attribute("x", "0"),
      attribute.attribute("y", at(-8)),
      attribute.attribute("width", "100%"),
      attribute.attribute("height", "16%"),
    ]),
    svg.text(
      [
        attribute.class("banner-title"),
        attribute.attribute("x", "50%"),
        attribute.attribute("y", at(-2)),
        attribute.attribute("text-anchor", "middle"),
        attribute.attribute("dominant-baseline", "middle"),
      ],
      title,
    ),
    svg.text(
      [
        attribute.class("banner-subtitle"),
        attribute.attribute("x", "50%"),
        attribute.attribute("y", at(4)),
        attribute.attribute("text-anchor", "middle"),
        attribute.attribute("dominant-baseline", "middle"),
      ],
      subtitle,
    ),
  ])
}

/// The big number counting down to the start of a round.
fn draw_countdown(count: Int) -> Element(GameMsg) {
  svg.text(
    [
      attribute.class("countdown"),
      attribute.attribute("x", "50%"),
      attribute.attribute("y", "55%"),
      attribute.attribute("text-anchor", "middle"),
      attribute.attribute("dominant-baseline", "middle"),
    ],
    int.to_string(count),
  )
}
