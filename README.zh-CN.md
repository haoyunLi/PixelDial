# PixelDial

[English](README.md) · **简体中文**

PixelDial 是 Apple Silicon Mac 的双语菜单栏显示器工具。可以单独调节每块屏幕的亮度和 HiDPI 缩放，也可以把一块屏设为参照，用 iPhone 帮另一块屏校色，或校正鼠标跨过两屏接缝时的落点。

## 亮度和 HiDPI

<p><img src="docs/screenshots/menu.png" width="354" alt="PixelDial 菜单栏面板，显示独立亮度滑块、DDC/CI 硬件背光、HiDPI 渲染尺寸及双屏校色入口"></p>

从面板顶部选择显示器。开始测量前，可以在「双屏校色」核对参照屏和调整屏。亮度滑块会标明当前使用系统背光、DDC/CI 硬件背光还是软件调暗。部分显示器需要在机身菜单中打开 DDC/CI。

「显示缩放」列出系统提供的分辨率和刷新率，同时显示桌面实际渲染的像素尺寸。外接屏还可以试用自定义 2× HiDPI 镜像。切换后有 15 秒确认，超时会恢复。自定义镜像使用 macOS 私有接口，可用模式取决于系统和显示器。

## 双屏校色

| 目视对照 | iPhone 测量 |
| --- | --- |
| <img src="docs/screenshots/compare.png" width="405" alt="调整屏窗口中的白场、灰阶、彩色色块、独立亮度和冷暖滑块"> | <img src="docs/screenshots/iphone.png" width="440" alt="iPhone 双屏比色窗口显示两张带定位码的验收色表，以及黄色 ICC 测量进度"> |

- **目视匹配**　选择调整屏和参照屏，点「对照样张」。两屏会显示相同的白场、灰阶和彩色块，可在调整屏一侧微调冷暖或亮度。
- **九色自动校正**　点「多色测量」，让 iPhone 后置镜头同时看到两张样卡。应用先测两遍估计拍摄波动，再试调和复测，最多三轮。只有平均色差改善、其他颜色与灰阶亮度都在容差内，才保留这轮设置。
- **黄色专属 ICC**　点「制作黄色 ICC…」。应用用 12 种黄色拟合调整屏的局部颜色变换，再用另外 12 种颜色交换位置验收，其中包括品红和灰阶。小幅手持移动或改变距离时，应用逐帧跟踪方码并调整取样区域。验收通过后只为调整屏启用新描述文件，可以恢复原 ICC。
- **单灰取样**　也可以导入同框照片，手动点选两块屏的灰块，做一次整体 RGB 微调。

自动校色保留背光与软件亮度设置。表里的色差是同一台相机测出的 RGB 通道占比差，用于判断两屏是否更接近。绝对亮度、色温和标准 ΔE 需要校色仪测量。ICC 功能支持部分 RGB 矩阵／色调曲线型原始描述文件，显示效果也取决于应用的色彩管理。

<p><img src="docs/screenshots/report.png" width="440" alt="黄色 ICC 验收示例，列出黄色、品红、灰阶和对照色在原 ICC 与候选 ICC 下的色差及变化"></p>

验收窗口先显示是否保留描述文件。逐行看「变化」列，例如 −1.74 表示该色块与参照屏的色差缩小了 1.74 个百分点。点「查看测量定格」可以回看最后一帧。

## 鼠标跨屏对齐

<p><img src="docs/screenshots/seam.png" width="400" alt="iPhone 接缝对齐窗口，可选择自动匹配界面大小、拍摄接缝或导入照片"></p>

两块横向相邻的屏幕高度或缩放不同时，鼠标可能从接缝另一边的不同高度出现。点「iPhone 测接缝…」，让上下两对方码同框。识别稳定后，PixelDial 调整 macOS 的屏幕排列，也可同时匹配界面大小。结果窗口和菜单栏都提供撤销入口。

以上截图来自应用的原生界面，显示器名称、设置和验收读数均为演示数据。iPhone 取景示例使用应用生成的色表。

## 界面语言

打开面板右上角的「更多操作」，进入「语言 / Language」，可选简体中文、English 或跟随系统。回到面板，点击「重新打开以应用语言」。偏好会保存在这台 Mac 上，首次启动默认为简体中文。

## 构建与运行

需要 Apple Silicon Mac、macOS 14 或更高版本，以及包含 Swift 5.9 或更高版本的 Xcode 命令行工具。在项目根目录运行以下命令。

```sh
./script/build_and_run.sh --build
open dist/PixelDial.app
```

生成的 app 可放入「应用程序」。点击菜单栏显示器图标打开面板，从右上角更多菜单可设置登录时启动。iPhone 实拍需要可用于 Mac 连续互通相机的 iPhone，并允许 PixelDial 使用相机。采样在 Mac 本地处理。

运行 `swift test` 可验证曲线、色卡识别、ICC 转换和跨屏几何计算。在已登录的桌面运行 `dist/PixelDial.app/Contents/MacOS/PixelDial --read-displays` 可在本机查看各屏的显示模式和背光通道。

## 第三方组件

DDC/CI 后端随项目从 m1ddc 源码编译，上游 MIT 许可证保存在仓库和应用资源目录中。[m1ddc 源码](https://github.com/waydabber/m1ddc/tree/13d3c78010cf0d6e04cbfd5875cf55c2eaa2d5c7) · [上游许可证](Vendor/m1ddc/LICENSE)

自定义 HiDPI 镜像的模式验证参考了 Crisp 的实现。[Crisp 模式验证源码](https://github.com/didriksg/Crisp/blob/6ee198eaa02862f2485c97d94160ff9c87ae0991/scripts/mirror-hidpi-probe.swift)
