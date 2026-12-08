import gleam/erlang/application
import gleam/http
import gleam/option.{None}
import gluid
import lustre/attribute
import lustre/element
import lustre/element/html.{html}
import lustre/server_component
import wisp.{type Request, type Response}

pub fn handle_request(request: Request) -> Response {
  use req <- middleware(request)

  // Serve static files from the public directory.
  let assert Ok(priv_dir) = application.priv_directory("glurve")
  use <- wisp.serve_static(req, under: "/static", from: priv_dir <> "/static")

  case wisp.path_segments(req) {
    [] -> serve_html(req)
    ["lustre", "runtime.mjs"] -> serve_runtime(req)
    _ -> wisp.not_found()
  }
}

fn middleware(
  req: Request,
  handle_request: fn(Request) -> Response,
) -> Response {
  // Permit browsers to simulate methods other than GET and POST using the
  // `_method` query parameter.
  let req = wisp.method_override(req)

  // Log information about the request and response.
  use <- wisp.log_request(req)

  // Return a default 500 response if the request handler crashes.
  use <- wisp.rescue_crashes

  // Rewrite HEAD requests to GET requests and return an empty body.
  use req <- wisp.handle_head(req)

  // Known-header based CSRF protection for non-HEAD/GET requests
  // use req <- wisp.csrf_known_header_protection(req)

  // Handle the request!
  handle_request(req)
}

fn glurve_user_id() -> String {
  gluid.guidv4()
}

// HTML ------------------------------------------------------------------------

const site_url = "https://glurve-fever.fly.dev/"

const repo_url = "https://github.com/h22roscoe/glurve"

const description =
  "Steer your curve, leave a trail and outlast everyone. A multiplayer game in your browser, written in Gleam."

fn meta_property(property: String, content: String) -> element.Element(a) {
  html.meta([
    attribute.attribute("property", property),
    attribute.content(content),
  ])
}

fn serve_html(req: Request) -> Response {
  let html =
    html([attribute.lang("en")], [
      html.head([], [
        html.meta([attribute.charset("utf-8")]),
        html.meta([
          attribute.name("viewport"),
          attribute.content("width=device-width, initial-scale=1"),
        ]),
        html.title([], "Glurve Fever"),
        html.meta([
          attribute.name("description"),
          attribute.content(description),
        ]),
        html.meta([attribute.name("theme-color"), attribute.content("#ffaff3")]),
        html.link([
          attribute.rel("icon"),
          attribute.type_("image/svg+xml"),
          attribute.href("/static/favicon.svg"),
        ]),
        // How links to the game look when shared.
        meta_property("og:type", "website"),
        meta_property("og:title", "Glurve Fever"),
        meta_property("og:description", description),
        meta_property("og:url", site_url),
        meta_property("og:image", site_url <> "static/og.png"),
        meta_property("og:image:width", "1200"),
        meta_property("og:image:height", "630"),
        html.meta([
          attribute.name("twitter:card"),
          attribute.content("summary_large_image"),
        ]),
        html.link([
          attribute.rel("preload"),
          attribute.href("/static/fonts/Lexend.woff2"),
          attribute.attribute("as", "font"),
          attribute.type_("font/woff2"),
          attribute.attribute("crossorigin", ""),
        ]),
        html.script(
          [attribute.type_("module"), attribute.src("/lustre/runtime.mjs")],
          "",
        ),
        html.link([
          attribute.rel("stylesheet"),
          attribute.href("/static/app.css"),
        ]),
      ]),
      html.body([], [
        html.nav([attribute.class("page-nav")], [
          html.div([attribute.class("container")], [
            html.a([attribute.class("nav-brand"), attribute.href("/")], [
              html.img([
                attribute.src("/static/favicon.svg"),
                attribute.alt(""),
              ]),
              html.text("Glurve Fever"),
            ]),
            html.div([attribute.class("nav-links")], [
              html.a([attribute.href(repo_url)], [html.text("GitHub")]),
              html.button(
                [
                  attribute.data("theme-toggle", "light"),
                  attribute.class("darkmode-toggle"),
                ],
                [
                  html.script([attribute.src("/static/theme-switcher.js")], ""),
                  html.img([
                    attribute.src("/static/mode-switch-dark.svg"),
                    attribute.alt("Dark mode switch icon"),
                    attribute.class("toggle-icon toggle-dark"),
                  ]),
                  html.img([
                    attribute.src("/static/mode-switch-light.svg"),
                    attribute.alt("Light mode switch icon"),
                    attribute.class("toggle-icon toggle-light"),
                  ]),
                ],
              ),
            ]),
          ]),
        ]),
        html.main([attribute.class("app")], [
          server_component.element([server_component.route("/ws")], []),
        ]),
        html.footer([attribute.class("page-footer")], [
          html.div([attribute.class("container")], [
            html.span([], [
              html.text("A multiplayer curve game, written in "),
              html.a([attribute.href("https://gleam.run")], [html.text("Gleam")]),
              html.text(" with "),
              html.a([attribute.href("https://hexdocs.pm/lustre")], [
                html.text("Lustre"),
              ]),
              html.text("."),
            ]),
            html.a([attribute.href(repo_url)], [html.text("Source on GitHub")]),
          ]),
        ]),
      ]),
    ])
    |> element.to_document_string

  case wisp.get_cookie(req, "glurve_user_id", wisp.PlainText) {
    Ok(_) -> {
      wisp.html_response(html, 200)
    }
    Error(_) -> {
      wisp.html_response(html, 200)
      |> wisp.set_cookie(
        req,
        "glurve_user_id",
        glurve_user_id(),
        wisp.PlainText,
        // 30 days
        60 * 60 * 24 * 30,
      )
    }
  }
}

// JAVASCRIPT ------------------------------------------------------------------

fn serve_runtime(req: Request) -> Response {
  use <- wisp.require_method(req, http.Get)

  let assert Ok(file_path) = application.priv_directory("lustre")
  let file_path = file_path <> "/static/lustre-server-component.min.mjs"

  // Served inline: `wisp.file_download` would mark it as an attachment.
  wisp.ok()
  |> wisp.set_header("content-type", "application/javascript")
  |> wisp.set_body(wisp.File(path: file_path, offset: 0, limit: None))
}
