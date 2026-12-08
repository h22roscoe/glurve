import app/app_socket
import envoy
import game/game_socket
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request
import gleam/http/response
import gleam/list
import gleam/option
import gleam/otp/actor.{type Started}
import gleam/result
import gleam/uri
import glubsub.{type Topic}
import lobby/lobby.{type LobbyMsg}
import lobby/lobby_manager.{type LobbyManagerMsg}
import mist
import router
import shared_messages.{type AppSharedMsg}
import wisp
import wisp/wisp_mist

// MAIN ------------------------------------------------------------------------

pub fn main() {
  wisp.configure_logger()

  let assert Ok(topic) = glubsub.new_topic()
  let lobby_manager = lobby_manager.start(topic)

  let secret_key_base =
    envoy.get("SECRET_KEY_BASE")
    |> result.lazy_unwrap(fn() { wisp.random_string(64) })

  let wisp_handler =
    router.handle_request
    |> wisp_mist.handler(secret_key_base)

  let overall_handler = fn(req: request.Request(mist.Connection)) -> response.Response(
    mist.ResponseData,
  ) {
    case request.path_segments(req) {
      ["ws"] -> serve_app_ws(req, topic, lobby_manager)
      ["ws", lobby_id] -> {
        let lobby_id = uri.percent_decode(lobby_id) |> result.unwrap(lobby_id)
        serve_game_ws(req, lobby_id, lobby_manager)
      }
      _ -> wisp_handler(req)
    }
  }

  let assert Ok(_) =
    overall_handler
    |> mist.new
    |> mist.bind("0.0.0.0")
    |> mist.port(1234)
    |> mist.start

  process.sleep_forever()
}

// WEBSOCKET -------------------------------------------------------------------

fn user_id(req: request.Request(mist.Connection)) -> Result(String, Nil) {
  request.get_cookies(req)
  |> list.key_find("glurve_user_id")
}

/// Continues with the value, or responds with the given status code.
fn require(
  result: Result(a, e),
  or status: Int,
  then next: fn(a) -> response.Response(mist.ResponseData),
) -> response.Response(mist.ResponseData) {
  case result {
    Ok(value) -> next(value)
    Error(_) ->
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.new()))
  }
}

fn serve_app_ws(
  req: request.Request(mist.Connection),
  topic: Topic(AppSharedMsg(LobbyMsg)),
  lobby_manager: Started(Subject(LobbyManagerMsg)),
) -> response.Response(mist.ResponseData) {
  // The cookie is set when the page loads, so a client without one did not
  // come from the page.
  use user_id <- require(user_id(req), or: 401)

  mist.websocket(
    request: req,
    on_init: app_socket.init(_, user_id, topic, lobby_manager),
    handler: app_socket.loop_socket,
    on_close: app_socket.close_socket,
  )
}

fn serve_game_ws(
  req: request.Request(mist.Connection),
  lobby_id: String,
  lobby_manager: Started(Subject(LobbyManagerMsg)),
) -> response.Response(mist.ResponseData) {
  // The cookie is set when the page loads, so a client without one did not
  // come from the page.
  use user_id <- require(user_id(req), or: 401)
  use l <- require(
    lobby_manager.get_lobby(lobby_manager.data, lobby_id),
    or: 404,
  )
  use game <- require(
    lobby.get_lobby_info(l.data).game |> option.to_result(Nil),
    or: 404,
  )

  mist.websocket(
    request: req,
    on_init: game_socket.init(_, user_id, game),
    handler: game_socket.loop_socket,
    on_close: game_socket.close_socket,
  )
}
