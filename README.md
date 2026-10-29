# Tailcat QR — an Omarchy plugin

Tailcat prints its address on stderr whenever it starts listening. This plugin
turns that address into a scannable QR code the moment it appears: a floating
card in the Omarchy shell instead of copying the address into `qrencode` by
hand. Command and arguments are configurable.

Works with the Go reference `tailcat` and with the Rust port (`cargo install
tailcat`); both print the same line.

```
# 🐈 Server listening with new address: tcomFwWCCcjS5nKNqAod034...
                                      └── encoded, drawn, done
```

## What it does

- `bin/omarchy-tailcat` — a drop-in `tailcat` wrapper. It passes every argument
  through untouched, watches **stderr** for the address (stdout stays a clean
  byte stream, so `omarchy-tailcat > received.txt` still receives data), and
  renders the address the first time each one shows up.
- `bin/omarchy-tailcat-qr` — shows a QR code for an address: the overlay card
  via `omarchy-shell shell summon`, or an UTF-8 code in the terminal. With no
  address it reads the clipboard.
- `Panel.qml` — the overlay: the code drawn module by module on a dark scrim,
  the address below it (click to copy), Esc or a click on the scrim to dismiss.
  Falls back to the shell catalog for its few strings (`i18n/en.json`,
  `i18n/zh-CN.json`).
- `Widget.qml` + `QrGlyph.qml` — the bar icon: a QR glyph drawn from modules (no
  font glyph needed) that turns accent-coloured while a tailcat session is
  listening. Click it to show the code for that session, or for the address on
  the clipboard when nothing is running.
- `scripts/lint` — `qmllint` with the Omarchy shell on its import path. See
  [Linting](#linting).

If the shell is not running (a bare TTY, a shell restart) the terminal code is
printed instead, so the wrapper never leaves you without the QR.

## Requirements

| Package | Why |
|---|---|
| Omarchy 4 (`omarchy-shell`) | hosts the overlay card |
| `qrencode` | encoding; already part of Omarchy (`omarchy install`/base packages) |
| `bash` | the wrappers |
| `wl-clipboard` | `--copy` from the card and the clipboard default of `omarchy-tailcat-qr`; part of Omarchy |

## Install

```bash
omarchy plugin add <this-repo-url> --enable
omarchy plugin enable local.tailcat --section right   # bar icon; skip it to go bar-less
```

Manual install (a development checkout, or a local directory):

```bash
git clone <this-repo-url> ~/.config/omarchy/plugins/local.tailcat
chmod +x ~/.config/omarchy/plugins/local.tailcat/bin/*   # a hand-copied checkout may lose this
omarchy-shell shell rescanPlugins
omarchy plugin enable local.tailcat --section right
```

That is the whole install: there is no unit file to copy. The lever creates a
transient `systemd --user` unit with `systemd-run` when it goes up and collects
it when it goes down, so nothing is enabled at login and nothing needs
`daemon-reload` after an update.

Then make `tailcat` run the wrapper. A shell function is the reliable way,
because it works regardless of where the real binary sits in `PATH` — add this
to `~/.bashrc` or `~/.zshrc`:

```bash
tailcat() { "$HOME/.config/omarchy/plugins/local.tailcat/bin/omarchy-tailcat" "$@"; }
```

Open a new terminal (or `source` the file) and run `tailcat` as usual. The
wrapper skips itself when it resolves the real binary, so there is no
recursion.

Alternative, if `~/.local/bin` comes **before** the real `tailcat` in `PATH`:

```bash
ln -sfn ~/.config/omarchy/plugins/local.tailcat/bin/omarchy-tailcat ~/.local/bin/tailcat
```

### Try it without installing a plugin

```bash
~/.config/omarchy/plugins/local.tailcat/bin/omarchy-tailcat --qr=ansi serve 8080
```

That prints a QR code in the terminal and needs no shell plugin at all.

## The bar icon

The icon is the whole app: click it and the popup holds an argument field, a
**Serve** switch, and the QR code once tailcat has printed its address.

1. Click the icon → the popup opens, down.
2. The field starts at `serve 22`, which serves this machine's sshd through the
   tunnel; change it to whatever you want. It is saved when you leave the field
   and read by the service the next time it starts.
3. Flip **Serve** on. The switch drives `systemctl --user start
   omarchy-tailcat`; the status line goes `Starting…` → `Listening`, and the
   address appears as a QR code with the address below it (click to copy).
4. Flip it off to stop the unit. Closing the popup changes nothing — the
   service runs until you stop it, and the icon stays accent-coloured while it
   does.

The switch shows what systemd reports (`systemctl --user is-active`), not what
this popup asked for, so a reload of the shell cannot leave it claiming a
session that is not there.

The argument field is the widget's `args` setting, so it is remembered:

```bash
omarchy bar set local.tailcat args "serve 22"
omarchy bar get local.tailcat args
```

What runs is the unit's business: the command line lives in `Widget.qml`
(`start()` builds the `systemd-run` argv), and the argument field above only
ever supplies tailcat's arguments.

The plugin is one plugin with two surfaces (bar app and overlay), and it is
enabled through `shell.json` like any other. If you would rather not have the
icon, keep the plugin enabled elsewhere, or the overlay loses its plugin too:

```json
{ "plugins": [ { "id": "local.tailcat" } ] }
```

Move the icon with `omarchy bar move local.tailcat --section left` and drop it
with `omarchy bar` or the Setup › Plugins screen.

## Configuration

`~/.config/omarchy-tailcat/config` (or `$XDG_CONFIG_HOME/omarchy-tailcat/config`),
plain shell assignments. See [`examples/config`](examples/config).

```bash
TAILCAT_BIN=/usr/local/bin/tailcat   # the real binary (default: tailcat from PATH)
TAILCAT_ARGS="serve 8080"            # arguments added to every run
TAILCAT_QR_MODE=overlay              # overlay | ansi | both | off
TAILCAT_ANSI_ARGS="--type UTF8 --margin 2"
```

`TAILCAT_ARGS` is split on whitespace and comes first, so flags typed on the
command line win:

```bash
tailcat                  # runs: tailcat serve 8080
tailcat serve all        # runs: tailcat serve 8080 serve all  (drop TAILCAT_ARGS for this)
```

Per-run overrides:

```bash
tailcat --qr=ansi serve 8080     # terminal code for this run
tailcat --no-qr                  # plain wrapper, no code
tailcat --exec /opt/tailcat/tc   # another binary
tailcat --qr-help                # wrapper usage
tailcat -- serve 8080            # stop parsing, everything goes to tailcat
```

## Standalone QR and a hotkey

```bash
omarchy-tailcat-qr                # code for the address on the clipboard
omarchy-tailcat-qr tc...          # code for an address
omarchy-tailcat-qr --ansi tc...   # terminal code, no shell involved
```

Bind it in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + SHIFT + Q", "Tailcat QR", "omarchy-tailcat-qr")
```

## How it works

1. The wrapper runs `tailcat` with only its stderr piped through a reader, so
   tailcat's data stream on stdout is never touched.
2. Each stderr line is echoed unchanged, then matched against
   `tc[0-9A-Za-z_-]{32,}` — the address shape shared by both implementations,
   matched on the address instead of the surrounding wording.
3. A new address is handed to `omarchy-tailcat-qr`, which (a) runs
   `qrencode --type ASCII`, collapses each `##`/`  ` pair into a `0`/`1` module
   matrix with the spec quiet zone, and (b) summons the overlay with
   `omarchy-shell shell summon local.tailcat '{"address":…,"command":…}'`.
4. The panel draws that matrix with native rectangles — no temporary images,
   no image cache to race — and falls back to `qrencode --type UTF8` in the
   terminal when the shell cannot show the card.

The overlay receives the address in its payload; it never runs a command, and
the `command` field is only displayed.

The bar app takes a shorter road: no overlay. `systemd-run --user` creates the
unit, `systemctl --user is-active` answers whether anything is listening, and
the address comes straight from tailcat's stderr, which the unit captures to
`$XDG_STATE_HOME/omarchy-tailcat/stderr.log` and truncates on every start.
Nothing between tailcat and the bar has to create a file or agree on a path.
Both sides use the same helper for the matrix, so the QR is identical however
you summoned it.

## Reaching this machine over SSH

The default `serve 22` forwards this machine's sshd through the tunnel, so the
address in the popup is an SSH entry point (enable the service first:
`sudo systemctl enable --now sshd`). Two ways to get a shell, in order of what
to trust:

| Server side | Client side | What guards the door |
|---|---|---|
| `serve --allow=nodekey:… 22` | `tailcat ssh tcADDRESS` | OpenSSH's own authentication (keys, `AllowUsers`, `sshd_config`), plus tailcat's WireGuard allowlist |
| `serve --allow=nodekey:… no-auth-ssh` | `tailcat ssh tcADDRESS` | tailcat's WireGuard allowlist only: anyone on it gets a shell as you, with no password or key |

Setup, once:

```bash
sudo systemctl enable --now sshd          # only for the system-sshd route
tailcat genkey --client --key=client-default   # on the client: prints nodekey:…
```

Optionally pin the client in the allowlist, which keeps the address from being
the only thing between a leaked QR and your machine:

```bash
omarchy bar set local.tailcat args "serve --allow=nodekey:<client-public-key> 22"
```

Without a saved server key the address changes on every restart, so the QR is
the thing you share, not the address. From the client:

```bash
tailcat ssh tcADDRESS                     # system ssh via tailcat
# or, if that port is not the one being served:
tailcat forward tcADDRESS 2222:22
ssh -p 2222 127.0.0.1
```

Keep in mind:

- **Without `--allow`, the address alone is the credential.** Anyone who reads
  it off a screen or a log gets in. Always pair a shell service with an
  allowlist.
- `no-auth-ssh` runs as your user with your whole filesystem, and ships SFTP
  with it. Prefer `serve 22` when sshd is already configured the way you like.
- Key-only sshd (`PasswordAuthentication no`) is still worth it: the allowlist
  decides who can reach the port, sshd still decides who gets in.
- The saved identity lives in `~/.config/tailcat/keys/`; keep it private.
- Do not publish the address (a DNS `TXT` record, a chat message). It is a
  bearer capability, and this software is experimental.

## Troubleshooting

**The popup says `mise ERROR …`.** Omarchy puts mise's command wrappers at the
front of `PATH`, and a wrapper or shim only resolves where mise can find the
tool's version in its configuration. The wrapper already prefers a real binary
over a mise wrapper and asks `mise which tailcat` for the real path before
falling back to the shim. If it still fails, point it at the binary directly:

```bash
mise which tailcat                                    # prints the real path
echo 'TAILCAT_BIN='"$(mise which tailcat)" >> ~/.config/omarchy-tailcat/config
systemctl --user restart omarchy-tailcat
```

The terminal wrapper takes the same answer through its config:

```bash
echo 'TAILCAT_BIN='"$(mise which tailcat)" >> ~/.config/omarchy-tailcat/config
```

**The lever flips back.** `systemd-run` refused to create the unit, or it died
at once:

```bash
systemctl --user status omarchy-tailcat
journalctl --user -u omarchy-tailcat -n 40
```

The popup also prints `systemd-run`'s own message under the QR area. If it says
the unit already exists, a previous run left it behind (killed while starting):
`systemctl --user reset-failed omarchy-tailcat`. For the
bar side of the story (what the switch asked for and what systemd answered):

```bash
journalctl -t omarchy-shell -f | grep -i tailcat
```

**No bar icon.** `omarchy plugin enable local.tailcat --section right`, then
`omarchy bar move local.tailcat --section left` to place it elsewhere.

## Linting

The plugin imports `qs.Commons` and `qs.Ui`, so `qmllint` has to be told where
the shell's modules live. Without that path every type in the file is reported
as missing — including QML's own `Rectangle`, `Text` and `Timer` — which says
nothing about this plugin:

```bash
scripts/lint
```

The script builds the `qs` import root in a temporary directory, points qmllint
at it (and at Quickshell's modules when they are installed), and expects no
warnings. If `OMARCHY_PATH` is unset it looks in `~/.config/omarchy/shell` and
`/usr/share/omarchy/shell`.

Qt 5 ships a `qmllint` of its own, and it is not interchangeable: it takes
flags Qt 6's rejects (`-U`) and cannot parse `pragma ComponentBehavior`. The
script prefers `/usr/lib/qt6/bin/qmllint` and refuses anything that does not
report version 6, so `qmllint *.qml -U` on such a system is the wrong tool.

Two idioms explain the way the QML is written:

- `pragma ComponentBehavior: Bound` at the top of each file. Bar widgets read
  the enclosing component's ids (`root.qrSize`) from inside `Repeater`
  delegates, which qmllint only accepts with that pragma.
- Theme metrics come from `Style.fontToken("caption", 10)` rather than
  `Style.font.caption`. The shell's group objects are typed `QtObject`, so
  member access on them cannot be checked at all; the token functions behind
  them are typed and return the same values. The bar facade gets the same
  treatment through `Model.barValue()`.

## Who owns the process

systemd does, through `systemctl --user`:

| Question | Answer lives in |
|---|---|
| Is anything listening? | `systemctl --user is-active omarchy-tailcat` |
| Which address? | `$XDG_STATE_HOME/omarchy-tailcat/stderr.log`, written by systemd |
| Why did it fail? | `journalctl --user -u omarchy-tailcat`, and the log above |

That split is deliberate. The unit is the only writer of "is it up", so the
icon and the lever cannot disagree with reality, and a shell reload — which
used to take the session down with it — no longer matters. Because the unit is
transient, `is-active` says `inactive` again as soon as it is stopped; nothing
lingers in `failed`.

```bash
systemctl --user status omarchy-tailcat     # what it is doing
journalctl --user -u omarchy-tailcat -f     # what it printed
```

## Notes

- A tailcat address is a bearer secret: knowing it is what grants access. The
  QR encodes exactly that string, so be mindful when sharing the screen.
- The terminal fallback prints tailcat's own address line above the code, so it
  remains copy-pasteable.
- `local.tailcat` is the plugin id; the scripts call it by that name, so keep
  it if you fork this.

## License

MIT. See [LICENSE](LICENSE).
