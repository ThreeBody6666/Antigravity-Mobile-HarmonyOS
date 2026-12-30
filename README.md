# Antigravity Mobile (HarmonyOS)

[English](README_EN.md) | [更新日志](CHANGELOG.md) | [Releases](https://github.com/ThreeBody6666/Antigravity-Mobile-HarmonyOS/releases)

基于 HarmonyOS（ArkTS / API 26+）打造的原生移动端 AI 工作台，底层基于开源项目 [harmoninux/HiSH](https://github.com/harmoninux/HiSH)（MIT）的本地 QEMU arm64 Linux 运行时，支持在鸿蒙手机、折叠屏与平板上原生使用智能体对话、Google 官方 CLI 桥接、自定义 OpenAI 兼容模型、Skill / 工作流扩展以及本机 Linux 终端环境。

> **免责声明**：本项目为独立的第三方开源鸿蒙客户端，与 Google 或 Huawei 无官方隶属关系。应用内仅提供本地运行时与协议接入，不内置任何私有密钥或账号凭证，请自行登录官方账号或配置自有模型 API Key。

## 界面预览

<table>
  <tr>
    <td align="center" width="32%">
      <img src="docs/screenshots/phone-home-light.jpg" alt="Phone Light" width="260" /><br />
      <sub>手机端 · 瓷白浅色</sub>
    </td>
    <td align="center" width="32%">
      <img src="docs/screenshots/phone-home-dark.jpg" alt="Phone Dark" width="260" /><br />
      <sub>手机端 · 墨黑深色</sub>
    </td>
    <td align="center" width="36%">
      <img src="docs/screenshots/tablet-home-dark.jpg" alt="Tablet Dark" width="360" /><br />
      <sub>平板端 · 轻量侧栏与居中画布</sub>
    </td>
  </tr>
</table>

## 核心特性

- **鸿蒙原生视觉与多端沉浸适配**：
  - 瓷白浅色 / 墨黑深色双主题、品牌极光背景、端到端全屏沉浸式布局（状态栏与底部导航条安全区自适应）。
  - 手机（悬浮底部页签）、折叠屏（开合自动切换布局并保留草稿与对话状态）、平板 / 宽屏（轻量侧栏 + 居中工作区）。
  - 原生弹簧动效系统（页面与控件转场、焦点光晕、流式呼吸动效与触控回弹）。
- **双引擎智能体对话**：
  - **Google 官方 CLI 通道**：通过本机 QEMU Ubuntu 虚拟机内运行的 `agy acp` 桥接服务完成授权、额度查询与会话交互。
  - **隔离的 OpenAI 兼容模型服务**：支持自定义 Base URL、API Key 与模型列表，支持流式输出与中断取消。
- **插件、Skill 与工作流工厂**：
  - 内置与自定义 Skill 管理、扩展分类筛选及多步工作流配置。
- **完整本机 Linux 终端与工作区**：
  - 继承 HiSH 的 arm64 Linux 内核、共享目录、虚拟机/镜像管理与窄屏优化的虚拟按键终端。

## 快速体验（预编译 HAP）

可以直接前往 [Releases](https://github.com/ThreeBody6666/Antigravity-Mobile-HarmonyOS/releases) 下载最新的未签名 Debug HAP 安装包（例如 `Antigravity-Mobile-HarmonyOS-0.35.0-debug-unsigned.hap`），使用 DevEco Studio 自动签名或自有调试证书签名后安装至 HarmonyOS 设备 / 模拟器。

## 从源码构建

### 环境要求

- [DevEco Studio](https://developer.huawei.com/consumer/cn/deveco-studio/)（含 HarmonyOS Command Line Tools，支持 API 26+）
- Node.js 18+（用于运行脚本化回归测试与版本号管理）
- Python 3（用于运行账号轮询与控制脚本单元测试）

### 准备大体积二进制依赖

由于 QEMU 动态库、Linux 内核与根文件系统镜像体积较大（超过 GitHub 单文件限制），仓库内不包含这些二进制文件。请从上游 [harmoninux/HiSH](https://github.com/harmoninux/HiSH) 生态 Releases 下载并放到指定路径：

1. 克隆本仓库并拉取子模块：

   ```bash
   git clone https://github.com/ThreeBody6666/Antigravity-Mobile-HarmonyOS.git
   cd Antigravity-Mobile-HarmonyOS
   git submodule update --init --recursive
   ```

2. 复制 `build-profile.template.json5` 为 `build-profile.json5`，并启用 `phone` 模块与本地签名配置。
3. 下载并放置本地运行所需的二进制资产：
   - [`libs.zip`](https://github.com/harmoninux/qemu/releases/download/hish-20260110/libs.zip) → 解压至 `feature/hish_main/libs/`
   - [`kernel_aarch64`](https://github.com/harmoninux/linux-config/releases/download/kernel-20260228/kernel_aarch64) → 放置于 `feature/hish_main/src/main/resources/rawfile/vm/kernel_aarch64`
   - [`rootfs_aarch64.qcow2`](https://github.com/harmoninux/linux-config/releases/download/rootfs-20260117/rootfs_aarch64.qcow2)（或自定义 Ubuntu 24.04 qcow2 镜像）→ 放置于 `feature/hish_main/src/main/resources/rawfile/vm/rootfs_aarch64.qcow2`

### 构建与测试

```bash
# 运行全部 Node.js 回归测试（Windows PowerShell / bash 均可）
for f in scripts/test-*.cjs; do node "$f"; done

# 使用 hvigorw 构建 phone 模块 Debug HAP
hvigorw assembleHap -p product=default -p module=phone@default --no-daemon
```

构建产物位于 `product/phone/build/default/outputs/default/phone-default-unsigned.hap`。

## 项目结构

```text
Antigravity-Mobile-HarmonyOS/
├── AppScope/                       # 应用级配置、版本、分层图标与名称
├── product/phone/                  # 入口 HAP 模块
├── feature/hish_main/
│   ├── src/main/ets/
│   │   ├── components/             # 首页、对话、模型中心、扩展中心、设置与终端组件
│   │   ├── entryability/           # 窗口沉浸式全屏与安全区适配
│   │   ├── lib/                    # ACP 客户端、Provider 对话、Guest 引导与存储
│   │   ├── model/                  # 断点、主题、动效、设计 Token 与流程状态
│   │   └── pages/                  # 主页面与次级页面
│   ├── src/main/cpp/               # QEMU / HiSH 原生 NAPI 桥接
│   └── src/main/resources/rawfile/
│       ├── agent/                  # 虚拟机内 ACP Bridge 与运行时脚本
│       └── term/                   # 终端前端与主题样式
├── scripts/                        # 自动化测试、截图采集与版本升级脚本
└── docs/                           # 文档与界面截图
```

## 开源致谢与许可

- 本项目底层 Linux 虚拟化与终端能力基于 **[HiSH (harmoninux/HiSH)](https://github.com/harmoninux/HiSH)**（Copyright (c) 2025 hackeris，MIT License），应用内「关于 → 开源许可」亦完整保留了上游致谢与许可声明。
- 本项目继续以 **[MIT License](LICENSE)** 开源发布。
