# Remote access

[简体中文](remote-access.zh-CN.md)

## On the same network

When your phone and computer are on the same Wi-Fi, the phone finds the computer automatically and connects directly over HTTPS. The computer has its own certificate authority, and the phone pins its fingerprint at pairing. Nothing goes through Kiteline's servers. Every feature is free.

## From another network

Turn on **Remote Access** on the computer, then open the iPhone app once while it's on the same network to bind it. After that, from any network:

1. Kiteline first tries a direct peer-to-peer connection: QUIC over [iroh](https://github.com/n0-computer/iroh), with UDP hole punching.
2. Only if that fails does traffic pass through the Kiteline relay (tars.betac.cn, Shanghai).

Either way, everything is end-to-end encrypted. The relay can't read the traffic, doesn't store it and doesn't log IP addresses. Moving from Wi-Fi to cellular keeps the connection alive. You don't need a public IP, a server of your own or an open port. You can also run your own relay: see [Self-hosted relay](self-hosted-relay.md).

## What Kiteline Pro covers

The mainland China App Store lists CNY 14/month or CNY 98/year. Your local purchase screen shows the applicable price.

| Use case | Coverage |
| --- | --- |
| iPhone, iPad and Apple Watch | Restore purchases on iPhone and iPad with the same purchasing Apple Account. Apple Watch uses the paired iPhone’s subscription. |
| Connecting from a phone | One subscription covers multiple paired computers with no extra charge per host or simultaneous connection. Servers followed over Remote-SSH carry no separate charge. |
| Computer-to-computer relay | The initiating computer needs Pro. Connect to it from a subscribed iPhone, iPad or WeChat Mini Program to activate it. Each subscription can bind up to five device codes. A sixth replaces the oldest binding. This limit applies only to device codes. |
| WeChat Mini Program | Local access is free. Remote access requires a separate purchase in WeChat. |
| VPN, peer-to-peer or self-hosted relay | Remote phone access requires Pro on all three routes. |
| Canceling renewal | Pro continues until the paid period ends. After expiry, you keep pairings, local history and same-Wi-Fi access. |

For example, a Windows PC at home, a Mac at work and a Linux machine running Kiteline with `--service` each have their own device code. One subscription covers phone access to all three.

## Notifications

Notifications are encrypted on your computer with Web Push (RFC 8291) before they leave it. The push gateway and Apple only ever see ciphertext; the phone decrypts them.
