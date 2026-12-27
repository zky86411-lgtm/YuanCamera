# 源（YuanCamera）

专为 **iPhone 16e** 打造的极简理光风相机 App —— 绕过苹果自带相机的过度锐化与暴力 HDR，使用 **Bayer RAW 原生采集 + Core Image / Metal GPU 胶片渲染管线**，配合 **苹果液态玻璃感（Liquid Glass）** 界面，直出「安静、暖调、真实、有呼吸感」的扫街与氛围感人像。

> **零本地空间占用**：不需要在 Mac 上安装 10+ GB 的 Xcode，本项目已内置 **GitHub Actions 云端自动编译**，免费生成可安装的 `YuanCamera-Unsigned.ipa`。

---

## 核心特性

- **双拍摄模式**
  - `RAW`（默认）：直读 **12MP 原始 Bayer RAW**，`CIRAWFilter` 显式关闭锐化与强局部色调映射（`sharpnessAmount = 0` / `detailAmount = 0` / `contrastAmount = 0` / `localToneMapAmount = 0`）。
  - `48MP`：高解析融合兜底模式，适合极暗夜景或大风光拍摄。
  - `DNG` 开关：开启后保存成片的同时将原始 DNG 原片写入系统相册。
- **内置 4 套 33×33×33 专业 `.cube` 预设**
  - **安静暖调（Quiet Warm）**：理光 GR 正片感，压制荧光绿、高光微暖、暗部沉静。
  - **克制负片（Real Neg）**：柔和低反差，微青暗调，适合阴天和街景。
  - **暖调人像（Warm Portrait）**：保护亚洲肤色通透不发黄，奶油高光过渡。
  - **静谧黑白（Quiet Mono）**：橙滤镜加权银盐黑白，人像干净、天空建筑更有层次。
- **实时与成片一致的胶片管线**：3D-LUT 热导入 + 曝光补偿（默认 `-0.3 EV`）+ 理光二维白平衡偏移（`A/B` & `G/M`）+ 黑柔高光光晕 + 有机胶片颗粒。
- **理光风操控**：`26 / 35 / 40 / 52 mm` 一键焦段、点按对焦测光、手动估焦（Zone Focus）、音量键实体快门（iOS 17.2+）。
- **外部 `.cube` 热导入**：在手机「文件」App 中选择任意标准 3D `.cube` 滤镜即可导入并永久保存，**调新滤镜不需要重新云端编译**。

---

## 0 GB 安装教程（GitHub 云端打包 → Sideloadly 装机）

### 第一步：推送代码到你自己的 GitHub 仓库

1. 在 GitHub 上新建一个**空仓库**（名称比如 `YuanCamera`，选 Private 或 Public 都可以；Private 每月免费 macOS 构建时长约 200 分钟，Public 免费无限）。
2. 在 Mac 终端里执行：

```bash
cd /Users/shangshang/.gemini/antigravity/scratch/YuanCamera
git remote add origin https://github.com/你的用户名/YuanCamera.git
git branch -M main
git push -u origin main
```

### 第二步：下载云端打包好的 `.ipa`

1. 打开你的 GitHub 仓库页面，点击顶部 **Actions**。
2. 等待 **Build Unsigned IPA** 变成绿色对勾（大约 3~6 分钟）。
3. 点进该次构建，在底部 **Artifacts** 区域下载 **`YuanCamera-Unsigned-IPA`**，解压得到 `YuanCamera-Unsigned.ipa`。

### 第三步：用 Sideloadly 签装进 iPhone 16e

1. 在 Mac 上下载安装免费轻量的 **[Sideloadly](https://sideloadly.io/)**（仅几十 MB）。
2. 用数据线将 iPhone 16e 连接 Mac，解锁手机并点「信任此电脑」。
3. 打开 Sideloadly，把 `YuanCamera-Unsigned.ipa` 拖进去，填入你的普通免费 Apple ID（仅用于向苹果申请 7 天个人开发签名，不会被上传至本项目仓库），点击 **Start**。
4. 安装完成后，在 iPhone 上操作：
   - `设置 → 通用 → VPN 与设备管理` → 点你的 Apple ID → **信任**；
   - 如果弹出需要开发者模式：`设置 → 隐私与安全性 → 开发者模式` → 开启并重启手机。
5. 回到桌面打开 **「源」**，授予相机与相册权限，即可开拍！

---

## 如何热导入外部 `.cube` 滤镜

1. 把网上的 `.cube` 文件保存到 iPhone 的「文件」App。
2. 打开「源」，点右上角 **`+`**（或展开右下角调色台后点 **`导入 .cube`**）。
3. 选中 `.cube` 文件即可立即生效并自动保存，重启 App 依然保留；长按自定义预设卡片可删除。

> **关于 7 天签名续期**：使用免费 Apple ID 签名时，每 7 天需要把手机连一次 Mac 点一下 Sideloadly 刷新（不会丢照片和已导入的 LUT）。如果你嫌麻烦，后续也可以配合 **SideStore** 实现手机端 Wi-Fi 自动续签。
