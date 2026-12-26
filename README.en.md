<div align="center">

<img src="./docs/hero-banner-en.png" alt="InkFolio · 墨海云笈 — A Pure, Neutral, Cross-Platform Low-Code Rule Runner" width="100%" />

<br />

[![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL_3.0-blue.svg)](./LICENSE)
[![Official Site](https://img.shields.io/badge/Official_Site-mowen.cc.cd-2F81F7.svg)](https://mowen.cc.cd/download/)

[Official Website & Downloads](https://mowen.cc.cd/download/) · [简体中文](./README.md) · [English](./README.en.md)

</div>

---

## Overview

**InkFolio** is a **cross-platform low-code rule runner and sandbox container**. It ships with zero built-in site scripts, business logic, or media links—providing only an isolated runtime sandbox, DOM/JSON parsing utilities, a hardware-accelerated media player, and cross-device data sync. Users load and execute external rules or repositories of their choice.

> **Official Website**: [https://mowen.cc.cd/download/](https://mowen.cc.cd/download/)

---

## Screenshots

### Yingke (Video Shell)

| Home · Carousel & Recommendations | Detail · Metadata & Cast |
| :---: | :---: |
| ![Yingke Home](./docs/screenshots/yingke-home.jpg) | ![Yingke Detail](./docs/screenshots/yingke-detail.jpg) |

| Player · 4K Split View & Danmaku | Sidebar · Unified Workspace |
| :---: | :---: |
| ![Yingke Player](./docs/screenshots/yingke-player.jpg) | ![Sidebar Recent](./docs/screenshots/sidebar-recent.jpg) |

### Zhenyin (Music Shell)

| Home & Playlists | Search · History & Trending |
| :---: | :---: |
| ![Zhenyin Home](./docs/screenshots/zhenyin-home.jpg) | ![Zhenyin Search Suggest](./docs/screenshots/zhenyin-search-suggest.jpg) |

| Search Results | Vinyl Player & Synced Lyrics |
| :---: | :---: |
| ![Zhenyin Search Results](./docs/screenshots/zhenyin-search-results.jpg) | ![Zhenyin Player](./docs/screenshots/zhenyin-player.jpg) |

| Audio Controls · 10-Band EQ & Pitch Shift |
| :---: |
| ![Zhenyin Equalizer](./docs/screenshots/zhenyin-equalizer.jpg) |

---

## Supported Rule Ecosystems

- **HikerView (海阔视界)**: Compatible with classic Hiker-style scripts and package imports inside an isolated JS sandbox with sniffing and debugging tools.
- **TVBox**: Supports TVBox JSON subscriptions and Spider JAR execution (native on Android; managed JVM runtime and optional LAN relay on desktop).
- **CatVod (猫源)**: Supports CatVod JS and extension sources mapped to the unified catalog, detail, and playback pipeline.
- **Python**: Direct import and execution of `.py` extension sources across category, search, detail, and play stages.
- **Declarative DSL**: Native DeepPage DSL support with draft testing, console logs, and live preview.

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

- **Multi-Ecosystem Rule Sandbox**: Unified runtime for HikerView, TVBox, CatVod, Python, and declarative DeepPage DSL with draft testing and live preview.
- **Unified Multi-Device Experience**: Run the same rules across touchscreens, tablets, Android TV (with Leanback launcher support, D-Pad focus navigation, and remote-friendly playback), and desktops.
- **Media & Audio Enhancements**: 4K playback, danmaku, intro skipping, casting, Watch/Listen Together, vinyl lyrics view, and a 10-band equalizer with pitch shift.
- **Cross-Device Sync**: Keep rules, favorites, and playback history in sync via WebDAV or local LAN transfer.
- **MCP Integration**: Built-in local MCP server enables AI assistants to validate, test, and preview rules directly.

---

## Contribute & Co-Create

**InkFolio** is an evolving open-source project, and we warmly welcome developers, designers, writers, and creators of all backgrounds to help shape it together:

- **Code & Fixes**: Improve cross-platform playback, sandbox compatibility, performance, and stability, or squash bugs.
- **Extensions & Design**: Contribute neutral reusable UI blocks, themes, and interaction polish.
- **Docs & Testing**: Expand guides and tutorials, add tests, or verify builds on real devices and report issues.
- **Ideas & Feedback**: Share proposals, workflows, and suggestions in Issues or Discussions.

**How to contribute**:
1. **Fork the repository**, create a feature branch from the latest `main`, and open a **Pull Request**.
2. Keep changes focused, clean, and well-scoped. To keep this repository strictly neutral, **do not include third-party site rule codes, copyrighted media sources, or secrets** in code, PR descriptions, or Issues.
3. **Attribution & License**: Every accepted contribution retains full author attribution. By submitting a contribution, you agree to license it under the repository's **AGPL-3.0** license.

---

## Compliance & Disclaimer

1. **Neutral Execution Container**: InkFolio is strictly a neutral low-code sandbox runner and **contains no pre-bundled site parsers, scraping scripts, or media streams**.
2. **User-Supplied Content**: All rules and external sources are authored, imported, or fetched directly by the user on their own device.
3. **Intended Use**: Use this software responsibly and in compliance with applicable laws and third-party rights. The maintainers assume no liability for third-party rules or external content.
