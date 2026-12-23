# Homebrew Tap for Extract CD

[`Extract CD`](https://github.com/guhong-gu/extract-cd) 的 Homebrew Cask 安装源。

## 安装

```bash
brew install --cask guhong-gu/tap/extract-cd
```

Homebrew 会自动识别你的芯片（Apple Silicon 或 Intel），从 `extract-cd` 的 GitHub Release 下载对应 DMG。

> **首次打开与未公证说明**：`Extract CD` 是 MIT 开源软件，暂未购买 Apple 付费 Developer ID 证书做公证。
> 本 Cask 在 `postflight` 步骤自动执行 `xattr -dr com.apple.quarantine` 移除下载隔离标记，安装后即可直接双击打开。
> 如果你不希望自动清除隔离标记，也可以到 [Releases](https://github.com/guhong-gu/extract-cd/releases) 手动下载 DMG，
> 按安装包内的「首次打开必读.txt」或 GitHub README 手动放行。

## 升级与卸载

```bash
brew upgrade --cask extract-cd
brew uninstall --cask extract-cd
# 连偏好设置一起清除：
brew uninstall --cask --zap extract-cd
```

## 光驱权限提示

使用「直接访问光驱」或「Secure（EAC 式多重校验）」模式抓轨时，如果提示权限不足：

1. 打开 macOS「系统设置 → 隐私与安全性 → 完全磁盘访问权限」；
2. 添加并勾选「Extract CD」；
3. 重启软件。

## 支持的系统

- Apple Silicon：`Extract CD`（SwiftUI 版），macOS 11 Big Sur 及以上
- Intel：`Extract CD`（AppKit 兼容版），macOS 10.11 El Capitan 及以上
