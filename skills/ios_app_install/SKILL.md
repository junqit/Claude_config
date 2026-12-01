---
name: ios_app_install
description: Use when installing a signed .ipa to a connected physical iOS device (iPhone/iPad) from the Mac command line via `xcrun devicectl`. Triggered by "安装 ipa 到手机" / "装 IPA 到设备" / "sideload ipa" / "install app to iPhone" + an .ipa path. Receives an .ipa path and an optional device identifier; if no device identifier given, auto-picks the first connected iOS device from `xcrun devicectl list devices`.
---

# ios_app_install

## Overview

用 Xcode 自带 `xcrun devicectl device install app`（CoreDevice 通道，Xcode 15+）把签名好的 .ipa 装到已用 USB 连接、已信任本机的 iPhone/iPad。**不依赖 ios-deploy / ideviceinstaller**——这俩没装也能用 devicectl。

## When to Use

- 有一个签名好的 .ipa 文件路径，要装到连接的 iPhone/iPad
- "安装 ipa 到手机" / "装 IPA 到设备" / "sideload ipa" / "install app to iPhone"
- 已连接设备但未指定哪台 → 自动从已连接 iOS 设备挑一台
- **不适用**：模拟器装 app（用 `xcrun simctl install`）；从源码构建+装（用 `xcodebuild` + `devicectl`）；IPA 未签名/未 provisioned（devicectl 装不上）

## Quick Reference

| 参数 | 必填 | 说明 |
|------|------|------|
| ipa_path | 是 | .ipa 文件路径 |
| device_id | 否 | 设备标识（CoreDevice UUID，如 `F55B51A9-8F10-5266-820F-154590990E70`）；缺省自动挑第一台已连接 iOS 设备 |

**缺必填 → STOP**：缺 `ipa_path` → STOP 报 caller（无 .ipa 无法装）；文件不存在 → STOP 报路径无效。

**工具依赖**：`xcrun devicectl`（Xcode 15+ 自带）。`command -v xcrun` 不存在或 `xcrun devicectl --version` 失败 → STOP 报工具缺失（**不擅自 brew 装 ios-deploy 兜底**，让用户决定）。

## Implementation

### 1. 校验 IPA 与工具

```bash
IPA="/path/to/app.ipa"
[ -f "$IPA" ] || { echo "IPA 不存在: $IPA"; exit 1; }
command -v xcrun >/dev/null 2>&1 || { echo "xcrun 未安装"; exit 1; }
xcrun devicectl --version >/dev/null 2>&1 || { echo "devicectl 不可用（需 Xcode 15+）"; exit 1; }
```

### 2. 解析 device_id（未传入则自动挑已连接 iOS 设备）

`xcrun devicectl list devices` 输出形如：
```
Name      Hostname                  Identifier                             State         Model
ztjc      ztjc.coredevice.local     F55B51A9-8F10-5266-820F-154590990E70   connected     iPhone 16 Pro (iPhone17,1)
```
只装 `State == connected` 的；按 Model 含 `iPhone`/`iPad` 过滤为 iOS 设备（排除 Apple Watch / Apple TV）。

```bash
# 列出已连接的 iOS 设备（含名称 + UUID + 型号）
xcrun devicectl list devices 2>/dev/null | grep -iE 'connected' | grep -iE 'iPhone|iPad'

# 取第一台的 CoreDevice UUID
DEV=$(xcrun devicectl list devices 2>/dev/null \
      | grep -iE 'connected' | grep -iE 'iPhone|iPad' | head -1 \
      | grep -oE '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}')
```

判定：
- 传入 `device_id` → 直接用（不再自动挑）
- 未传入、恰好 1 台已连接 iOS 设备 → 用其 UUID
- 未传入、**多台已连接** → 挑第一台，**输出里明确报告选了哪台（名称 + UUID + 型号）**，提示用户可显式传 `device_id` 切换到另一台
- 未传入、**0 台已连接**（全部 `unavailable`）→ STOP 报"无已连接 iOS 设备"，让用户插线 / 解锁 / 信任本机后重试

### 3. 安装（大 IPA 给足超时）

```bash
xcrun devicectl device install app --device "$DEV" "$IPA"
```

- 344MB 级 IPA 装机约 30–60s + tunnel 建连，给 Bash timeout **≥ 420000ms**（默认 120s 不够）
- 设备需解锁并已信任本机；未信任 / 锁屏会报 `device unavailable` / `timed out` → 提示用户解锁 + 信任后重试
- 成功输出 `App installed:` 段，含 `bundleID: <bundle>`、`installationURL` 等——这是该命令的固有产出，照实报告安装结果

### 4. 常见失败

| 报错 | 原因 | 处理 |
|------|------|------|
| `device unavailable` | 设备锁屏 / 未信任 / USB 断 | 解锁、插稳、信任本机后重试 |
| `timed out` / tunnel 失败 | CoreDevice tunnel 建连失败 | 重插 USB；重试；必要时重启 Mac 的 `devicectl` 守护 |
| `Code Sign` / `provisioning` | IPA 未签名或 profile 不含该设备 UDID | 用含该设备 UDID 的 provision profile 重打包 |
| 无 `connected` 设备 | 0 台 connected | 见 Step 2，让用户插线 + 解锁 + 信任 |
| `This app contains ...` 拒装 | IPA 内含未签名动态库 / 扩展 | 用完整签名的 IPA |
