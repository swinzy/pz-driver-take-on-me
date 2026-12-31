# The log

`Logs/<start of the server>_DriverTakeOnMe.txt` in the server's data folder. It is written only while the
sandbox option "Write a log" is on, which is off by default. An admin can switch it in the running game: rides are logged at once,
and the first measurement comes after a few seconds. There are four kinds of lines. All of them only
record: the mod never moves a player or a vehicle.

A `?` stands for a value that is missing or not valid. The full stop at the end comes from the game.

## Clocks
One line per measurement. By default there is one every 2 minutes after joining, and every 15 minutes after five in a row without a
difference, until there is one again:

```
[29-12-26 22:06:14.416] "name" minutes=95 clock=-4 uncorrected=-141 rtt=16 samples=3 drift=-89 fps=59 os=linux seat=driver correction=on.
```

| Entry | |
| --- | --- |
| `minutes` | since the player's game started measuring, right after joining |
| `clock` | the difference to the server's clock in ms; positive: the player's clock is ahead |
| `uncorrected` | what the difference would be without this mod's corrections since joining |
| `rtt` | the shortest round trip in ms; `clock` is right within half of it |
| `samples` | how many of the 3 requests were answered |
| `drift` | how fast the clock drifts, in ms per hour; known after about 20 minutes |
| `fps` | the client's average frame rate |
| `os` | `windows`, `linux` or `macos` |
| `seat` | `driver`, `passenger` or `none` |
| `correction` | the sandbox option |

Look at `uncorrected`:
- Off from the first line on: the game set a wrong clock when joining.
- Grows steadily: the computer's clock drifts.
- Changes suddenly: something moved the clock.

## Rides
One line for everybody in a vehicle, when they get out or the driver changes. Rides of less than 5 tiles are left out. Each second
the server tells the player's game where the vehicle is, and the game compares that with where it shows it:

```
[31-12-26 12:51:56.149] ride player="name" driver="other" seconds=26 tiles=35 seenTiles=0 stuck=25 gap=35 behind=26037 exit=36 clock=597 driverClock=3.
```

| Entry | |
| --- | --- |
| `tiles` | how far the vehicle drove on the server |
| `seenTiles` | how far it drove in the player's game |
| `stuck` | how many seconds it stood still for the player and not on the server, or the other way round, at least 2 at a time |
| `gap` | the largest distance between the two places, in tiles |
| `behind` | the largest gap in ms of driving; some hundred are normal, because the game shows vehicles 500 ms late |
| `exit` | the distance between player and vehicle on the server just after getting out |
| `clock`, `driverClock` | the last measured clocks of the player and of the driver |

If it is the driver whose line says `stuck`, the server ignored the driver's positions, and nobody else saw the vehicle move.

`stuck player=...` is written at once when a ride is stuck for 2 seconds, once per ride.

## The anti-cheat's rules
A stuck vehicle can end in a kick: whoever gets out seems to jump. Mods cannot ask the game's anti-cheat, so this mod works out two
of its rules by itself, whether the anti-cheat is on or not:

```
[31-12-26 12:51:56.116] rule=speed player="name" value=32 limit=20 clock=597.
```

- `speed`: more than 20 tiles per second on foot, or more than the server option `SpeedLimit` in a vehicle, worked out once a
  second. As in the game, not in the first 15 seconds and not for roles that may teleport.
- `enter`: getting into a vehicle more than 7 tiles away.

This only comes close to the anti-cheat. The game checks each packet before it is used, and this mod sees where the players are
afterwards:
- The values differ a little, and one jump is several alarms for the game.
- If the server ignores a driver, the game's alarm can name the passenger, and the line here the driver.
- With the anti-cheat on, a refused attempt to get in never happens on the server, so there is no `enter` line for it.

In tests with wrong clocks every ride that raised an alarm in the game also had a `stuck` line.
