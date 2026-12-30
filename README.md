# [Bugfix] Driver, Take On Me

<p align="center">
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="README.uk.md">Українська</a>
</p>

<p align="center">
  <img src="preview.png" alt="Driver, Take On Me" width="240">
</p>

<p align="center">
  <a href="https://steamcommunity.com/sharedfiles/filedetails/?id=3866263836"><img src="https://img.shields.io/badge/Steam_Workshop-Subscribe-2a475e?style=for-the-badge" alt="Steam Workshop: Subscribe"></a>
</p>

## Cars driven by others no longer stand still or jump

A mod for Project Zomboid (Build 42.23.0) multiplayer. On some servers a few players see a car stand still and then jump, while
others see it drive normally. The cause can be a wrong clock in a player's game: this mod measures the clocks and corrects them.

## The problem
The positions of a vehicle carry a time stamp. Each game compares it with its own idea of the server's clock, which it sets
once, when joining. If that is wrong or drifts, the positions look too old: the vehicle stands still for that player, then
jumps, while others see it move.

Measured with two clients on one computer, so with almost no delay from the network:

| Clock | What the passenger sees |
| --- | --- |
| Passenger 300 ms ahead | moves |
| Passenger 400 ms ahead | stutters |
| Passenger 500 ms ahead or more | stands still |
| Passenger 600 ms behind | moves |
| Driver 600 ms behind | stands still |
| Driver 600 ms ahead | moves |
| Driver 1200 ms ahead | stands still, on the server too |

A slower connection uses up part of the margin.

## What the mod does
- Each client asks the server for its time and uses the answer with the shortest round trip. The results go to a log on the
  server, see [docs/log.md](docs/log.md).
- If two measurements in a row find a difference of more than 50 ms plus half the round trip, the client corrects its clock by
  100 ms per second. Below 200 ms it waits until no player it knows of is in a moving vehicle.

## Options
| Sandbox option | Default | |
| --- | --- | --- |
| Correct the clocks | on | Off: only measures and logs. |
| Measuring interval (seconds) | 120 | After joining, and while a clock is wrong. The first measurement comes 5 seconds after joining. |
| Interval for stable clocks (seconds) | 900 | After five measurements in a row without a difference. Never shorter than the interval above. |

## Good to know
- The server and every player need the mod.
- A clock that goes wrong after it was stable is found at the next measurement, so by default within 15 minutes.
- The game writes each request to the server's `cmd.txt`: 4 lines per player and measurement, so about 16 an hour for a stable
  clock. To leave them out, add `;-DriverTakeOnMe.*` to `ClientCommandFilter` in the server's settings.
- The correction uses `GameTime.setServerTimeShift`. The game keeps a flag from it until it is closed: its server clock then also
  runs outside of multiplayer. Joining a server still sets the clock as usual.
- It works around a bug of the game, which is still there.

## Tests
`tests/` has tests for [pz-dev](https://github.com/swinzy/pzdev-cli), each with a server and two clients: `pz-dev test tests/<name>.lua`.
The `proof_` tests show the game's bug without the mod.

## Licence
MIT, except for the pictures: see [LICENSE](LICENSE) and [LICENSE-ARTWORK.md](LICENSE-ARTWORK.md).

---

- [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3866263836)
- Workshop ID: `3866263836`
- Mod ID: `DriverTakeOnMe`
