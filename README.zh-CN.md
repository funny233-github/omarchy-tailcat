# Tailcat QR —— Omarchy 插件

tailcat 每次开始监听时都会把地址打在 stderr 上。这个插件在地址出现的那一刻就把它
渲染成可扫描的二维码：直接在 Omarchy 桌面上浮出一张卡片，不用再复制地址、
手动敲 `qrencode`。命令和参数都可以自定义。

Go 原版 `tailcat` 和 Rust 版（`cargo install tailcat`）都适用——两者打印的是同一行。

```
# 🐈 Server listening with new address: tcomFwWCCcjS5nKNqAod034...
                                      └── 自动编码、自动显示
```

## 做了什么

- `bin/omarchy-tailcat` —— 可直接替换 `tailcat` 的包装脚本。参数原样透传，只监听
  **stderr** 找地址（stdout 保持纯净，`omarchy-tailcat > received.txt` 照样能收数据），
  每个新地址第一次出现时渲染一次。
- `bin/omarchy-tailcat-qr` —— 给一个地址就能显示二维码：默认通过
  `omarchy-shell shell summon` 浮出卡片，也可以在本终端里打印 UTF-8 二维码；不给地址
  就读剪贴板。
- `Panel.qml` —— 浮层本体：深色遮罩上逐模块用原生矩形画出二维码，下面是地址
  （点一下即复制），按 Esc 或点遮罩关闭。文案走插件自带的 `i18n/` 目录。
- `scripts/lint` — 带 import path 的 `qmllint`，见[静态检查](#静态检查)。

- `Widget.qml` + `QrGlyph.qml` —— 顶栏图标：用模块拼出的二维码小图标（不依赖字体
  glyph），有 tailcat 会话在监听时变成强调色。点它显示当前会话的码；没在运行时
  显示剪贴板里的地址。

shell 没在运行时（纯 TTY、shell 正在重启）会自动退回终端里的二维码，不会让你
看不到码。

## 依赖

| 包 | 用途 |
|---|---|
| Omarchy 4（`omarchy-shell`） | 承载浮层卡片 |
| `qrencode` | 编码；Omarchy 基础包已带 |
| `bash` | 两个脚本 |
| `wl-clipboard` | 卡片里的复制、以及 `omarchy-tailcat-qr` 默认读剪贴板；Omarchy 已带 |

## 安装

```bash
omarchy plugin add <本仓库地址> --enable
omarchy plugin enable local.tailcat --section right   # 放到顶栏右侧；不想要图标就跳过
```

手动安装（本地开发目录也适用）：

```bash
git clone <本仓库地址> ~/.config/omarchy/plugins/local.tailcat
chmod +x ~/.config/omarchy/plugins/local.tailcat/bin/*   # 手工拷贝的目录可能会丢执行位
omarchy-shell shell rescanPlugins
omarchy plugin enable local.tailcat --section right
```

然后让 `tailcat` 走这个包装脚本。推荐用 shell 函数，它不受 PATH 顺序影响——
写进 `~/.bashrc` 或 `~/.zshrc`：

```bash
tailcat() { "$HOME/.config/omarchy/plugins/local.tailcat/bin/omarchy-tailcat" "$@"; }
```

重开终端（或 `source` 一下），照旧敲 `tailcat` 即可。包装脚本在解析真正的
tailcat 时会跳过自己，所以不会递归。

另一种做法（仅当 `~/.local/bin` 在真正的 `tailcat` **之前**时才有效）：

```bash
ln -sfn ~/.config/omarchy/plugins/local.tailcat/bin/omarchy-tailcat ~/.local/bin/tailcat
```

### 不装插件先试一下

```bash
~/.config/omarchy/plugins/local.tailcat/bin/omarchy-tailcat --qr=ansi serve 8080
```

完全不需要 shell 插件，直接在终端里出码。

## 顶栏图标

图标本身就是那个「应用」：点开是一个弹窗，里面是参数输入框、**启动**按钮，以及
tailcat 打印地址后出现的二维码。

1. 点图标 → 弹窗打开，处于未启动状态。
2. 参数框默认是 `serve 22`，把这台机器的 sshd 通过隧道暴露出来；改成你要的，按
   **启动**。留空同样等于 `serve 22`——真想不带任何参数跑（普通接收端），改 `command`：
   `omarchy bar set local.tailcat command /完整路径/tailcat`。
3. tailcat 起来，状态从「启动中…」变成「监听中」，地址变成二维码显示在下面，
   地址本身可以点击复制。
4. **停止**结束会话。关掉弹窗不影响运行——图标保持强调色，悬浮显示地址。

参数框就是插件的 `args` 设置，会记住：

```bash
omarchy bar set local.tailcat args "serve 22"
omarchy bar get local.tailcat args
```

想换个完整命令而不是自带包装脚本，设 `command`（留空 = 运行
`bin/omarchy-tailcat --qr=off`，把二维码留在弹窗里而不是弹浮层）：

```bash
omarchy bar set local.tailcat command "/usr/local/bin/tailcat serve all"
```

在终端里启动的会话这里也能看到：包装脚本把地址写进
`~/.local/state/omarchy-tailcat/session`，图标亮起，弹窗把它渲染成二维码并标注
「监听中（来自终端）」。

图标和浮层是同一个插件的两个面，仍然由 `shell.json` 决定启用状态。如果你不想要
图标，把插件挂在别处即可，否则浮层也会跟着被禁用：

```json
{ "plugins": [ { "id": "local.tailcat" } ] }
```

挪位置用 `omarchy bar move local.tailcat --section left`，去掉图标用 `omarchy bar` 或
设置里的 Plugins 页面。

## 配置

`~/.config/omarchy-tailcat/config`（或 `$XDG_CONFIG_HOME/omarchy-tailcat/config`），
内容是普通的 shell 赋值语句，见 [`examples/config`](examples/config)。

```bash
TAILCAT_BIN=/usr/local/bin/tailcat   # 真正的二进制（默认：PATH 里的 tailcat）
TAILCAT_ARGS="serve 8080"            # 每次运行都附加的参数
TAILCAT_QR_MODE=overlay              # overlay | ansi | both | off
TAILCAT_ANSI_ARGS="--type UTF8 --margin 2"
```

`TAILCAT_ARGS` 按空白切分并排在最前面，所以命令行上写的参数在后面、优先级更高：

```bash
tailcat                  # 实际运行：tailcat serve 8080
tailcat serve all        # 实际运行：tailcat serve 8080 serve all（这种情况请先清空 TAILCAT_ARGS）
```

单次运行的开关：

```bash
tailcat --qr=ansi serve 8080     # 这一次只在终端出码
tailcat --no-qr                  # 纯透传，不出码
tailcat --exec /opt/tailcat/tc   # 换一个二进制
tailcat --qr-help                # 包装脚本自己的帮助
tailcat -- serve 8080            # 停止解析，后面全部交给 tailcat
```

## 单独出码 + 快捷键

```bash
omarchy-tailcat-qr                # 剪贴板里的地址出码
omarchy-tailcat-qr tc...          # 指定地址出码
omarchy-tailcat-qr --ansi tc...   # 终端出码，不经过 shell
```

在 `~/.config/hypr/bindings.lua` 里绑一个键：

```lua
o.bind("SUPER + SHIFT + Q", "Tailcat QR", "omarchy-tailcat-qr")
```

## 工作原理

1. 包装脚本只把 tailcat 的 stderr 接进一个读取循环，stdout 完全不动。
2. 每行 stderr 原样转发，然后用 `tc[0-9A-Za-z_-]{32,}` 匹配地址——匹配地址本身
   而不是前后文案，两种实现改了措辞也不影响。
3. 新地址交给 `omarchy-tailcat-qr`：先用 `qrencode --type ASCII` 出码，把每个
   `##`/`  ` 合并成一个 `0`/`1` 模块（含规范要求的静区），再用
   `omarchy-shell shell summon local.tailcat '{"address":…,"command":…}'` 唤出浮层。
4. 浮层用原生矩形逐模块绘制二维码——不落临时文件，也就没有图片缓存竞争；shell
   不可用时退回终端的 `qrencode --type UTF8`。

浮层只从 payload 里拿地址，不执行任何命令；`command` 字段仅用于显示是哪条命令
在监听。

## 通过 tailcat 登录这台机器

默认参数 `serve 22` 就是把本机 sshd 通过隧道暴露出来，所以弹窗里的地址就是 SSH
入口（先确认服务开着：`sudo systemctl enable --now sshd`）。按可信程度从高到低有
两种接法：

| 服务端 | 客户端 | 谁在把关 |
|---|---|---|
| `serve --allow=nodekey:… 22` | `tailcat ssh tcADDRESS` | OpenSSH 自己的认证（密钥、`AllowUsers`、`sshd_config`），再加 tailcat 的 WireGuard 白名单 |
| `serve --allow=nodekey:… no-auth-ssh` | `tailcat ssh tcADDRESS` | 只有 tailcat 的 WireGuard 白名单：在白名单里的人直接拿到你的 shell，不需要密码或密钥 |

一次性准备：

```bash
sudo systemctl enable --now sshd          # 只有走系统 sshd 时才需要
tailcat genkey --client --key=client-default   # 在客户端跑，会打印 nodekey:…
```

可选：把客户端钉进白名单，这样即使二维码外泄，光有地址也连不上：

```bash
omarchy bar set local.tailcat args "serve --allow=nodekey:<客户端公钥> 22"
```

不保存服务端身份的话，地址每次启动都会变——所以要分享的是二维码，而不是地址。
客户端连：

```bash
tailcat ssh tcADDRESS                     # tailcat 调系统 ssh
# 如果端口对不上：
tailcat forward tcADDRESS 2222:22
ssh -p 2222 127.0.0.1
```

务必注意：

- **没有 `--allow` 时，地址本身就是凭证。** 谁看到地址谁就进得去，投屏、日志、
  截图都算。shell 服务一定要配白名单。
- `no-auth-ssh` 以你的用户身份运行，能访问整个文件系统，还自带 SFTP。既然 sshd
  已经按你的习惯配好了，优先用 `serve 22`。
- 即使有白名单，也建议 sshd 关掉密码登录（`PasswordAuthentication no`）：白名单决定
  「谁能连到这个端口」，sshd 决定「谁能登进来」，两层各管一段。
- 保存的身份在 `~/.config/tailcat/keys/` 里，按私钥对待。
- 不要把地址公开（DNS `TXT`、聊天记录之类）。它是纯 bearer 凭证，而且这软件还是
  实验性质。

## 排错

**弹窗里显示 `mise ERROR …`。** Omarchy 把 mise 的 command wrappers 放在 PATH
最前面，而 wrapper / shim 只有在 mise 能从配置里解析出该工具版本时才有用。包装脚本
已经会优先用真正的二进制，并在退到 shim 之前先问 `mise which tailcat` 要真实路径。
如果还是失败，直接指定二进制：

```bash
mise which tailcat                                    # 打印真实路径
omarchy bar set local.tailcat command "$(mise which tailcat) serve 20"
```

终端包装脚本用配置表达同一个意思：

```bash
echo 'TAILCAT_BIN='"$(mise which tailcat)" >> ~/.config/omarchy-tailcat/config
```

**点「启动」没反应。** 看 shell 日志：

```bash
journalctl -t omarchy-shell -f | grep -i tailcat
```

出现 `[tailcat] starting: …` 说明拉起进程没问题，紧跟的行就是 tailcat 退出时
说的最后一句话。

**顶栏没有图标。** `omarchy plugin enable local.tailcat --section right`；想换位置用
`omarchy bar move local.tailcat --section left`。

## 静态检查

插件 import 了 `qs.Commons` 和 `qs.Ui`，所以必须告诉 `qmllint` Omarchy shell 的模块
在哪里。不给这个路径，文件里**每一个**类型都会被报成缺失——连 QML 自带的 `Rectangle`、
`Text`、`Timer` 都一样，跟插件代码本身毫无关系：

```bash
scripts/lint
```

脚本会在临时目录里造出 `qs` 导入根，把它（以及装上时的 Quickshell 模块）传给
qmllint，目标是零 warning。Qt 5 自带一个同名 `qmllint`，两者不通用：它接受 Qt 6
不认识的 `-U`，也解析不了 `pragma ComponentBehavior`。脚本优先用
`/usr/lib/qt6/bin/qmllint`，版本不是 6 就拒绝，所以 `qmllint *.qml -U` 在这种系统上
就是错的工具。`OMARCHY_PATH` 未设置时会依次看 `~/.config/omarchy/shell`
和 `/usr/share/omarchy/shell`。

两处写法上的取舍：

- 每个文件顶部的 `pragma ComponentBehavior: Bound`：顶栏组件会在 `Repeater` 的
  delegate 里读外层组件的 id（`root.qrSize`），只有加了这个 pragma qmllint 才接受。
- 主题尺寸用 `Style.fontToken("caption", 10)`，而不是 `Style.font.caption`：shell 的
  分组对象声明成 `QtObject`，对它取成员静态检查不了；而它背后调用的 token 函数是
  有类型的，返回值完全一样。顶栏 facade 同理，走 `Model.barValue()`。

## 图标为什么会自己熄灭

顶栏图标靠会话文件（`$XDG_STATE_HOME/omarchy-tailcat/session`）判断"有没有人在听"，
文件里带着它最后一次被刷新的时间——tailcat 活着时包装脚本每 5 秒重写一次。图标只认
20 秒以内的写入，于是：

- 包装脚本被直接杀掉（SIGKILL、终端崩了、shell 重载）就不会再刷新，图标 20 秒内自己熄灭；
- 真的在监听的会话会一直刷新，只要还能连就一直亮。

包装脚本现在还接管了 SIGHUP/SIGQUIT：以前关掉终端会让进程结束却不删文件，图标就会
为一个已经不存在的会话亮着。

## 注意

- tailcat 地址就是通行凭证：知道地址就能连。二维码里正是这个字符串，投屏分享时
  留意一下。
- 终端兜底模式会先打印 tailcat 自己那行地址，二维码在下面，仍然方便复制。
- 插件 id 是 `local.tailcat`，脚本按这个名字唤浮层；fork 之后要么改名改全，要么
  保持不动。

## 许可

MIT，见 [LICENSE](LICENSE)。
