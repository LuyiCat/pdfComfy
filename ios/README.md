# PDFCraft for iPad

原生 iPadOS 阅读与批注版，使用 SwiftUI、PDFKit 和 PencilKit。它与仓库中的 Next.js/Tauri 桌面端相互独立。

## 环境

- Xcode 16 或更新版本（已在 Xcode 27 / iOS 27 模拟器验证）
- iPadOS 17.0+
- 仅 iPad（`TARGETED_DEVICE_FAMILY = 2`）
- 工程由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成

```bash
brew install xcodegen
cd ios
xcodegen generate
open PDFCraft.xcodeproj
```

选择 `PDFCraft` Scheme 和任意 iPad 模拟器运行。

## 安装到自己的 iPad

1. 用 Xcode 打开 `PDFCraft.xcodeproj`。
2. 在 target `PDFCraft` → **Signing & Capabilities** 中选择你的 Team。
3. 如果 `com.pdfcraft.ipad` 已被占用，把 **Bundle Identifier** 改成你自己的唯一标识，例如 `com.yourname.pdfcraft`。
4. 连接 iPad，选择设备并运行。首次安装后，在 iPad 的 **设置 → 通用 → VPN 与设备管理** 中信任开发者证书。

免费 Apple ID 的签名通常 7 天后需要重新构建安装。本项目不包含自动签名证书、描述文件或付费开发者能力。

## 使用

- **导入**：点右上角 `+`，从“文件”选择 PDF；也可以在其他 App 中选择“在 PDFCraft 中打开”。
- **管理**：搜索、排序、重命名、分享、查看信息或删除。删除前会二次确认。
- **阅读**：上下翻页、双指缩放、跳页、查看缩略图/目录、搜索全文。
- **Apple Pencil**：钢笔、荧光笔、矢量橡皮擦、颜色和粗细。所有画布固定为 `PKCanvasView.drawingPolicy = .pencilOnly`。
- **手指**：用于翻页、滚动、缩放和操作控件；只有 Apple Pencil 能产生笔迹。
- **文字**：选择“文字”工具后点按页面，输入多行文字；再次点按已有文字可编辑，拖动可移动，编辑面板中可删除。
- **保存**：笔迹和文字自动保存；撤销/重做按完整笔画或文字操作记录。
- **导出**：生成带标准 Ink / FreeText 注释的 PDF 副本，并通过系统分享面板存储到“文件”或发送给其他 App。

## 文件与隐私

App 数据位于其沙盒的 **Application Support/PDFCraft**：

```text
Documents/       原始 PDF（以文档 UUID 命名，不会被批注改写）
Annotations/     每份文档的 PencilKit 数据与文字 JSON
Thumbnails/      文档封面缓存
library.json     书库索引与阅读进度
```

`Annotations/*.json.bak` 和 `library.json.bak` 是上一份完整版本。索引和批注采用临时文件 + 替换的原子写入。主文件损坏而备份可读时，会先把损坏文件保留为 `*.corrupt-<UUID>.json`，再恢复主文件；若两份都不可读，则进入只读保护，避免覆盖原数据。删除文档会删除原文、批注、备份和缓存。

核心功能不联网，不包含广告、统计或文档上传 SDK。`UIFileSharingEnabled` 允许在“文件”App 中查看 App 的 Documents 目录；书库和批注实际位于 Application Support，普通“文件”App 不直接展示，需要时可通过 Xcode 的 Devices and Simulators 导出 App 容器。

## 测试

```bash
./scripts/verify_ipad.sh
```

也可以指定模拟器：

```bash
IPAD_SIMULATOR='iPad Pro 13-inch (M5)' ./scripts/verify_ipad.sh
```

测试包括：

- PDF 导入、重名、搜索、重命名、删除与索引恢复
- 原文字节和 SHA-256 不变
- 文字/笔迹历史、多页隔离与原子保存
- 0/90/180/270 度页面坐标转换
- 标准 Ink/FreeText 导出、书签与原注释保留
- 所有绘制模式始终为 `.pencilOnly`
- 书库、阅读、搜索、目录、文字输入、重启和分享面板的 UI 走查

UI 测试的 `-pdfcraft-reset-library` 只用于隔离测试数据；正常启动不会清空书库。系统文件选择器测试在某些模拟器配置下可能标记为 skipped，这不等于“从文件导入”已经通过，需要按下方清单人工复核。

2026-12-15 在 Xcode 27 / iPadOS 27 模拟器的最终结果：18 个核心单元测试通过；11 个 UI 测试中 10 个通过、1 个系统文件选择器用例 skipped；额外的横竖屏控件检查通过；Release 模拟器和未签名的通用 iOS 设备目标均构建成功。这里的结果不包含真机 Pencil、手掌或内存表现。

界面截图见 [`Screenshots/`](Screenshots/)：书库、文字批注、iPad mini / 13 英寸检查器及 11 英寸横竖屏。

## 真机发布前必须复核

当前开发环境没有连接实体 iPad 和 Apple Pencil，以下项目**没有**被模拟器证明：

1. Apple Pencil 压感、倾斜、低延迟和快速连笔。
2. 手掌接触时的防误画、单指翻页和双指缩放。
3. 长时间书写、橡皮擦、工具切换和撤销的手感。
4. 实体设备上的后台恢复、内存压力和大文档连续翻页。
5. “文件”App、微信/邮件等第三方 App 的导入与“存储到文件”导出。
6. 你自己的开发者账号、Bundle ID、签名和上架资料。

建议至少在 iPad mini、11 英寸和 13 英寸设备上检查横竖屏、分屏/台前调度和键盘遮挡。

## 当前首版边界

- 不包含格式转换、OCR、压缩、合并、拆分、页面整理、签名、iCloud 同步或多人协作。
- 阅读使用 PDFKit 纵向单页翻页；不同 PDFKit/iOS 版本对页面覆盖层的创建、复用和手势行为可能不同，发布前需在目标系统版本上复核。连续滚动可作为后续体验优化。
- 新增文字使用 PDFKit FreeText 注释；原有 PDF 注释会显示并保留，但首版不编辑它们。
- 导出的 Ink 注释以矢量中心线和近似线宽保存，不逐点复刻压感；App 内保留原始 PencilKit 数据以继续编辑。
