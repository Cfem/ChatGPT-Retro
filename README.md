# ChatGPT Retro

A native Objective-C and UIKit client for older iOS devices. Version **1.6.3** targets 32-bit ARMv7 and requires iOS 8.4 or later. Installation and manual ChatGPT sign-in were tested on an iPad mini (1st generation) running iOS 8.4. Other devices remain untested.

[Download v1.6.3 IPA](https://github.com/Cfem/ChatGPT-Retro/releases/download/v1.6.3/ChatGPTRetro.ipa) · [Install from Safari](https://cfem.github.io/ChatGPT-Retro/) · [Release notes](https://github.com/Cfem/ChatGPT-Retro/releases/tag/v1.6.3)

![ChatGPT Retro conversation view on iPad](docs/img/chat.png)

## Install

- **On a jailbroken device with AppSync Unified**, open the [installation page](https://cfem.github.io/ChatGPT-Retro/) in Safari and tap **Install Wireless OTA**.
- **For manual installation**, download `ChatGPTRetro.ipa` above. Use an installer compatible with your device and signing setup.

Upgrading from v1.6.1 or earlier? Sign in again after installation. The app migrates existing API keys to Keychain. Enter new keys inside the app.

## Sign in

Open the account section in **Settings** and choose one of the following methods.

### ChatGPT account

1. Tap **Continue with ChatGPT**. Choose a saved account or **New Account or Workspace**. If two entries share an email address, the suffix identifies the registration.
2. Scan the first QR code on a trusted phone and sign in with OpenAI. Choose the intended workspace and grant plan usage if eligible.
3. The phone may show a connection error at `http://127.0.0.1:<port>/auth/callback`. This is expected because the address points to the phone. Copy the **entire URL** from the address bar.
4. Keep the iPad login sheet open. Return the URL within ten minutes using one of the methods below.

| Method | What to do |
| --- | --- |
| Manual | Transfer the URL privately to the iPad, paste it in the login sheet and confirm. |
| Wi-Fi | On the iPad, tap **Wi-Fi**. Scan the second QR code on the phone and paste the URL into the local page. Pasting sends it automatically. Check the result on the iPad. |

**Keep the return URL private.** Never post it in an issue or screenshot. Wi-Fi transfer uses unencrypted HTTP on your local network. Use it only on trusted private Wi-Fi. The receiver stops after a valid callback, cancellation or timeout.

For automatic return on a computer with Python 3, run `python3 ChatGPTRetro/tools/wifi_login.py` from the repository **before** opening the login link. Supply the Wi-Fi QR address and then the original sign-in QR address from the same attempt. The [helper](ChatGPTRetro/tools/wifi_login.py) opens the browser and forwards the matching callback to the iPad. The iPad exchanges the code with OpenAI.

### OpenAI API key

Create a key in [OpenAI Platform](https://platform.openai.com/api-keys) and enter it in the app’s account settings. Disconnect any linked ChatGPT account first. API usage is billed separately from a ChatGPT subscription.

## Troubleshooting

- **Wrong workspace** — Choose **New Account or Workspace** to start a new registration.
- **Identity only** — Tap **Enable Plan Usage** if your account is eligible. Sign-in alone does not grant model access.
- **Expired link** — Reopen the login sheet and use the new QR codes together.
- **Wi-Fi page unavailable** — Check that both devices are on the same private network and can communicate, or use manual transfer.

Version 1.6.3 uses the verified OpenAI token response time when available to check ID token expiry without changing the iPad clock. TLS verification uses [Mozilla CA roots distributed by curl](https://curl.se/docs/caextract.html).

## Features

- Conversation history, Markdown tables and custom instructions
- Live model selection and model-specific controls for reasoning, temperature and tools
- Prompt caching, history limits and response trimming
- English and Turkish interfaces

## Build

Use macOS, [Theos](https://theos.dev) at `theos/` in the repository root, and the iPhoneOS 9.3 SDK. The Makefile targets iOS 8.4.

```sh
cd ChatGPTRetro
make clean && make ipa
```

The output is `ChatGPTRetro/ChatGPTRetro.ipa`. Verify the published v1.6.3 download with `shasum -a 256 ChatGPTRetro.ipa` and compare it with the [release notes](https://github.com/Cfem/ChatGPT-Retro/releases/tag/v1.6.3).

## About

This independent project was built with AI-assisted programming. It is unaffiliated with OpenAI. ChatGPT and OpenAI are trademarks of OpenAI.
