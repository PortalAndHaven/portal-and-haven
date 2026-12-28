# Away from home

Haven never accepts connections from the internet. Away from home, your devices reach your Mac through a VPN. You don't need
to open a port in your router.

![The step Connection in Haven's setup, with the three ways to reach this Mac](images/connection.png)

## Which one is for you?

| | Choose this when | Your Mac needs |
| --- | --- | --- |
| **The VPN of your router** | your router has a VPN server | nothing extra |
| **A VPN app**, such as Tailscale | your router has no VPN, or you don't want to change it | the VPN app |

## With the VPN of your router

1. Turn on the VPN server in your router. Its manual tells you how.
2. Add that VPN to your iPhone, iPad or MacBook.
3. In Haven's setup, choose "Through my router's VPN".

Away from home, turn on the VPN and open Portal.

## With Tailscale

1. Install [Tailscale](https://tailscale.com/download) on the Mac with Haven and on each of your devices. Use the same
   account everywhere.
2. In Haven's setup, choose "Through a VPN app on this Mac". Did you already finish the setup? Open Haven's settings, choose
   Network and turn on the VPN.
3. Open Portal once on each device while you're still at home. Portal then learns the new address of your Mac.

WireGuard and other VPN apps work the same way.

## Try it before you leave

Turn off Wi-Fi on your iPhone, turn on the VPN and open a session in Portal.

## Good to know

- A new Mac can only be added on the same network, not through a VPN. So do that at home.
- An iPhone or iPad uses one VPN at a time.

Something doesn't work? See [When a device can't connect](cannot-connect.md).
