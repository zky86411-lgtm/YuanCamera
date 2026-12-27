# 源（YuanCamera）V1 工程规格书

> 项目目录：`/Users/shangshang/.gemini/antigravity/scratch/YuanCamera`  
> 桌面显示名：`源`  
> 目标设备：iPhone 16e（48MP 单摄 26mm f/1.6 + 2x 52mm 无损裁切 + A18 芯片）

---

### ① 背景与目标

- **核心问题**：iPhone 16e 硬件底子扎实，但系统自带相机默认强开 Smart HDR 5 与锐化，导致暗部发灰、边缘刺眼，与「安静、暖调、真实、有呼吸感」的理光风格扫街与氛围感人像相悖。
- **技术目标**：绕过过度计算摄影，使用 **Bayer RAW 原生采集 + `CIRAWFilter` 零锐化解码 + Core Image / Metal GPU 胶片渲染管线**，在取景与成片上保持同一套色彩渲染。
- **UI 目标**：纯黑沉浸取景 + **苹果液态玻璃感（Liquid Glass）**悬浮交互（iOS 26 原生 `glassEffect` + iOS 17/18 `.ultraThinMaterial` 镜面高光细描边兼容层）。
- **构建方式**：本地 **0 GB Xcode 占用**，通过 GitHub Actions 云端 macOS Runner 自动运行测试并打包无签名 `YuanCamera-Unsigned.ipa`，用户使用 Sideloadly / AltServer 签名装入 iPhone 16e。

---

### ② 改动范围与禁改边界

- **项目文件清单**：
  - `docs/specs/quietcam-v1.md`：本规格书
  - `project.yml`：XcodeGen 工程定义（零第三方依赖）
  - `.github/workflows/build-ipa.yml`：云端测试与无签名 `.ipa` 打包流水线
  - `Scripts/generate_assets.py`：生成 4 套 33×33×33 标准 `.cube` 3D LUT
  - `Scripts/generate_icon.swift`：生成 1024×1024 液态玻璃感「源」App Icon
  - `Resources/LUTs/*.cube`：内置 4 套理光/胶片预设 LUT
  - `Resources/Assets.xcassets/`：AppIcon 资源集
  - `Sources/Core/`：`FocalLength.swift`、`FilmRecipe.swift`、`CubeLUTParser.swift`（纯 Swift，无 UIKit 依赖）
  - `Sources/Render/`：`FilmShaders.metal`、`LUTStore.swift`、`FilmPipeline.swift`
  - `Sources/Camera/`：`CameraEngine.swift`
  - `Sources/UI/`：`GlassSurface.swift`、`MetalPreviewView.swift`、`CameraView.swift`
  - `Sources/App/`：`YuanCameraApp.swift`
  - `Tests/YuanCameraTests.swift`：核心逻辑与 LUT 解析单元测试
  - `README.md`：零基础推送 GitHub → 下载 `.ipa` → Sideloadly 安装指南
- **严禁事项与 V1 边界**：
  - 严禁在本机安装 Xcode、Homebrew 工具或改动系统环境；
  - 严禁提交任何 Apple ID、密码或签名私钥；
  - V1 不做视频录制、云同步、账号体系与独立修图相册模块。

---

### ③ 详细设计与接口契约

1. **双拍摄模式**
   - `pureRAW`（默认 `RAW`）：采集原生 12MP Bayer RAW（DNG），`CIRAWFilter` 显式关闭锐化（`sharpnessAmount = 0`、`detailAmount = 0`、`contrastAmount = 0`、`localToneMapAmount = 0`），仅保留极轻彩噪抑制。
   - `fusionSafe`（`48MP`）：切换至高分辨率/系统融合管线（iPhone 16e 最高 48MP），保证暗光夜景与大场景解析力。
   - 支持开关 `saveDNG`，开启时同时将原始 DNG 写入系统相册。
2. **焦段与理光风操控**
   - 四档等效焦段：`26mm`（1x）、`35mm`、`40mm`（GR3x 黄金焦段）、`52mm`（2x）；
   - 独立曝光补偿拨盘（默认 `-0.3 EV`，范围 `-2.0...2.0`）；
   - 二维白平衡偏移格（`A-B` 暖冷 / `G-M` 绿品红）；
   - 点按对焦 + 手动估焦（Zone Focus）滑块 + 实体音量键快门（iOS 17.2+）。
3. **渲染管线与预设**
   - 流程：线性解码 → 焦段裁切 → 白平衡偏移 → 影调曲线 → 3D-LUT（`.cube`）混合 → 克制黑柔高光光晕 → 亮暗自适应有机胶片颗粒；
   - 内置 4 套 LUT：`QuietWarm`（安静暖调）、`RealNeg`（克制负片）、`WarmPortrait`（暖调人像）、`QuietMono`（静谧黑白）；
   - 支持通过系统“文件” App 热导入任意外部 `.cube` 文件并持久化于沙盒 `Documents/LUTs/`，无需重新编译。

---

### ④ 边界条件与异常处理

- 相机/相册权限被拒时显示液态玻璃引导页并提供跳转系统设置入口；
- 当前镜头不支持 Bayer RAW 时自动降级至融合模式并提示；
- 导入非法/损坏 `.cube` 时严格校验尺寸与数值并弹窗报错，不污染当前预设；
- RAW 解码与渲染导出在后台串行队列执行，避免连拍 OOM。

---

### ⑤ 验收标准与验证方式

1. 本地生成 4 套 33×33×33 `.cube` 与 1024×1024 PNG 图标，尺寸与字节数校验通过；
2. 本地 `swiftc` 独立编译运行 `Sources/Core/*.swift` 测试全部通过；
3. GitHub Actions `macos-latest` 执行 `xcodegen generate` → `xcodebuild test` → 打包 `YuanCamera-Unsigned.ipa` 成功；
4. 真机 Sideloadly 安装后实时取景流畅，拍照保存成片（及可选 DNG），外部 `.cube` 热导入重启保留。

---

### ⑥ 风险与未决项

- 免费 Apple ID 签名需每 7 天续签一次（可配合 SideStore 实现无线续签）；
- GitHub 私有仓库每月免费 macOS 构建时长有限（公有仓库免费无限）；
- V1 内置 `.cube` 基于色彩科学数学建模，装机实拍后可再针对 iPhone 16e 实拍样张微调。
