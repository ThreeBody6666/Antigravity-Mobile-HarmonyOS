# Antigravity Mobile (HarmonyOS)

[简体中文](README.md) | [Changelog](CHANGELOG.md) | [Releases](https://github.com/ThreeBody6666/Antigravity-Mobile-HarmonyOS/releases)

A native HarmonyOS (ArkTS / API 26+) mobile AI workbench built on top of the open-source [harmoninux/HiSH](https://github.com/harmoninux/HiSH) (MIT) local QEMU arm64 Linux runtime. It brings agent chat, local Google CLI (`agy acp`) bridging, isolated OpenAI-compatible model providers, extensible Skills/workflows, and a full local Linux terminal to HarmonyOS phones, foldables, and tablets.

> **Disclaimer**: This is an independent, community-built open-source HarmonyOS client and is not officially affiliated with Google or Huawei. No credentials or API keys are bundled; users sign in with their own accounts or supply their own model API keys.

## Screenshots

<table>
  <tr>
    <td align="center" width="32%">
      <img src="docs/screenshots/phone-home-light.jpg" alt="Phone Light" width="260" /><br />
      <sub>Phone · Porcelain Light</sub>
    </td>
    <td align="center" width="32%">
      <img src="docs/screenshots/phone-home-dark.jpg" alt="Phone Dark" width="260" /><br />
      <sub>Phone · Ink Dark</sub>
    </td>
    <td align="center" width="36%">
      <img src="docs/screenshots/tablet-home-dark.jpg" alt="Tablet Dark" width="360" /><br />
      <sub>Tablet · Lightweight Sidebar &amp; Centered Canvas</sub>
    </td>
  </tr>
</table>

## Highlights

- **Native HarmonyOS Design & Multi-Device Immersion**:
  - Porcelain-white light and ink-black dark themes with edge-to-edge full-screen immersive layout (`setWindowLayoutFullScreen` + system & navigation avoid areas).
  - Adaptive layouts across phones (floating bottom tabs), foldables (automatic layout switch with preserved drafts & chat state), and tablets (lightweight sidebar + centered workspace).
  - Native spring motion system for transitions, focus glow, streaming indicators, and touch feedback.
- **Dual-Engine Agent Workbench**:
  - **Official CLI Bridge**: Runs `agy acp` inside the local QEMU Ubuntu guest for authentication, usage inspection, and agent sessions.
  - **OpenAI-Compatible Providers**: Isolated custom endpoints, API keys, streaming responses, and cancellation support.
- **Skills, Extensions & Workflows**: Built-in and custom Skill catalog, category filters, and multi-step workflow builder.
- **Local arm64 Linux Terminal**: Full QEMU-backed shell, shared folders, VM/rootfs management, and narrow-screen virtual keys inherited from HiSH.

## Prebuilt HAP

Download the latest unsigned Debug HAP from [Releases](https://github.com/ThreeBody6666/Antigravity-Mobile-HarmonyOS/releases), sign it with DevEco Studio (or your debug certificate), and install it onto a HarmonyOS device or emulator.

## Building from Source

### Prerequisites

- [DevEco Studio](https://developer.huawei.com/consumer/cn/deveco-studio/) (API 26+ HarmonyOS SDK / Command Line Tools)
- Node.js 18+ and Python 3 (for automated regression tests)

### External Binary Dependencies

Large VM binaries and native QEMU libraries are excluded from Git (exceeding GitHub's 100 MB file limit). Fetch them from upstream [harmoninux/HiSH](https://github.com/harmoninux/HiSH) releases:

1. Clone and initialize submodules:

   ```bash
   git clone https://github.com/ThreeBody6666/Antigravity-Mobile-HarmonyOS.git
   cd Antigravity-Mobile-HarmonyOS
   git submodule update --init --recursive
   ```

2. Copy `build-profile.template.json5` to `build-profile.json5` and configure signing / enable the `phone` module.
3. Place the binary assets in their target paths:
   - [`libs.zip`](https://github.com/harmoninux/qemu/releases/download/hish-20260110/libs.zip) → extract to `feature/hish_main/libs/`
   - [`kernel_aarch64`](https://github.com/harmoninux/linux-config/releases/download/kernel-20260228/kernel_aarch64) → `feature/hish_main/src/main/resources/rawfile/vm/kernel_aarch64`
   - [`rootfs_aarch64.qcow2`](https://github.com/harmoninux/linux-config/releases/download/rootfs-20260117/rootfs_aarch64.qcow2) → `feature/hish_main/src/main/resources/rawfile/vm/rootfs_aarch64.qcow2`

### Run Tests & Build

```bash
# Run all regression test scripts
for f in scripts/test-*.cjs; do node "$f"; done

# Build the Debug HAP
hvigorw assembleHap -p product=default -p module=phone@default --no-daemon
```

## Credits & License

- Built on top of **[HiSH (harmoninux/HiSH)](https://github.com/harmoninux/HiSH)** (Copyright (c) 2025 hackeris, MIT License).
- Released under the **[MIT License](LICENSE)**.
