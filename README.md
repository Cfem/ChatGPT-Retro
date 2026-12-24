# ChatGPT Retro

A lightweight ChatGPT client designed for legacy iOS devices (iOS 8.4+).

> **Developer Note:** This project was developed without prior coding knowledge, built entirely with the assistance of Artificial Intelligence (AI pair-programming). It was primarily built and tested on an iPad tablet; iPhone compatibility is implemented but has not been extensively tested.

Human Sentence: Using AI to use AI, what the world has become.

---

## Features

- **Up-to-Date Model Support** (with live model fetching)
- **iOS 8.4+ Compatibility** (including 32-bit armv7 architecture)
- **Lightweight Native UI** (built with pure UIKit and Objective-C)
- **Custom System Instructions & Memory**
- **Reasoning Effort & Model Parameter Controls** (Temperature, Web Search, Code Interpreter)
- **Token & Cost Optimizations** (Prompt Caching, Assistant Response Truncation, History Turn Limiting)
- **Dual Authentication Modes** (OpenAI API Key & QR-assisted Sign-in)

---

## Authentication & Setup

You can use the application through one of the two supported authentication methods:

### Method 1: OpenAI API Key (Recommended)

Direct and stable connection using your personal OpenAI API key.

1. Go to [platform.openai.com](https://platform.openai.com) and create or log in to your account.
2. Navigate to **Settings > Billing** and add credits to your balance (a minimum payment of $5 is typically sufficient for extended usage; note that ChatGPT Plus subscriptions do not cover API credits).
3. Under the **API Keys** section, click `Create new secret key` and copy your key starting with `sk-...`.
4. Open the app on your device, navigate to **Settings > Account & Login Settings**, and enter your API key.

---

### Method 2: QR Code Login via Modern Device (Experimental / SIWC)

> **Notice:** This method is implemented but has not been thoroughly tested across different device environments.

**Why is this required?**
Legacy Mobile Safari on iOS 8 does not support modern web standards, modern TLS handshakes, or Cloudflare verification challenges, making it impossible to directly load OpenAI's modern login page on the device itself.

**How it works:**
1. Open the account settings and select **Continue with ChatGPT**. Choose a saved registration or **New Account or Workspace** to register a different workspace. Registrations with the same email are distinguished by their client ID suffix.
2. Scan the QR code on a trusted modern phone and complete the OpenAI consent screen. Plan usage requires a separate permission.
3. A connection error at `http://127.0.0.1:<port>/auth/callback` on the phone is expected. The phone cannot reach the iPad’s loopback listener. Transfer the **entire** address privately to the iPad and paste it in the same login sheet within ten minutes. Never share that URL or post it in an issue.
4. If only identity was granted, choose **Enable Plan Usage** in account settings. Disconnect before using a separate API key.

#### Local Wi-Fi transfer (1.6.3)

On a trusted private Wi-Fi network, copy the full loopback URL on the phone after sign-in. Tap **Wi-Fi** in the iPad sign-in sheet, scan the second QR code and paste the URL into the local page. Pasting submits it automatically. Check the result on the iPad. Keep the sheet open. The receiver uses HTTP on the local subnet. Use manual transfer on shared or untrusted networks. The receiver stops on callback, cancellation or timeout.

For automatic return on a device with Python 3, run `python3 ChatGPTRetro/tools/wifi_login.py` on the device where you will sign in **before** opening the OpenAI link. Supply the Wi-Fi QR address and the original sign-in QR address from the same attempt. Copy the QR contents without navigating to them. The helper opens the browser, accepts only that attempt's local redirect and posts it to the paired iPad. The iPad alone exchanges the code. A standalone phone browser cannot read the failed localhost navigation from another page.

Version 1.6.2 requires fresh ChatGPT sign-in after upgrading. Existing API keys migrate to Keychain. Enter new keys inside the app. The bundled Mozilla CA file comes from [curl CA Extract](https://curl.se/docs/caextract.html). Refresh it and verify its published SHA-256 when preparing releases.

---

## Installation

- **Direct Web Install (On-Device):** Visit [https://cfem.github.io/ChatGPT-Retro](https://cfem.github.io/ChatGPT-Retro) directly on your legacy Safari browser and tap **Install on iDevice** (Requires a jailbroken device with `AppSync Unified`).
- **Jailbroken Devices (Manual):** If your device has `AppSync Unified` installed, download `ChatGPTRetro.ipa` directly and install it via Filza, iFunBox, or 3uTools.
- **Non-Jailbroken Devices:** Sideload `ChatGPTRetro.ipa` using tools such as Sideloadly or AltStore via PC/Mac with your free Apple ID.

---

## Building from Source

Requirements:
- macOS with [Theos](https://theos.dev) installed
- `iPhoneOS9.3.sdk` (or iOS 8-compatible SDK)

```bash
cd ChatGPTRetro
make clean && make ipa
```

---

## Disclaimer

This project is an independent open-source software and is not affiliated with, endorsed by, or sponsored by OpenAI. OpenAI and ChatGPT are trademarks of OpenAI, Inc.
