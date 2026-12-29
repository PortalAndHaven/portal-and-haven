# Build Portal and Haven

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

## The apps for the Mac

```sh
xcodebuild -project PortalAndHaven.xcodeproj -scheme Haven -configuration Debug build
xcodebuild -project PortalAndHaven.xcodeproj -scheme Portal -configuration Debug build
```

A Debug build gives the apps Haven Dev and Portal Dev. They have their own background program and
their own folders, so they can be on the same Mac as the installed Haven and Portal.

To sign the apps with your own developer team, copy `Config/Signing.local.xcconfig.example` to
`Config/Signing.local.xcconfig` and put your team id in it. Git ignores that file.

## Portal for the iPhone and the iPad

Portal for the iPhone and the iPad has its own scheme. This command builds it for the simulator:

```sh
xcodebuild -project PortalAndHaven.xcodeproj -scheme PortalPhone -configuration Debug -destination 'generic/platform=iOS Simulator' build
```

## A release

`Config/release-builds.sh <folder>` builds the release apps into that folder: Haven and Portal for
the Mac with a Developer ID signature, and Portal for the iPhone for the registered devices of your
team. These apps use the Production environment of iCloud. So the schema of the iCloud container
must be in Production before Haven can send a notification.

`Config/release.sh <version>` makes a release from those builds and publishes it on GitHub: one
disk image for each Mac app, with the check of Apple, and the update lists that the apps read.
`Config/release.sh <version> --test` makes the same files and publishes nothing. The top of the
script lists what your Mac needs. A build of your own needs its own update key: see
`UPDATE_PUBLIC_KEY` in `Config/Signing.xcconfig`.

As its last step, that script runs `Config/homebrew.sh <version>`, which gives the release to Homebrew.
`Config/homebrew.sh <version> --test` makes the same files and pushes nothing.

`Config/testflight.sh <version>` makes a build of Portal for the iPhone and the iPad for TestFlight,
and checks it. `Config/testflight.sh <version> --upload` also gives it to App Store Connect, with the
login of Xcode. App Store Connect needs a page for the app first.

When Portal or its notification extension starts to use a new function of the list of Apple ("required
reason API"), its `PrivacyInfo.xcprivacy` needs the reason. App Store Connect refuses a build without it.

## Tests

```sh
swift test --package-path HavenKit
```

The tests start real sessions with a shell. A second group of tests starts the real Claude Code and
compares what two windows show. That group only runs when you ask for it. See
`HavenKit/Tests/HavenKeeperTests/ClaudeCodeTests.swift`.
