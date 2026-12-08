![Glurve Fever: steer your curve, leave a trail and outlast everyone. A multiplayer game in your browser, written in Gleam.](docs/banner.png)

# glurve

A multiplayer take on [Curve Fever](https://en.wikipedia.org/wiki/Achtung,_die_Kurve!), written in [Gleam](https://gleam.run) with [Lustre](https://hexdocs.pm/lustre) server components. Make a room, send its name to friends, and steer your curve so you outlast everyone. You score a point each time someone else crashes, and the first to the target wins the match.

Play it at [glurve-fever.fly.dev](https://glurve-fever.fly.dev).

![A round in a two-player room: a countdown, pink and blue trails curling across the board until pink wins, then back to the room to see the scores before the next round](docs/demo.gif)

<p>
  <img src="docs/game-dark.png" width="49%" alt="A round in dark mode: pink and blue trails looping across the board, with the scores and controls beside it">
  <img src="docs/room.png" width="49%" alt="The room between rounds: the scores so far, a bar counting down to the next round, and the Ready button">
</p>

The game runs on the server: one process per round steps the simulation and sends each player's screen a small update every frame, so everyone sees the same board.

## Development

With Nix, `nix develop path:.` gives a shell with Gleam, Erlang/OTP 27, rebar3 and Node.

```sh
gleam dev   # Run the game with hot reloading
gleam run   # Run the game
gleam test  # Run the tests
```

### End-to-end tests

The Playwright test in `e2e/` starts the server, then has two players in Firefox create and join a room and play a game to the end.

```sh
cd e2e
npm install
npx playwright install firefox
npx playwright test
```

`docs/demo.gif` comes from a longer recorded game:

```sh
RECORD_VIDEO=1 DEMO=1 npx playwright test demo
# The host's view is saved as test-results/demo-host.webm; make a GIF with:
ffmpeg -ss 1.0 -t 11.6 -i test-results/demo-host.webm \
  -vf 'fps=12,scale=800:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4' \
  ../docs/demo.gif
```

## Deployment

It runs on [Fly.io](https://fly.io) as the `glurve-fever` app. The `Dockerfile` follows [Gleam's Fly guide](https://gleam.run/deployment/fly/): the official Gleam image builds an Erlang shipment, which runs on a slim Erlang image.

Pushes to `main` deploy automatically through the Deploy workflow (`.github/workflows/deploy.yml`). It runs the unit and e2e tests first, deploys only if the app itself changed, and then checks that the site is up. To deploy by hand, run the workflow from the Actions tab, or:

```sh
fly deploy --remote-only --ha=false
```

Lobbies and games are held in the server's memory, so the app must run on **exactly one machine**. That's what `--ha=false` is for: with two machines, players on different machines couldn't see each other's lobbies. A deploy restarts the server, which ends any games in progress, which is why changes to only docs or tests aren't deployed.

The workflow needs a `production` environment in the repository settings, limited to the `main` branch, holding a `FLY_API_TOKEN` secret. Create the token with `fly tokens create deploy -a glurve-fever`, which can only deploy this app.

To try the production image locally:

```sh
docker build -t glurve .
docker run --rm -p 1234:1234 glurve
```

## Known issues

- [ ] Closing the tab doesn't leave the room: the player stays listed, and if they're the host the room stays open. Players should leave when their connection closes, after a short grace period so that refreshing the page doesn't kick them out, and a room should close or get a new host when its host leaves.
- [ ] The room list asks every room for its details each time it's drawn, which won't scale to many rooms. Rooms could share their summaries when they change instead.
- [ ] The e2e CI job spends about 4 of its 5 minutes installing Firefox's system packages. Caching them would make pull request checks much quicker.

## Features needed
- [x] Join lobby when you create it
- [x] Add ability for game to communicate back to app when done, which closes the lobby and transitions players to lobby screen
- [x] Add style to game screen
- [x] Ability to unready yourself in a lobby
- [x] Add resizing game screen capability (based on num players mostly)
- [ ] Player should be able to change their name
- [x] Player should be able to choose their colour
- [x] Colour should translate to game colour
- [x] Player status should reset to not ready on refresh
- [x] Player status should be in game while in game
- [x] Deploy somewhere
- [ ] Colorful tail circles improved
- [x] Room search
- [ ] Host can kick players
- [ ] (Longer term) Regional rooms
- [ ] Join by code functionality
- [ ] Private rooms
- [x] Think of ways to add tests
- [x] More diverse start positions
- [ ] Highlighting of player during countdown
- [ ] Clean up of rooms that are >1 day old
- [x] (Longer term) Multiple rounds in a game
- [x] (Longer term) Points per round and scoreboard display
- [ ] (Longer term) Power ups in game
- [ ] (Longer term) Join as spectator