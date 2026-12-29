<p align="center">
  <a href="https://github.com/PortalAndHaven/portal-and-haven"><img src="https://raw.githubusercontent.com/PortalAndHaven/portal-and-haven/main/.github/banner.png" width="820" alt="Portal and Haven. Your projects stay at home. You don't have to. Run Claude Code, Codex or Antigravity CLI on your Mac at home. Work on it from any Mac, iPhone or iPad."></a>
</p>

<p align="center">
  <b>Install Haven and Portal with Homebrew.</b><br>
  Your sessions run on one Mac. You open them on every device you own.
</p>

<p align="center">
  <a href="https://github.com/PortalAndHaven/portal-and-haven#readme"><b>About Portal and Haven</b></a>
  ·
  <a href="https://github.com/PortalAndHaven/portal-and-haven#install">First steps</a>
  ·
  <a href="https://github.com/PortalAndHaven/portal-and-haven/releases">What's new</a>
  ·
  <a href="https://github.com/PortalAndHaven/portal-and-haven#feedback">Feedback</a>
</p>

<br>

## Install

<table>
  <tr>
    <td width="110" align="center"><img src="https://raw.githubusercontent.com/PortalAndHaven/portal-and-haven/main/.github/icon-haven.png" width="56" alt="The icon of Haven, a lighthouse"></td>
    <td width="1090">
      <b>Haven</b>, for the Mac with your projects

```sh
brew install --cask portalandhaven/tap/haven-app
```

</td>
  </tr>
  <tr>
    <td align="center"><img src="https://raw.githubusercontent.com/PortalAndHaven/portal-and-haven/main/.github/icon-portal.png" width="56" alt="The icon of Portal, a stone gate"></td>
    <td>
      <b>Portal</b>, for the Mac you work on. This can be the same Mac.

```sh
brew install --cask portalandhaven/tap/portal-app
```

</td>
  </tr>
</table>

<p align="center">
  <sub>Early test version · Mac with Apple silicon · macOS 27 or later</sub>
</p>

## Good to know

- 🔐 **Homebrew can ask if it may trust the app.** Press `y`. Does it stop with "untrusted tap" instead? Then run
  `brew trust --cask portalandhaven/tap/haven-app` and try again. For Portal, use `portal-app`.
- 🔄 **The apps update themselves.** `brew upgrade` works too. Your sessions keep running.
- 📦 **You have the apps already?** Then you don't need Homebrew.

<details>
<summary><b>Let Homebrew take over an app that you have already</b></summary>

<br>

This helps if you use a Brewfile, or if you want to remove the app with `brew uninstall`.

1. Turn on your terminal app in System Settings > Privacy & Security > App Management. Without it, macOS stops
   Homebrew with "Operation not permitted".
2. Run this command. For Portal, use `portal-app`.

```sh
brew install --cask --adopt portalandhaven/tap/haven-app
```

</details>

## Uninstall

End your sessions first. Then run this in a terminal app other than Portal:

```sh
brew uninstall --cask haven-app portal-app
```

This also removes the background items of Haven, what it added to your AI tools and its lines in your shell files. Your
projects stay where they are. Haven keeps your list of projects, your templates and your settings, in case you
install it again. Add `--zap` to remove those too.

<br>

<sub>The release script of Portal and Haven writes this repository. Do you have a problem or a wish? Please use the
<a href="https://github.com/PortalAndHaven/portal-and-haven/issues">issues of Portal and Haven</a>.</sub>
