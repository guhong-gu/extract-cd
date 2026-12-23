# Extract CD · 原生 macOS Extract CD

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/macOS-11%2B%20%2F%2010.11%2B-black)

一个原生 macOS 抓轨小工具：自动识别光驱与音频 CD，读取 CD-Text / MusicBrainz 元数据与封面，
按需选择采样率、位深、声道与倍速，把音轨抓成 AIFF / WAV / FLAC / ALAC / AAC，
可写入 FLAC 标签、生成 CUE 与带质量报告的抓轨日志。

界面用 SwiftUI，参考 Apple Music 的设计：半透明侧栏、红色强调色、大尺寸专辑封面、
无边框曲目列表和底部播放条式操作栏。抓取层直接和光驱打交道：读 TOC、读 2352 字节的 CD-DA 扇区、
设置光驱读取倍速。全程本地运行，不上传任何用户数据。

![界面预览](docs/ui-light.png)

> 1.7.0 起采用 Apple Music 风格界面；1.8.0 起 Secure 升级为 EAC 式多重读取校验；1.9.1 新增独立 CD 播放模块，1.9.2 起 Intel 版同样支持；1.9.3 修复独立播放器的 UI/UX 与状态同步问题；1.10.0 新增正在播放条、分栏设置与播放菜单/快捷键；1.11.0 支持直读流式播放（无需系统挂载）、系统完成通知、右键菜单与 Intel 界面统一；1.12.0 新增安装提醒与 Homebrew 安装方式；1.12.1 修复自动更新把 DMG 当压缩包解压导致失败的问题。Intel / AppKit 版保留原生控件，并同步红色强调色。

---

## 系统要求

| 芯片 | 系统版本 | 安装包 | 界面 |
| --- | --- | --- | --- |
| Apple Silicon（M1–M4） | macOS 11 Big Sur 及以上 | `ExtractCD-1.12.1-arm64.dmg` | SwiftUI |
| Intel（2012 年及以后，支持 10.11 的机型） | macOS 10.11 El Capitan 及以上 | `ExtractCD-1.12.1-x86_64.dmg` | AppKit（Objective-C） |
| Intel | macOS 10.10 及更早 | ❌ | — |

两个包是**两个独立的 App**：ARM 版用 SwiftUI，Intel 版用 Objective-C + AppKit 重写，
因此 Intel 可以一直下探到 10.11；1.7.0 起两版的抓轨参数、标签、元数据编辑器与目录整理功能对齐；1.8.0 起 Secure 安全校验同步升级；1.9.1 新增的独立 CD 播放模块自 1.9.2 起两版都有（界面实现不同）。

## 功能

- **自动识别光驱与光盘**：启动后每 2.5 秒轮询一次，插入 CD 即自动列出曲目。
- **双抓取引擎**
  - `系统卷读取`：读取 macOS 挂载的 `cddafs` 卷（Finder 里能看到的那些 AIFF 音轨），稳定、免权限。
  - `直接访问光驱`：直接打开 `/dev/rdiskN`，用 CD 专用 ioctl 按 2352 字节读取音轨，
    并可通过 `DKIOCCDSETSPEED` 真正调整光驱转速；不需要卸载光盘。
  - `自动选择`：优先用系统卷；没有挂载时自动切到直读。
- **可调倍速**：1× / 2× / 4× / 8× / 16× / 24× / 32× / 48× / 最大。
  - 直读模式下通过 ioctl 设置光驱真实转速；若光驱拒绝该命令，自动退回“传输限速”，行为一致。
  - 卷模式下以传输限速实现（约 `倍速 × 176 KB/s`），同样能明显降低读盘噪音与速度。
- **Secure / Burst 两种质量模式**
  - Secure 采用 EAC 式安全读取：第一遍作为基准，之后整轨复读；不一致的块逐块重读，
    仍不一致再逐扇区重读，只有全部扇区一致才算通过。
  - 可选择 2 / 3 / 4 遍读取；严格模式下无法取得一致读取的曲目不会写出，避免“看起来成功”的坏轨。
  - Secure 会自动优先直读光驱；卷读取无法做扇区级校验，遇到卷读取会明确警告（严格模式直接拒绝）。
  - Burst 为快速单次读取；两种模式都有块级重试、CRC32/SHA1 与质量报告。
  - C2 / AccurateRip 目前未启用（见限制）。
- **抓取参数**：采样率（44.1 / 48 / 96 kHz）、位深（16 / 24 bit）、声道（源 / 单声道 / 立体声）、
  AAC 码率、峰值归一化、保留原始 WAV、读写偏移校正。
- **多种输出格式**（全部使用 macOS 原生 `afconvert` 编码器，无需安装 ffmpeg）
  AIFF · WAV · FLAC 无损 · ALAC 无损 · AAC 256k
- **标签与元数据**
  - 专辑、专辑艺术家、艺术家、年份、流派、作曲家、指挥、演奏者、厂牌、版权、ISRC、UPC/EAN、
    碟片编号、歌词；可从 MusicBrainz 一次填入。
  - FLAC 写入 Vorbis Comment 标签并可嵌入封面；CUE 与日志包含全部字段。
  - 可选按「艺术家 / 专辑」自动建目录；同名文件可跳过、覆盖或自动编号。
- **独立 CD 播放模块**：顶部栏音符按钮打开单独的播放窗口，不需要开始抓轨。
  - 曲目列表、上一首/下一首、播放/暂停、进度拖动、音量；点任意一行即可播放。
  - 优先播放 macOS 挂载的 cddafs 音轨；光盘未挂载时直接从光驱按扇区直读流式播放，不依赖 Finder 挂载。
  - 与抓轨模块解耦；支持曲目右键「播放这首 / 只抓这一首」和抓轨完成/失败系统通知（1.11.0 起）。
  - Apple Silicon 版 1.9.1 起提供，Intel AppKit 版 1.9.2 起提供。
  - 1.10.0 起：主窗口底部出现「正在播放」条，曲目行悬停可直接播放；独立播放窗口支持空格播放/暂停、⌘←/⌘→ 切歌，菜单栏新增「播放」菜单。
  - 1.10.0 起：Apple Silicon 版设置改为分栏偏好设置（通用 / 音频 / 质量与目录 / 抓取 / 更新）。
- **质量报告**：每首 PCM SHA1 / CRC32 / 安全校验结果 / 重读次数 / 读取遍数，汇总写入 `.log`。
- **自动更新**：在「设置」里可以开关自动检查更新；发现新版本可一键下载、替换并重启。
  更新只查询 GitHub Releases，不上传任何数据；会按芯片选择对应架构的 DMG。
- **两套原生界面**：Apple Silicon 用 SwiftUI，Intel 用 Objective-C + AppKit（支持 macOS 10.11+）。
- **演示模式**：没有光驱也能完整体验界面与抓取流程（输出为 12 秒模拟音频）。
- **硬件诊断**：菜单「文件 → 硬件诊断」（或 `--hwtest`）会打印光驱、TOC、倍速读写、
  音频读取的检测结果，方便排查“为什么没识别到光驱”。

深色外观：

![深色界面](docs/ui-dark.png)

Intel / AppKit 版（macOS 10.11+）：

![Intel AppKit 版](docs/legacy.png)

![空状态](docs/ui-empty.png)

---

## 下载与安装

### 方式一：Homebrew 安装（推荐）

一行命令安装（自动匹配 Apple Silicon / Intel 安装包）。Cask 装好后会自动清除 `com.apple.quarantine` 隔离标记，因此首次直接双击也不会被拦截：

```bash
brew install --cask guhong-gu/tap/extract-cd
```

升级与卸载：

```bash
brew upgrade --cask extract-cd
brew uninstall --cask extract-cd
```

> Homebrew 软件源仓库：[guhong-gu/homebrew-tap](https://github.com/guhong-gu/homebrew-tap)。

### 方式二：手动下载 DMG

| 芯片 | 安装包 |
| --- | --- |
| Apple Silicon（M1–M4） | `ExtractCD-1.12.1-arm64.dmg` |
| Intel | `ExtractCD-1.12.1-x86_64.dmg` |

打开 DMG，把 `Extract CD.app` 拖入 `Applications`，文件夹底部附有一份 `首次打开必读.txt`。

> **首次打开提醒**：本软件开源免费，未购买 Apple 付费 Developer ID 证书做公证，首次双击可能提示「无法验证开发者」。
> 任选一种方式放行即可：
> 1. **系统设置**：「系统设置 → 隐私与安全性 → 安全性」里点击「仍要打开」；
> 2. **终端命令**（最省事）：
>    ```bash
>    xattr -dr com.apple.quarantine "/Applications/Extract CD.app"
>    ```
> 软件内也有说明：顶部菜单「帮助 → 安装与权限说明…」可随时查看，并提供一键复制命令和直达权限设置按钮。
>
> **光驱直读权限**：如果使用「直接访问光驱」或「Secure」模式时提示权限不足，请在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中勾选「Extract CD」并重启软件。

## 快速开始

1. 打开 `Extract CD.app`（双击，或右键 → 打开）。
   因为是 ad-hoc 签名，从网络下载的副本首次打开时系统可能提示“无法验证开发者”，
   在 Finder 里右键 → 打开 即可。
2. 连接光驱，放入音乐 CD，等待左侧出现光盘与曲目列表。
3. 在底部选择倍速、在左侧选择输出格式与目标文件夹。
4. 勾选曲目（默认全选），点「开始抓取」。

默认输出位置：`~/Music/Extract CD`。

### 关于倍速

| 引擎 | 倍速的实现方式 | 说明 |
| --- | --- | --- |
| 直接访问光驱 | `DKIOCCDSETSPEED` 设置光驱转速 | 真正的硬件限速；驱动不接受时自动改为传输限速 |
| 系统卷读取 | 按目标速率节流复制 | 1× ≈ 176 KB/s，拖慢整体读取，降低噪音 |

> 1× 抓一张 60 分钟 CD 大约需要 60 分钟；16× 通常几分钟即可。老光驱或划痕盘建议 4×～8×，
> 既能降低噪音，也更容易一次读对。

---

## 从 XLD 借鉴的功能

[XLD](https://sourceforge.net/projects/xld/) 是 macOS 上功能最完整的抓轨工具之一。对照它的功能，我们加入了这些：

| XLD 功能 | 本项目的实现 |
| --- | --- |
| MusicBrainz / FreeDB 元数据检索 | ✅ MusicBrainz Disc ID + 专辑/艺术家/年份/流派/厂牌/UPC/逐曲标题 |
| 封面下载 | ✅ Cover Art Archive front-500，保存 `cover.jpg` 并可嵌入 FLAC |
| 读取偏移校正（Read Offset） | ✅ 直读模式支持手动填写采样偏移（正/负均可） |
| 文件名模板 | ✅ `%n` 曲号、`%N` 序号、`%t` 标题、`%a` 艺术家、`%A` 专辑 |
| 采样率 / 位深 / 声道 | ✅ 44.1/48/96 kHz、16/24 bit、单声道/立体声 |
| 标签写入 | ✅ FLAC Vorbis Comment、AIFF/WAV ID3v2.3 + 封面；ALAC/AAC 暂只写 CUE/日志 |
| 质量校验 | ✅ Secure EAC 式多遍读取、逐块/逐扇区重读、SHA1/CRC32；❌ C2 / AccurateRip |
| 目录结构 | ✅ 按艺术家/专辑建目录，跳过/覆盖/自动编号 |
| AccurateRip 校验 | ⏳ 暂未实现（需要与 AccurateRip 数据库达成授权/协议） |
| 预间隙 / HTOA / gap 检测 | ⏳ 暂未实现 |
| MP3 / Ogg / WavPack / TTA 等编码器 | ⏳ 目前使用系统 `afconvert`：AIFF/WAV/FLAC/ALAC/AAC |
| 批量转换、标签编辑、Cue 分割 | ⏳ 暂未实现 |

> 1.8.0 起，Apple Silicon 与 Intel 版的 Secure 都升级为多遍校验；Intel 版使用 2 遍读取，
> 更细的逐块/逐扇区重读由 Apple Silicon 版提供。

## Spotlight 搜不到 App？

从 1.5.0 起安装包里的 App 叫 **`Extract CD.app`**，所以搜「抓轨」「CD抓轨」「CDRipper」都能找到。

- 旧版安装的 `CDRipper.app` 没有被索引成中文名，请先从「应用程序」删除旧 App，再用 1.5.0 的 DMG 重新拖入；
- 如果仍搜不到，打开 App → 菜单「文件 → 修复 Spotlight 索引」，或手动执行：

```bash
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Extract CD (CDRipper).app"
mdimport "/Applications/Extract CD (CDRipper).app"
```

## 自动更新

- 首次启动后会在后台检查一次（每天最多一次），只有发现新版本时才提示，不会自动安装。
- 会根据当前芯片自动选择对应的 DMG（arm64 / x86_64），不会装错架构。
- 下载时设置面板会显示实时进度；GitHub API 限流（403）等情况会给出明确提示。
- 点击右上角齿轮打开「设置」，可以：
  - 开关「自动检查更新」
  - 手动「检查更新」
  - 发现新版本后「下载并安装」——下载到临时目录、校验版本、替换 App 并自动重启
  - 查看更新说明或打开发布页
- 更新源固定为 `github.com/guhong-gu/extract-cd` 的 Releases；只使用 HTTPS，不发送任何用户数据。
- 如果 App 所在目录不可写（例如装在了系统级目录），会提示改为手动拖入。

![设置与更新](docs/settings.png)

## 硬件诊断

菜单「文件 → 硬件诊断」会把结果写进抓轨日志，内容包括：

- 检测到的光驱型号、BSD 节点（如 `disk4`）、是否有光盘
- 是否能打开 `/dev/rdiskN`
- TOC 读取结果（每轨 LBA、时长、音频/数据）
- 依次尝试 4× / 8× / 16× / 最大 并回读光驱报告的速度
- 从第一首音频轨读取 4 个扇区，确认数据是否正常

命令行等价用法：

```bash
./dist/CDRipper.app/Contents/MacOS/CDRipper --hwtest
```

如果这里显示「未检测到光驱」，而系统中确实有光驱，请先确认光驱在
「系统信息 → USB / SATA」中可见，或换一根线/接口再试。

---

## 命令行参数

```bash
BIN=./dist/CDRipper.app/Contents/MacOS/CDRipper

$BIN --probe                 # 打印光驱 / 挂载 / 光盘信息后退出
$BIN --hwtest                # 硬件诊断
$BIN --toc-test              # 用合成数据校验 TOC 解析
$BIN --version-test          # 校验版本比较逻辑
$BIN --check-update          # 检查 GitHub 最新版本（可加 --current-version 1.0.0 模拟旧版本）
$BIN --demo                  # 启动即加载演示光盘
$BIN --snapshot out.png --demo --appearance light   # 渲染一张界面截图
$BIN --selftest /tmp/out --format flac              # 无光驱自检：演示引擎，检查编码/CUE/日志
$BIN --selftest-volume /tmp/out2                    # 无光驱自检：卷读取引擎
$BIN --selftest-player /tmp/out3                    # 无光驱自检：CD 播放模块（播放/暂停/切歌/进度）
```

`--selftest*` 会在目标目录生成音频与 CUE/日志，用于验证整条流水线是否正常。

---

## 从源码构建

构建机需要 macOS 14+ 与 Xcode 15+ 命令行工具（`xcrun swiftc`、`clang`、`afconvert`、`iconutil`）。
产物是 Universal 2：arm64 切片最低 macOS 11.0，x86_64 切片最低 macOS 10.15。

> 仓库暂未启用 CI：GitHub 托管的 macOS runner 需要付费额度，请在本地构建。

```bash
git clone https://github.com/guhong-gu/extract-cd.git
cd extract-cd

./build.sh            # 同时构建两个 DMG
./build.sh arm64      # SwiftUI 版（macOS 11.0+）
./build.sh x86_64     # AppKit 兼容版（macOS 10.11+）

# 产物：
# dist/CDRipper-<版本>-arm64.dmg
# dist/CDRipper-<版本>-x86_64.dmg
```

arm64 用 `swiftc` 编译 `Sources/App`；x86_64 用 `clang -fobjc-arc` 编译 `Sources/Legacy`，
两者共用 `Sources/CSD` 里的 C 光驱层。

构建脚本会分别编译两个架构的 C 底层（IOKit / CD ioctl）与 Swift/ObjC 应用，做 ad-hoc 签名。
打 DMG 时如果安装了 [dmgbuild](https://github.com/dmgbuild/dmgbuild)（`python3 -m pip install --target .build/pylibs dmgbuild`），
会生成带背景图、图标布局和卷图标的美化 DMG；没有安装则回退为带 Applications 快捷方式的普通 DMG。

美化 DMG 的背景图由 `tools/make_dmg_background.swift` 生成，App 图标由 `tools/make_icon.swift` 生成（石墨 + 银色光盘 + 蓝色点缀）。

重新生成图标：

```bash
swift -module-cache-path .build/modulecache \
      -Xcc -fmodules-cache-path=.build/modulecache \
      tools/make_icon.swift .build/icon/icon_1024.png

# 1024 PNG → .iconset → .icns
mkdir -p .build/AppIcon.iconset
for pair in "16 16x16" "32 16x16@2x" "32 32x32" "64 32x32@2x" \
            "128 128x128" "256 128x128@2x" "256 256x256" "512 256x256@2x" \
            "512 512x512" "1024 512x512@2x"; do
    set -- $pair
    sips -z "$1" "$1" .build/icon/icon_1024.png \
         --out ".build/AppIcon.iconset/icon_$2.png" >/dev/null
done
iconutil -c icns .build/AppIcon.iconset -o Support/AppIcon.icns
```

### 目录结构

```
.
├── build.sh                    # 一键构建（两个架构的 DMG）
├── Sources/
│   ├── CSD/                    # C 底层：光驱枚举、TOC、倍速、音频读数
│   │   ├── cd_drive.h
│   │   └── cd_drive.c
│   ├── Legacy/                 # Objective-C + AppKit（Intel，10.11+）
│   │   ├── main.m
│   │   ├── CDAppDelegate.m
│   │   ├── CDMainController.m
│   │   ├── CDPlayer.m          # CD 播放模块
│   │   ├── CDPlayerWindowController.m   # CD 播放窗口
│   │   ├── CDScanner.m
│   │   ├── CDRipper.m
│   │   └── CDUpdateManager.m
│   └── App/                    # Swift / SwiftUI（arm64）
│       ├── main.swift          # 入口、菜单、快照、CLI
│       ├── AppModel.swift      # 界面状态与动作
│       ├── Scanner.swift       # 光驱 / cddafs 挂载 / CD-Text
│       ├── Hardware.swift      # C 接口封装、进程调用、弹出光盘
│       ├── Ripper.swift        # 抓取引擎（直读 / 卷 / 演示）
│       ├── Encoder.swift       # afconvert、SHA1、CUE/LOG
│       ├── Diagnostics.swift   # 硬件诊断
│       ├── Models.swift        # 数据模型
│       ├── DemoData.swift      # 演示光盘
│       └── UI/                 # 界面
├── Support/Info.plist
├── tools/make_icon.swift
└── docs/                       # 截图
```

---

## 技术说明

- **识别光盘**：枚举 IOKit 中的 `IOCompactDiscServices` / `IODVDServices`，通过子节点
  `IOMedia` 取得 BSD 名（如 `disk4`）；音频 CD 还会以 `cddafs` 挂载在 `/Volumes/...`，
  通过 `getmntinfo` 识别并读取 AIFF 音轨。
- **读 TOC**：读取 `IOCDMedia` 的 `"TOC"` 属性（`CDTOC` 结构，含 A0/A1/A2 描述符），
  把 M:S:F 转成 LBA，得到每轨起始扇区与时长；控制位 bit2 用于区分音频轨/数据轨。
- **两套界面**：ARM 版是 SwiftUI（`Sources/App`），Intel 版是 Objective-C + AppKit（`Sources/Legacy`），
  共用 C 层；两版都实现了自动更新与抓取日志。
- **读音频**：`/dev/rdiskN` 上的 `DKIOCCDREAD`，`sectorType = kCDSectorTypeCDDA`、
  `sectorArea = kCDSectorAreaUser`，每扇区 2352 字节；CD 音频为大端 16bit，写入 WAV 时转换为小端。
- **倍速**：`DKIOCCDSETSPEED`（参数按 KB/s，1× = 176 KB/s），失败时尝试按“倍速”单位再设一次，
  仍失败则由上层用传输限速兜底。
- **编码**：`afconvert`（AudioToolbox），无损格式均为 44.1kHz / 16bit / 立体声。
- **校验**：抓取时同时计算 PCM 的 SHA1（卷模式从 AIFF 的 `SSND` 块中提取 PCM），写入日志。

---

## 已知限制

- 只处理**音频 CD**（CD-DA）；纯数据 CD 会提示“这张光盘没有音频轨”。
- 未实现 **AccurateRip** 校验和 **C2 逐字节错误位图**；Secure 通过多遍读取、
  逐块/逐扇区重读和 SHA1 对比替代，但无法保证“压盘级 bit-perfect”。
- 不主动 flush 光驱缓存；部分光驱可能对同一坏块返回缓存数据。EAC 的 cache defeat/驱动特性数据库尚未接入。
- 已经支持读取偏移校正、CD-Text、MusicBrainz/Cover Art Archive 元数据与封面。
- Apple Silicon 最低 **macOS 11 Big Sur**（SwiftUI 版）；Intel 最低 **macOS 10.11 El Capitan**（AppKit 版）。
  macOS 10.10 及更早不再支持（当前 Xcode 工具链对 ARC 的最低部署目标限制）。
- Intel 版使用 AppKit，界面细节与 ARM 版不完全一致（原生控件、无 SwiftUI 动画），功能一致。
- 自动更新下载的是 GitHub Release 里对应架构的 DMG；升级后 App 仍是 ad-hoc 签名。
- 部分把光驱设置为“忽略”的光盘不会出现在 Finder，但直读模式依然可用。

---

## 反馈与贡献

欢迎提 [Issue](https://github.com/guhong-gu/extract-cd/issues) 反馈光驱型号、macOS 版本和诊断日志
（菜单「文件 → 硬件诊断」）；也欢迎 Pull Request。
提交前建议先跑一遍 `./build.sh`、`--toc-test`、`--selftest` 和 `--selftest-secure`。

---

## 许可证

本项目基于 [MIT License](LICENSE) 开源。

仅用于抓取自己拥有合法使用权的音乐光盘。
