# AGENT.md — PDFCraft 仓库 Agent 与 Git 工作规范

> 本文件适用于本仓库的人类维护者和全部 Agent。开始任务前先阅读本文件、可能存在的 `AGENTS.md`，以及目标目录中的更具体说明。
> 核心原则：**聚焦当前任务、保护用户文档和既有数据、只报告真实验证结果；`main` 保持可构建，平台差异在各自工程内表达。**

## 1. 仓库与产品边界

本仓库是 **PDFCraft**，远端仓库名为 `pdfComfy`。当前包含三条交付路径：

| 路径 | 技术栈 | 主要目录 |
|---|---|---|
| Web 工具站 | Next.js、React、TypeScript、PDF.js、WASM | `src/`、`public/`、`messages/` |
| 桌面端 | Tauri 2 + Rust 外壳 + 同一 Web 前端 | `src-tauri/` |
| iPad 原生阅读与批注版 | SwiftUI、PDFKit、PencilKit | `ios/` |

- 产品名统一写作 **PDFCraft**；不要照搬其他项目的 PhotoComfy、PhotoCraft、Android 或共享 Rust 引擎规则。
- 本仓库没有 Android 工程，也没有 `crates/` 共享图像引擎。不得凭空创建相关规范、命令或长期分支。
- 任务涉及哪个端，就只修改该端及必要的共享配置。不得借 iPad 任务重写 Web/Tauri，也不得借 Web 任务改变 iPad 的批注、存储或输入策略。
- `src/` 是 Web 与 Tauri 共用的前端。修改它时必须同时评估 Web 和 Tauri 的影响；无法确认时至少构建受影响的两端。
- 保留现有目录、包名、Bundle ID 和历史资源，不为了命名偏好做无关迁移。
- 不上传用户 PDF、个人文件、测试导出物、密钥或本机 Agent 会话记录。

### 1.1 iPad 原生版的明确约束

- 工程：`ios/PDFCraft.xcodeproj`；工程生成定义：`ios/project.yml`；最低 iPadOS 17.0，`TARGETED_DEVICE_FAMILY = 2`，当前只支持 iPad。
- 不得用屏幕尺寸、分辨率或方向推断设备类型来放宽输入策略；如果未来增加 iPhone，必须用 `UIDevice.userInterfaceIdiom` 判断并单独定义功能边界。
- **钢笔、荧光笔、橡皮擦等绘制工具只能由 Apple Pencil 驱动。** 所有 `PKCanvasView` 创建和配置路径必须保持 `drawingPolicy = .pencilOnly`，禁止 `.anyInput`、允许手指绘制的开关或随系统设置放开限制的分支。
- 手指和手掌用于翻页、滚动、缩放及工具栏操作；文字对象仍允许手指或 Pencil 选择、拖动和编辑。不要把“仅笔绘制”扩大成禁止所有文字和页面交互。
- 页面坐标统一通过 `PageCoordinateMapper` 和 PDFKit 变换矩阵处理。修改旋转、缩放或覆盖层逻辑后，必须验证 0/90/180/270 度及多页隔离。
- 原 PDF 不可被批注流程改写。自有笔迹和文字存入 `Annotations/<document-id>.json`，导出时在副本上生成标准 Ink/FreeText 注释。
- 批注、书库索引和阅读进度使用原子写入及 `.bak` 恢复。主文件与备份均不可读时必须保持写入锁定，禁止用空数据覆盖；不得为了让测试通过而删除这层保护。
- PDFKit 覆盖层的挂载、复用和离屏保存属于高风险区域。修改后至少验证已有笔迹恢复、快速翻页、撤销/重做和后台保存。
- 真机 Apple Pencil 压感、倾斜、手掌防误触、连笔和续航不能由模拟器或单元测试证明。没有实际真机验证时必须明确写“未验证”。

### 1.2 版本与发布现状

- 当前版本字段并未统一：`package.json` 和 `src-tauri/tauri.conf.json` 为 `0.1.0`，iOS `MARKETING_VERSION` 为 `1.0.0`、构建号为 `1`。不得擅自宣称它们属于同一发布版本线，也不得在普通功能提交中统一改版本。
- 修改版本号、构建号、签名身份或发布配置前，必须确认本次发布范围。
- 默认只进行本地构建和测试，**不归档上传 App Store Connect、不提交审核、不创建 tag、不发布 GitHub Release**。只有仓库所有者对当前任务明确要求时才执行这些操作。
- 不上传或提交签名证书、描述文件、provisioning profile、密钥、密码、访问令牌、keystore、`.asc` 等敏感材料。
- 现有 `.github/workflows/release.yml` 会在 “Build Tauri” 工作流成功后由 `workflow_run` 触发，并生成日期加提交哈希的 tag/Release；`deploy.yml` 和 `docker-publish.yml` 也会响应 `main` 推送。推送前必须检查这些触发条件，避免在未获授权时意外发布、部署或推送镜像。

## 2. Git 核心原则

- `main` 是唯一长期分支和远端默认分支。
- 不建立长期存在的 `develop`、`release`、`ios-dev`、`web-dev`、`desktop-dev` 或 hotfix 分支。
- 小而明确、已完成必要验证的改动可直接提交到本地 `main`，随后普通推送。
- 高风险改动可使用本地临时分支 `local/<short-topic>`，完成并验证后合入 `main`、删除分支。临时分支默认不推送。
- 远端长期只保留 `main`；不以 Pull Request 作为个人开发的必经流程。
- 不把明知无法构建、包含调试残留或只用于跨设备同步的 WIP 提交推送到 `main`。
- 禁止 force-push、改写已推送历史、移动已发布 tag，以及用 `reset --hard`、`clean` 或机械 `ours/theirs` 丢弃未确认的工作。

### 2.1 远端地址

- 指定远端仓库：`https://github.com/LuyiCat/pdfComfy.git`
- 等价 SSH 地址：`git@github.com:LuyiCat/pdfComfy.git`
- `origin` 应指向该仓库；不得擅自改指其他仓库或新增无关 remote。HTTPS 网络不可用时，可使用上述等价 SSH 地址。

### 2.2 多设备、多 Agent 同步

GitHub `origin/main` 是共享事实来源。任何本地目录、worktree、会话摘要或未推送修改都不是其他设备可直接获取的最新版本。

开始工作前：

```sh
git status --short --branch
git remote --verbose
git fetch origin
git rev-list --left-right --count origin/main...main
```

- 只有工作区干净时才执行 `git pull --rebase origin main`。
- 有未提交或未跟踪文件时，先判断是否属于其他任务；不得直接 pull、stash、清理、覆盖或提交。
- 每个 Agent 只处理一个边界清楚的任务，避免同时修改同一文件。
- `AGENT.md`、`package.json`、`package-lock.json`、`src-tauri/Cargo.lock`、`ios/project.yml`、`ios/PDFCraft.xcodeproj/project.pbxproj`、工作流和版本配置属于共享文件；同一时刻只由一个任务修改。
- 一个 worktree 同一时刻只由一个 Agent 使用；不要把 worktree 放在 iCloud、网盘或同步挂载目录中。
- 完成可独立验证的原子提交后及时推送，不积累多个无关主题。
- 推送前再次 fetch。远端前进时，只 rebase 自己尚未推送的提交；rebase 后若代码变化，重新执行受影响的最小验证。
- 推送被拒绝时重新 fetch、rebase、检查冲突并普通推送，禁止强制推送。
- 自动生成文件由对应任务一次性生成并提交，避免多设备重复生成和互相覆盖。

### 2.3 任务交接

任务结束时必须报告：

1. 最终提交哈希及是否已推送到 `origin/main`；
2. 实际修改的文件，以及未提交、未跟踪或有意忽略的内容；
3. 实际运行的验证命令和结果；
4. 未完成事项、已知失败和后续任务的文件边界。

只有已推送的提交、tag 和 Release 能被其他设备直接获取。本地截图、日志、stash、临时分支和会话记录不会自动同步。确需转移未完成工作时，先审查 patch 或 bundle，确认不含密钥、个人 PDF 和隐私数据。

## 3. 提交与历史

提交信息使用 Conventional Commits：

```text
<type>(<scope>): <subject>
```

常用 `type`：`feat`、`fix`、`refactor`、`perf`、`test`、`build`、`ci`、`docs`、`style`、`chore`。

常用 `scope`：`web`、`desktop`、`ios`、`library`、`reader`、`annotations`、`export`、`deps`、`packaging`、`release`。

示例：

```text
feat(ios): restore drawings when pages appear
fix(ios): prevent deleted text drafts from reappearing
fix(reader): save the final page after rapid navigation
test(ios): cover corrupted annotation backup recovery
build(ios): update iPad project settings
docs: add repository agent workflow
```

要求：

- 一个提交只表达一个逻辑变化，并尽量可独立构建和审查。
- `subject` 使用简洁的英文祈使句，不以句号结尾。
- 不把无关格式化、全仓库重构、依赖更新、生成产物或调试输出混入功能提交。
- 修改 `ios/project.yml` 后，运行 XcodeGen 重新生成并一起提交 `project.pbxproj`。
- UI 行为变化应在交付说明中记录操作验证路径；只有需要留存证据时才附截图。
- 若一次推送只是同步文档或初始化历史，且不应触发仓库现有自动发布/部署，可在提交正文加入 `[skip ci]`；功能改动不得用它逃避必要验证。

## 4. 最小必要验证

只验证本次改动实际影响的范围。测试用于证明当前修改，不用于展示工作量，也不用于重复证明上游已有功能。

| 改动类型 | 必要验证 | 不应额外执行 |
|---|---|---|
| 文档、规范、注释 | 阅读实际 diff，`git diff --check` | Web/Tauri/iOS 全量构建 |
| iOS 工程配置、资源或本地化 | 构建 iOS 模拟器目标；涉及工程生成时先重新生成 | 全部 Web 测试、Tauri 打包 |
| iPad 单一功能 | 构建并运行对应模拟器，复现本次操作路径；有直接覆盖的现有测试时运行定向测试 | 全部 150+ Web 测试文件、无关桌面构建 |
| iPad 存储、坐标或导出 | 运行对应 XCTest 定向测试，并验证相关 UI 路径 | 无关转换工具测试 |
| Web 共享组件或工具 | 目标测试文件、必要的 lint/类型检查和 Web 构建 | 全部 iOS UI 测试 |
| Tauri 外壳或 Rust 入口 | `cargo check`/对应 Tauri 构建及本次启动路径 | 无关 PDF 工具测试 |
| 发布 | 仅本次发布平台的打包、签名和安装/启动冒烟验证 | 自动补跑全仓库、性能或模糊测试 |

### 4.1 常用命令

Web 定向验证：

```sh
npm ci
npm test -- src/__tests__/<affected-test-file>
npm run lint
npm run build
```

Tauri 桌面构建：

```sh
npm run build
npx tauri build --ci --config src-tauri/tauri.ci.conf.json
```

iPad 核心测试：

```sh
xcodebuild test \
  -project ios/PDFCraft.xcodeproj \
  -scheme PDFCraft \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' \
  -derivedDataPath /tmp/pdfcraft-dd \
  CODE_SIGNING_ALLOWED=NO \
  -only-testing:PDFCraftTests
```

iPad 指定 UI 测试：

```sh
xcodebuild test \
  -project ios/PDFCraft.xcodeproj \
  -scheme PDFCraft \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' \
  -derivedDataPath /tmp/pdfcraft-dd \
  CODE_SIGNING_ALLOWED=NO \
  -only-testing:PDFCraftUITests/PDFCraftUITests/<test-name>
```

修改 `project.yml` 后：

```sh
xcodegen generate --spec ios/project.yml --project ios
```

不要机械执行以上全部命令。编译成功不等于功能已验证；模拟器通过不等于真机 Pencil、手掌、文件 App 或内存表现已通过。

### 4.2 新增测试的边界

默认优先在现有测试文件中增加确定、快速、无网络、无外部语料的定向回归。只有当自动化明显比重复手工验证更可靠时才新增测试；不为凑覆盖率新增测试框架、快照矩阵、性能基准或多设备矩阵。

与本次改动无关的既有失败，记录证据后保持原状，不扩大修复范围；不得跳过、删除或重写失败测试来制造通过。

## 5. 文件与生成物

必须忽略或清理：

- `node_modules/`、`.next/`、`out/`、`dist/`、`coverage/`、`src-tauri/target/`；
- Xcode `DerivedData/`、`build/`、`xcuserdata/`、`*.xcuserstate`；
- `.env` 及除明确示例外的环境配置；
- 密钥、证书、provisioning profile、keystore、令牌和个人隐私文件；
- 根目录临时 PDF、ZIP、日志、`scratch/`、`.trae/` 本地 Agent 记录；
- `*.ipa`、`*.xcarchive`、APK、DMG 等发布包，除非所有者明确要求将某个发布素材纳入版本控制。

可以提交：

- `package-lock.json`、`src-tauri/Cargo.lock` 等可复现依赖锁定文件；
- `ios/PDFCraftTests/Fixtures/` 中专门用于测试的小型 PDF；
- `ios/Screenshots/` 中已经整理、用于交付证据的模拟器截图；普通临时截图仍放在 `/tmp`；
- 源码明确依赖且许可证允许随仓库分发的字体、WASM、PDF.js 资源。

删除文档时，应同时处理原文、批注主文件及 `.bak`、缩略图和在途缓存，避免已删除文件重新写回。

## 6. 危险操作与确认

以下操作必须先获得仓库所有者明确同意：

- 删除远端分支或 tag；
- force-push、改写已发布历史或移动 tag；
- 创建并推送正式 tag、发布或覆盖 GitHub Release；
- 修改签名、secrets、GitHub Environments、发布权限或替换发布账号；
- 触发可能产生费用的服务或批量部署；
- 批量删除 worktree、未提交修改、未跟踪文件或本地备份；
- 添加本规范之外的新 remote。

App Store Connect 上传、TestFlight、提交审核和正式发布不属于日常自动流程；即使其他项目的 Agent 规范授权“更新后直接上传”，在本仓库也不适用。

## 7. 完成前检查

```sh
git status
git diff --check
git diff --stat
git log --oneline origin/main..HEAD
```

然后：

1. 审查实际暂存内容，确认没有个人 PDF、ZIP、密钥、构建产物、Xcode 用户状态和 `.trae/` 会话记录；
2. 确认提交信息、范围和文档与实际实现一致；
3. 只报告实际运行的验证，不夸大平台覆盖；
4. fetch 并处理远端更新后，使用普通 `git push origin main`；
5. 推送后核对远端提交哈希。若 `main` 因本次改动失败，应尽快修复；无法快速修复时用 `git revert`，不得改写远端历史。

本文件自身的修改也应遵守以上规则：完成后检查仓库中是否仍有与实际目录、远端、测试命令或发布流程矛盾的说明，并在交付报告中指出需要同步的内容。
