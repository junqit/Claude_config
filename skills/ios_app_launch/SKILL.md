---
name: ios_app_launch
description: Use when launching an already-installed app on a connected physical iOS device (iPhone/iPad) from the Mac command line via `xcrun devicectl`. Triggered by "启动手机上的 APP" / "launch app on iPhone" / "打开 iOS app" / "在设备上启动 App" + a bundle identifier. Receives a bundle id and an optional device identifier; if no device identifier given, auto-picks the first connected iOS device from `xcrun devicectl list devices`.
---

# ios_app_launch

## Overview

用 `xcrun devicectl device process launch` 在已连接、已信任本机的 iPhone/iPad 上启动一个**已安装**的 App。**只需 bundle identifier**。不依赖 ios-deploy。

## When to Use

- App 已装好，要在连接的 iPhone/iPad 上启动
- "启动手机上的 APP" / "launch app on iPhone" / "打开 iOS app" / "在设备上启动 App" + bundle id
- 未指定设备 → 自动挑第一台已连接 iOS 设备
- **不适用**：App 未安装（先安装再启动）；模拟器启动（用 `xcrun simctl launch`）；从源码 build & run（用 Xcode Run）

## Quick Reference

| 参数 | 必填 | 说明 |
|------|------|------|
| bundle_id | 是 | App bundle identifier，如 `com.xiaomi.miwatch.dailybuild` |
| device_id | 否 | 设备标识（CoreDevice UUID）；缺省自动挑第一台已连接 iOS 设备 |

**缺必填 → STOP**：缺 `bundle_id` → STOP 报 caller（无 bundle 无法启动）；不知 bundle_id 时用 Step 3 查已装 App，不要猜。

**工具依赖**：`xcrun devicectl`（Xcode 15+ 自带）。

## Implementation

### 1. 解析 device_id（未传入则自动挑已连接 iOS 设备）

只取 `State == connected`、Model 含 `iPhone`/`iPad` 的设备。

```bash
# 取第一台已连接 iOS 设备的 CoreDevice UUID
DEV=$(xcrun devicectl list devices 2>/dev/null \
      | grep -iE 'connected' | grep -iE 'iPhone|iPad' | head -1 \
      | grep -oE '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}')
```

判定：
- 传入 `device_id` → 直接用
- 未传入、恰好 1 台 → 用其 UUID
- 未传入、**多台** → 挑第一台，**报告选了哪台**，提示可显式传 `device_id` 切换
- 未传入、**0 台** → STOP 报"无已连接 iOS 设备"

### 2. 启动

```bash
xcrun devicectl device process launch --device "$DEV" "<bundle_id>"
```

- 输出 `Launched application with <bundle_id> bundle identifier.` 即成功
- App 必须已安装在该设备；未装报 `bundle identifier not found` → 先安装该 App 再启动
- 设备需解锁；锁屏可能启动失败
- timeout 给 **≥ 120000ms**（建 tunnel 有开销）

### 3. 不知 bundle_id 时查已装 App

需设备 connected（设备 unavailable 时该命令报错，参考失败表）：

```bash
# 列出该设备已装 App（找 bundle id）
xcrun devicectl device info apps --device "$DEV" 2>/dev/null
# 按关键词过滤
xcrun devicectl device info apps --device "$DEV" 2>/dev/null | grep -iE 'miwear|xiaomi|<关键词>'
```

## 常见失败

| 报错 | 原因 | 处理 |
|------|------|------|
| `bundle identifier not found` | App 未装在该设备 | 先安装该 App 再启动 |
| `device unavailable` | 锁屏 / 未信任 / USB 断 / 设备 unavailable | 解锁 + 信任 + 重插 |
| `timed out` | tunnel 建连失败 | 重插 USB；重试 |
| 启动后秒退 | 签名 / provision 失效或启动崩溃 | 看设备日志：`xcrun devicectl device console start --device "$DEV"` |
