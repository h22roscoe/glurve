# glurve

## This is a Gleam implementation of [Curve Fever](https://en.wikipedia.org/wiki/Achtung,_die_Kurve!)

## Development

With Nix, `nix develop path:.` gives a shell with Gleam, Erlang/OTP 27 and rebar3.

```sh
gleam dev   # Run the game with hot reloading
gleam run   # Run the game
gleam test  # Run the tests
```

## Deployment

It runs on [Fly.io](https://fly.io) as the `glurve-fever` app. The `Dockerfile` follows [Gleam's Fly guide](https://gleam.run/deployment/fly/): the official Gleam image builds an Erlang shipment, which runs on a slim Erlang image.

```sh
fly deploy --ha=false
```

Lobbies and games are held in the server's memory, so the app must run on **exactly one machine**. That's what `--ha=false` is for: with two machines, players on different machines couldn't see each other's lobbies. A deploy restarts the server, which ends any games in progress.

To try the production image locally:

```sh
docker build -t glurve .
docker run --rm -p 1234:1234 glurve
```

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
- [ ] Room search
- [ ] Host can kick players
- [ ] (Longer term) Regional rooms
- [ ] Join by code functionality
- [ ] Private rooms
- [ ] Think of ways to add tests
- [ ] More diverse start positions
- [ ] Highlighting of player during countdown
- [ ] Clean up of rooms that are >1 day old
- [ ] (Longer term) Multiple rounds in a game
- [ ] (Longer term) Points per round and scoreboard display
- [ ] (Longer term) Power ups in game
- [ ] (Longer term) Join as spectator