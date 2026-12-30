# [Bugfix] Driver, Take On Me

<p align="center">
  <a href="README.md">English</a> ·
  <a href="README.uk.md">Українська</a>
</p>

<p align="center">
  <img src="preview.png" alt="Driver, Take On Me" width="240">
</p>

<p align="center">
  <a href="https://steamcommunity.com/sharedfiles/filedetails/?id=3866263836"><img src="https://img.shields.io/badge/Steam_%E5%88%9B%E6%84%8F%E5%B7%A5%E5%9D%8A-%E8%AE%A2%E9%98%85-2a475e?style=for-the-badge" alt="Steam 创意工坊: 订阅"></a>
</p>

## 别人开的车不再站住不动或乱跳

Project Zomboid（Build 42.23.0）多人游戏模组。在有些服务器上，个别玩家会看到车停住不动，然后突然跳走，而其他人看到车在正常行驶。原因可能是玩家游戏里的时钟不准：这个模组会测量并校正时钟。

## 问题
车辆的每个位置都带有时间戳。每个玩家的游戏会拿它和自己估计的服务器时钟比较，而这个时钟只在加入服务器时设定一次。如果它不准，或者慢慢漂移，收到的位置就会显得太旧：这个玩家看到车停住不动，然后跳走，其他人却看到车在动。

以下是在同一台电脑上用两个客户端测得的结果，几乎没有网络延迟：

| 时钟 | 乘客看到的 |
| --- | --- |
| 乘客快 300 毫秒 | 正常移动 |
| 乘客快 400 毫秒 | 卡顿 |
| 乘客快 500 毫秒或更多 | 停住不动 |
| 乘客慢 600 毫秒 | 正常移动 |
| 司机慢 600 毫秒 | 停住不动 |
| 司机快 600 毫秒 | 正常移动 |
| 司机快 1200 毫秒 | 停住不动，服务器上也一样 |

网络较慢时，能容忍的偏差更小。

## 模组做什么
- 每个客户端向服务器询问时间，采用往返最短的那次回答。结果写进服务器上的日志，见 [docs/log.md](docs/log.md)（英文）。
- 如果连续两次测量的偏差都超过 50 毫秒加往返时间的一半，客户端就以每秒 100 毫秒的速度校正时钟。偏差小于 200 毫秒时，会等到它所知道的玩家都不在行驶的车里再校正。

## 选项
| 沙盒选项 | 默认 | |
| --- | --- | --- |
| 校正时钟 | 开 | 关闭时只测量并记录。 |
| 测量间隔（秒） | 120 | 用于刚加入时和时钟不准时。加入 5 秒后进行第一次测量。 |
| 时钟稳定时的间隔（秒） | 900 | 连续五次测量都没有偏差后采用。不会短于上面的间隔。 |

## 须知
- 服务器和每个玩家都要安装。
- 时钟稳定后才出错的话，要到下一次测量才会发现，默认最多 15 分钟。
- 游戏会把每次请求写进服务器的 `cmd.txt`：每位玩家每次测量 4 行，时钟稳定时每小时约 16 行。不想记录的话，在服务器设置的 `ClientCommandFilter` 末尾加上 `;-DriverTakeOnMe.*`。
- 校正使用 `GameTime.setServerTimeShift`。游戏会因此保留一个标记，直到关闭游戏为止：它的服务器时钟在多人游戏之外也会走。加入服务器时仍会照常设定时钟。
- 这个模组只是绕过游戏本身的一个错误，该错误仍然存在。

## 测试
`tests/` 里是供 [pz-dev](https://github.com/swinzy/pzdev-cli) 使用的测试，每个测试有一台服务器和两个客户端：`pz-dev test tests/<name>.lua`。以 `proof_` 开头的测试不装模组，用来展示游戏的错误。

## 许可证
MIT，图片除外：见 [LICENSE](LICENSE) 和 [LICENSE-ARTWORK.md](LICENSE-ARTWORK.md)。

---

- [Steam 创意工坊](https://steamcommunity.com/sharedfiles/filedetails/?id=3866263836)
- 创意工坊 ID：`3866263836`
- 模组 ID：`DriverTakeOnMe`
