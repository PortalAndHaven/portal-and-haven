<p align="center">
  <img src=".github/banner.png" width="820" alt="Portal and Haven. Your projects stay at home. You don't have to. Run Claude Code, Codex and other AI tools on your Mac at home. Work from any Mac, iPhone or iPad.">
</p>

<p align="center">
  <b>Your sessions run on one Mac. You open them on every device you own.</b><br>
  Made for Claude Code, Codex and other AI tools. Free and open source.
</p>

<p align="center">
  <a href="#download"><b>Download</b></a>
  ·
  <a href="#install">Install</a>
  ·
  <a href="#features">Features</a>
  ·
  <a href="#compare">Compare</a>
  ·
  <a href="#security">Security</a>
  ·
  <a href="https://github.com/PortalAndHaven/portal-and-haven/releases">What's new</a>
  ·
  <a href="#feedback">Feedback</a>
</p>

<br>

![The same Claude Code session in Portal on a Mac, an iPad and an iPhone](.github/every-device.png)

## How it works

- **Haven** goes on the Mac that does the work, such as a Mac mini or a MacBook. It keeps your sessions running.
- **Portal** goes on the device in front of you: the same Mac, another Mac, an iPhone or an iPad. It opens those sessions.

![Haven runs on a Mac mini at home and on a client's MacBook. Portal runs on an iPhone and an iPad. Your own MacBook has both apps. Every Portal reaches every Haven over an encrypted connection.](.github/how-it-fits.png)

## What you can do

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🏠 Travel light</h3>
      Your Mac mini at home does the work. You only bring a MacBook Air, an iPad or your phone.
    </td>
    <td width="50%" valign="top">
      <h3>💼 Leave the client's laptop at home</h3>
      Claude Code runs there, with their VPN and Bedrock. You work on your own MacBook.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>🔐 Lose a laptop, not your work</h3>
      Your projects were never on it. Remove it from Haven, and it can't connect anymore.
    </td>
    <td valign="top">
      <h3>💻 Start with one MacBook</h3>
      Put both apps on it. Close the window, and your session is still there on your iPhone.
    </td>
  </tr>
</table>

## iPhone and iPad

![A notification on an iPhone, a Markdown file in Portal on an iPad, and the menu to send a photo on an iPhone](.github/iphone-and-ipad.png)

- 🔔 **Get a notification** when Claude Code, Codex or another AI tool needs you or is done.
- 📄 **Read every file**, from code and Markdown to CSV, JSON and HTML pages.
- 📷 **Send photos and screenshots** to Claude Code on your Mac.

## Compare

You may know Claude Remote Control. Portal and Haven give you more:

| | Portal and Haven | Claude Remote Control |
| --- | :---: | :---: |
| The real terminal, with every key and command | ✅ | - |
| Amazon Bedrock, Google Cloud, Foundry and gateways | ✅ | - |
| Works with an API key | ✅ | - |
| Codex, Antigravity CLI, OpenCode, Grok Build and every other terminal program | ✅ | - |
| Goes on when you close the terminal window | ✅ | - |
| Directly from your Mac, with no server in between | ✅ | - |

## Download

<table>
  <tr>
    <td width="400" align="center">
      <br>
      <img src=".github/icon-haven.png" width="88" alt="The icon of Haven, a lighthouse"><br><br>
      <b>Haven for Mac</b><br>
      The Mac with your projects<br><br>
      <a href="https://github.com/PortalAndHaven/portal-and-haven/releases/latest/download/Haven.dmg"><img src=".github/button-download.png" width="180" alt="Download Haven for Mac"></a><br><br>
    </td>
    <td width="400" align="center">
      <br>
      <img src=".github/icon-portal.png" width="88" alt="The icon of Portal, a stone gate"><br><br>
      <b>Portal for Mac</b><br>
      The Mac you work on<br><br>
      <a href="https://github.com/PortalAndHaven/portal-and-haven/releases/latest/download/Portal.dmg"><img src=".github/button-download.png" width="180" alt="Download Portal for Mac"></a><br><br>
    </td>
    <td width="400" align="center">
      <br>
      <img src=".github/icon-portal.png" width="88" alt="The icon of Portal, a stone gate"><br><br>
      <b>Portal for iPhone and iPad</b><br>
      Not in the App Store yet<br><br>
      <a href="docs/build.md"><img src=".github/button-build.png" width="180" alt="Build Portal for iPhone and iPad yourself"></a><br><br>
    </td>
  </tr>
</table>

<p align="center">
  <sub>Early test version · Mac with Apple silicon · macOS 27, iOS 27 or iPadOS 27</sub>
</p>

### Or with Homebrew

<table>
  <tr>
    <td width="110" align="center"><img src=".github/icon-haven.png" width="56" alt="The icon of Haven, a lighthouse"></td>
    <td width="1090">
      <b>Haven</b>, for the Mac with your projects

```sh
brew install --cask portalandhaven/tap/haven-app
```

</td>
  </tr>
  <tr>
    <td align="center"><img src=".github/icon-portal.png" width="56" alt="The icon of Portal, a stone gate"></td>
    <td>
      <b>Portal</b>, for the Mac you work on

```sh
brew install --cask portalandhaven/tap/portal-app
```

</td>
  </tr>
</table>

<details>
<summary><b>Questions about Homebrew</b></summary>

<br>

- **Homebrew asks if it may trust the app.** Press `y`. Does it stop with "untrusted tap" instead? Then run
  `brew trust --cask portalandhaven/tap/haven-app` and try again. For Portal, use `portal-app`.
- **You have the apps already.** Then you don't need Homebrew, because they update themselves.
- **You want Homebrew to take over your app**, for example for a Brewfile. First turn on your terminal app in System
  Settings > Privacy & Security > App Management. Without it, macOS stops Homebrew with "Operation not
  permitted". Then run `brew install --cask --adopt portalandhaven/tap/haven-app`.

</details>

## Install

1. Open **Haven** on the Mac with your projects. The setup has five short steps.
2. Open **Portal** on the same Mac. It finds Haven by itself.
3. Do you want to add another device? Choose "Add a device" in Haven and scan the code.

<details>
<summary><b>Add a device, step by step</b></summary>

<br>

<img src=".github/add-a-device.png" width="300" align="right" alt="The window Add a device in Haven, with a QR code and a code of 6 digits">

1. Click Haven in the menu bar and choose "Add a device".
2. Open Portal on your other device and choose "Add a Haven".
3. Scan the QR code with your iPhone or iPad. On a Mac, type the 6-digit code.
4. Both devices now show a number of 8 digits. If the numbers are the same, confirm it in Haven.

You do this once for each device.

<br clear="right">

</details>

<details>
<summary><b>Uninstall</b></summary>

<br>

End your sessions first. Then do this on the Mac with Haven, in a terminal app other than Portal:

```sh
brew uninstall --cask haven-app portal-app
```

Did you install without Homebrew? Then do this:

1. In Haven's settings, turn off each tool under AI tools. Turn off "Use the haven command in your terminal"
   under Advanced.
2. Quit Haven and Portal, and move them from the Applications folder to the Trash.

Your projects stay where they are. Haven also keeps your templates and settings, in case you install it again.
`brew uninstall --zap` removes those too.

</details>

**Guides**

- [A Mac at home](docs/guides/mac-at-home.md)
- [Away from home, through a VPN](docs/guides/away-from-home.md)
- [A client's MacBook](docs/guides/client-macbook.md)
- [When a device can't connect](docs/guides/cannot-connect.md)

## Features

![A new session from a template, a search for a session, and the settings of the keys above the keyboard, on three iPhones](.github/many-sessions.png)

- **Templates** for the prompts you use every day.
- **Search** for a session by its name, or in its text on your Mac.
- **Your own keys** above the keyboard of your iPhone and iPad.
- **Projects and groups**, in your own order on every device.
- **Your Ghostty theme** on every device.
- **Always awake**, also when your MacBook is closed.
- **Sharing**, so a colleague can watch a session live.
- **An MCP server**, so your AI tool can start and read sessions for you.

<details>
<summary><b>The haven command, for your scripts</b></summary>

<br>

Turn on "Use the haven command in your terminal" in Haven's settings, under Advanced.

| Command | What it does |
| --- | --- |
| `haven start claude` | Starts Claude Code in a new session |
| `haven list` | Shows your sessions |
| `haven attach ticket-12` | Opens a session in this window |
| `haven wait ticket-12` | Waits until it's done or needs you |
| `haven read ticket-12` | Shows its last lines |

This script gives Claude Code some work, waits for it and then asks for more:

```sh
haven start --detached --project Shop --name fix --prompt "Fix the failing tests"
haven wait fix
haven read fix
haven send fix "Also run the linter"
```

`haven --help` shows every command.

</details>

## Security

- **Direct and encrypted.** Your sessions go from your Mac to your device, with no server in between and no account.
- **Never from the internet.** Your devices reach Haven over your own network or through your VPN.
- **Only your devices.** You approve each one, and you can remove it at any time.
- **Locked** with Touch ID or Face ID.
- **Private notifications.** They go through your own iCloud and never contain text from the terminal.

Crash reports are anonymous and never contain text from your sessions. You can turn them off. See the
[privacy policy](docs/privacy.md). Did you find a security problem? Please
[report it privately](.github/SECURITY.md).

## Feedback

[Report a bug](https://github.com/PortalAndHaven/portal-and-haven/issues/new?template=bug_report.yml) ·
[Ask for a feature](https://github.com/PortalAndHaven/portal-and-haven/issues/new?template=feature_request.yml) ·
[Roadmap](docs/roadmap.md) ·
[What's new](https://github.com/PortalAndHaven/portal-and-haven/releases)

Do you like Portal and Haven? A ⭐ helps other people find them.

<details>
<summary><b>For developers</b></summary>

<br>

- [Build the apps and run the tests](docs/build.md)
- [How a session stays alive](docs/keeper-design.md)
- [How Haven works](docs/haven-design.md)
- [How a device connects](docs/connection-design.md)

</details>

<br>

<sub><a href="LICENSE">MIT license</a> · <a href="THIRD-PARTY-NOTICES.md">Licenses of other parts</a></sub>
