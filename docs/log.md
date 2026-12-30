# The log

`Logs/<start of the server>_DriverTakeOnMe.txt` in the server's data folder, one line per measurement. By default there is one every
2 minutes after joining, and every 15 minutes after five in a row without a difference, until there is one again:

```
[29-12-26 22:06:14.416] "name" minutes=1 clock=-4 uncorrected=-609 rtt=16 samples=3 fps=59 os=linux seat=driver correction=on.
```

| Entry | |
| --- | --- |
| `minutes` | since the player's game started measuring, right after joining |
| `clock` | the difference to the server's clock in ms; positive: the player's clock is ahead |
| `uncorrected` | what the difference would be without this mod's corrections since joining |
| `rtt` | the shortest round trip in ms; `clock` is right within half of it |
| `samples` | how many of the 3 requests were answered |
| `fps` | the client's average frame rate |
| `os` | `windows`, `linux` or `macos` |
| `seat` | `driver`, `passenger` or `none` |
| `correction` | the sandbox option |

A `?` stands for a value that is missing or not valid. The full stop at the end comes from the game.

## Reading it
Look at `uncorrected`:
- Off from the first line on: the game set a wrong clock when joining.
- Grows steadily: the computer's clock drifts.
- Changes suddenly: something moved the clock.
