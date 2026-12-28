# Portal and Haven

**Work in your terminal sessions from any device, as if you sit at your Mac.**

- **Haven** is a menu bar app for the Mac where your projects are. It keeps each session alive.
- **Portal** is the terminal app for iPhone, iPad and Mac. It shows the sessions of a Haven and opens
  them as the real terminal.

Portal and Haven are made for people who run many sessions of a coding agent, such as Claude Code.
A session is a real terminal session. So each terminal program works in it, and a plain shell too.

Free and open source, under the MIT license.

## Status

This project is in early development, and it works. Haven and Portal for the Mac are under
[Releases](https://github.com/PortalAndHaven/portal-and-haven/releases). Portal for the iPhone and the
iPad isn't in the App Store yet, so you build it yourself.

## What the session keeper does

Each session has a **session keeper**, one small process. It holds the terminal, remembers the screen
and lets windows connect and leave.

- A session continues when you close its window or quit the terminal app.
- A new window shows the same screen, with the scrollback. You scroll with the normal scroll of your terminal.
- More than one window can show the same session at the same time.
- The bytes of the program go to your terminal without a change. So colors, links, the mouse and the
  kitty keyboard protocol (Shift+Enter) work as in a direct start.
- It does not use tmux.

## Build

You need a Mac with macOS 27 and Xcode 27. The first build also needs Zig 0.17, for the terminal
engine of Ghostty.

```sh
brew install zig
Config/ghostty-vt.sh
swift build --package-path HavenKit -c release
```

The two programs are then in `HavenKit/.build/release`: `haven` and `haven-keeper`. Keep them in the
same folder.

A build from the source is a dev build. Its sessions are in `~/.haven-dev`. So it stays away from
the sessions of an installed Haven, which are in `~/.haven`.

### The apps

```sh
xcodebuild -project PortalAndHaven.xcodeproj -scheme Haven -configuration Debug build
xcodebuild -project PortalAndHaven.xcodeproj -scheme Portal -configuration Debug build
```

A Debug build gives the apps Haven Dev and Portal Dev. They have their own background program and
their own folders, so they can be on the same Mac as the installed Haven and Portal.

To sign the apps with your own developer team, copy `Config/Signing.local.xcconfig.example` to
`Config/Signing.local.xcconfig` and put your team id in it. Git ignores that file.

`Config/release-builds.sh <folder>` builds the release apps into that folder: Haven and Portal for
the Mac with a Developer ID signature, and Portal for the iPhone for the registered devices of your
team. These apps use the Production environment of iCloud. So the schema of the iCloud container
must be in Production before Haven can send a notification.

`Config/release.sh <version>` makes a release from those builds and publishes it on GitHub: one
disk image for each Mac app, with the check of Apple, and the update lists that the apps read.
`Config/release.sh <version> --test` makes the same files and publishes nothing. The top of the
script lists what your Mac needs. A build of your own needs its own update key: see
`UPDATE_PUBLIC_KEY` in `Config/Signing.xcconfig`.

Portal for the iPhone has its own scheme. This command builds it for the simulator:

```sh
xcodebuild -project PortalAndHaven.xcodeproj -scheme PortalPhone -configuration Debug -destination 'generic/platform=iOS Simulator' build
```

## Use

To use the `haven` command of the Haven app, turn on "Use the haven command in your terminal" in
Haven's settings, under Advanced.

```sh
haven start                 # start your shell in a new session
haven start claude          # start Claude Code in a new session
haven start --name ticket-12 -- claude --continue

haven list                  # show the sessions that run, with project and memory
haven attach ticket-12      # open a session in this window
haven detach ticket-12      # close each window of a session
haven end ticket-12         # stop the program and end the session
```

Press `Ctrl+\` to leave a session. The session continues.

When Haven runs, a session can also start in a project, and a script can follow it:

```sh
haven start --detached --project Shop --name fix --prompt "Fix the failing tests"
haven wait fix              # wait until it is done or needs you
haven read fix              # print the last lines
haven send fix "Also run the linter"
```

`haven --help` shows each command. `haven mcp` is an MCP server with the same actions, for an AI tool.
Haven's settings connect it to Claude Code, under AI tools.

## How it works

[docs/keeper-design.md](docs/keeper-design.md) describes the design of the session keeper.
[docs/haven-design.md](docs/haven-design.md) describes the design of Haven for phase 1.
[docs/connection-design.md](docs/connection-design.md) describes the encrypted connection between
a device and Haven for phase 2.

## Tests

```sh
swift test --package-path HavenKit
```

The tests start real sessions with a shell. A second group of tests starts the real Claude Code and
compares what two windows show. That group only runs when you ask for it. See
`HavenKit/Tests/HavenKeeperTests/ClaudeCodeTests.swift`.

## Safety

- A keeper is only reachable on the same Mac, through Haven. macOS checks that each program that connects
  is Haven, Portal or the `haven` command. The keeper does not listen on the network.
- A different device reaches a session only through Haven, over an encrypted connection. You confirm
  each new device on the Mac.
- The keeper starts the unchanged program. It does not read, store or pass on a login of an AI tool.
- The log of a keeper holds events only, and never a byte from the session.

## Thanks

- [Ghostty](https://github.com/ghostty-org/ghostty). The keeper uses libghostty-vt to remember the screen.
- [zmx](https://github.com/neurosnap/zmx). It showed that a session can stay alive without a second
  terminal in between. Its design was our main reference.

## License

MIT. See [LICENSE](LICENSE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
