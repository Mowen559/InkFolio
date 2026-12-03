<div align="center">

# InkFolio (墨海云笈)

**A Pure, Neutral, Cross-Platform Low-Code Rule Runner**

[![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL_3.0-blue.svg)](./LICENSE)

[简体中文](./README.md) | [English](./README.en.md)

</div>

---

## Overview

**InkFolio** is a **cross-platform low-code rule runner and sandbox container**. It ships with zero built-in site scripts, business logic, or media links—providing only an isolated runtime sandbox, DOM/JSON parsing utilities, a hardware-accelerated media player, and cross-device data sync. Users load and execute external rules or repositories of their choice.

---

## Cross-Platform Support

| Platform | Form Factor | Installation |
| :--- | :--- | :--- |
| **Android** | Phone / Tablet | Install the `.apk` for your ABI (`arm64-v8a` recommended) |
| **Android TV** | Smart TV / TV Box (Leanback & D-Pad) | Use `arm64-v8a` for modern TVs, or `armeabi-v7a` for legacy 32-bit boxes |
| **iOS** | iPhone / iPad | Sideload the `.ipa` package |
| **Windows** | x64 Desktop | Run the `.exe` installer or extract the portable `.zip` |
| **macOS** | Apple Silicon / Intel | Open the `.dmg` image and drag to Applications |

---

## Key Capabilities

- **Low-Code Rule Sandbox**: Supports both classic Hiker-compatible scripts and declarative DeepPage DSL v1, with draft testing, console logs, and live preview.
- **Unified Multi-Device Experience**: Run the same rules across touchscreens, tablets, Android TV (with Leanback launcher support, D-Pad focus navigation, and remote-friendly playback), and desktops.
- **Cross-Device Sync**: Keep rules, favorites, and playback history in sync via WebDAV or local LAN transfer.
- **MCP Integration**: Built-in local MCP server enables AI assistants to validate, test, and preview rules directly.

---

## Compliance & Disclaimer

1. **Neutral Execution Container**: InkFolio is strictly a neutral low-code sandbox runner and **contains no pre-bundled site parsers, scraping scripts, or media streams**.
2. **User-Supplied Content**: All rules and external sources are authored, imported, or fetched directly by the user on their own device.
3. **Intended Use**: Use this software responsibly and in compliance with applicable laws and third-party rights. The maintainers assume no liability for third-party rules or external content.
