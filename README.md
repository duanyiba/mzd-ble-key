# 蓝牙车钥匙 · 本地控车工程

0.2.12（build 14，[GitHub Actions 构建 #38](https://github.com/duanyiba/mzd-ble-key/actions/runs/52924579189) 的 GitHub-hosted `macos-26`（arm64，runner `GitHub Actions 1000000476`）/ Xcode 26.6 全流程通过，已编译完整 iOS 工程、运行 iPhone Air 模拟器 UI 测试并生成未签名 IPA；[Release v0.2.12](https://github.com/duanyiba/mzd-ble-key/releases/tag/v0.2.12)。尚未做真机安装和实车验证）：修正 0.2.11 单图标“门锁”圆形锁屏小组件仍像打开后备箱的问题——门锁图标由打开的前车门 `car.side.front.open.fill` 改为方向盘 `steeringwheel`；尾门继续使用打开的车尾 `car.side.rear.open.fill`；0.2.11 的系统圆形底板与细圆环、原矩形双按钮“车辆锁屏操作”均保持不变。

0.2.11（build 13，[GitHub Actions 构建 #36](https://github.com/duanyiba/mzd-ble-key/actions/runs/52911189899) 的 GitHub-hosted `macos-26`（arm64，runner `GitHub Actions 1000000473`）/ Xcode 26.6 全流程通过，已编译完整 iOS 工程、运行 iPhone Air 模拟器 UI 测试并生成未签名 IPA；[Release v0.2.11](https://github.com/duanyiba/mzd-ble-key/releases/tag/v0.2.11)。尚未做真机安装和实车验证）：修复 0.2.10 两个单图标圆形锁屏小组件在部分 iOS 版本上只显示图标、没有圆形背景的问题——现在以 `AccessoryWidgetBackground()` 加细圆环显示系统圆形底板；门锁图标改为打开的车门 `car.side.front.open.fill`，尾门图标改为打开的车尾 `car.side.rear.open.fill`；原矩形双按钮“车辆锁屏操作”保持不变。

0.2.10（build 12，[GitHub Actions 构建 #35](https://github.com/duanyiba/mzd-ble-key/actions/runs/52901045292) 的 GitHub-hosted `macos-26`（arm64，runner `GitHub Actions 1000000472`）/ Xcode 26.6 全流程通过，已编译完整 iOS 工程、运行 iPhone Air 模拟器 UI 测试并生成未签名 IPA；[Release v0.2.10](https://github.com/duanyiba/mzd-ble-key/releases/tag/v0.2.10)。尚未做真机安装和实车验证）：在保留 0.2.9 矩形双按钮“车辆锁屏操作”的基础上，新增两个可分别添加的单个圆形锁屏小组件 **门锁**（WidgetKit `.accessoryCircular`，只显示 `lock.fill` 门锁图标）和 **尾门**（`.accessoryCircular`，只显示 `car.fill` 图标）；两者分别调用 **切换上锁** 与 **切换后备箱** 后台动作，不显示实时车辆状态。添加路径：长按锁定屏幕 → 自定义 → 锁定屏幕 → 小组件栏位“＋”→ 蓝牙车钥匙 → 分别选择“门锁”“尾门”或原有“车辆锁屏操作”。

0.2.9（build 11，[GitHub Actions 构建 #34](https://github.com/duanyiba/mzd-ble-key/actions/runs/52894582167) 的 GitHub-hosted `macos-26`（arm64，runner `GitHub Actions 1000000471`）/ Xcode 26.6 全流程通过，已编译完整 iOS 工程、运行 iPhone Air 模拟器 UI 测试并生成未签名 IPA；[Release v0.2.9](https://github.com/duanyiba/mzd-ble-key/releases/tag/v0.2.9)。尚未做真机安装和实车验证）：新增可直接放在锁定屏幕的矩形小组件 **车辆锁屏操作**（WidgetKit `.accessoryRectangular`），同一个小组件内提供 **切换上锁** 和 **切换后备箱** 两个可点按按钮；它们复用现有后台动作策略，只显示固定操作按钮，不显示实时车辆状态。iOS 18 及以上原有的两个独立锁屏 / 控制中心控制项，以及七个快捷指令均保留。锁屏小组件需要手动添加：长按锁定屏幕 → 自定义 → 锁定屏幕 → 小组件栏位“＋”→ 蓝牙车钥匙 → 车辆锁屏操作。

0.2.8（build 10，[GitHub Actions 构建 #33](https://github.com/duanyiba/mzd-ble-key/actions/runs/52866113638) 的 GitHub-hosted `macos-26`（arm64，runner `GitHub Actions 1000000469`）/ Xcode 26.6 全流程通过，已编译完整 iOS 工程、运行 iPhone Air 模拟器 UI 测试并生成未签名 IPA；[Release v0.2.8](https://github.com/duanyiba/mzd-ble-key/releases/tag/v0.2.8)。尚未做真机安装和实车验证）：后台快捷入口从 3 个增加到 7 个，新增 **切换上锁、打开后备箱、关闭后备箱、切换后备箱**。“切换上锁”只使用当前后台会话 15 秒以内收到的车辆状态报告：报告低四位为 0 时请求开锁，非 0 时请求上锁；没有报告或报告过期时报告“未发送”，不会猜方向。原协议只有一个后备箱控制指令 `83 00`，所以“打开后备箱 / 关闭后备箱 / 切换后备箱”发送的是同一条指令，结果文案会注明“发送切换指令”；只有车辆固件把该指令实现为状态切换时，连续运行同一个“切换后备箱”才会交替开关，关闭还要求车辆具备电动尾门。iOS 18 起可在锁屏或控制中心直接添加本 App 的“切换上锁”“切换后备箱”控制项（按钮，不是实时状态显示），其他入口仍通过系统“快捷指令”控件或 App 快捷指令使用。设置页通知按钮改为随系统权限显示对应文案：未决定时申请权限，已拒绝或已允许时跳转系统设置，回到前台时自动刷新；App 在前台时也会显示结果横幅。通知只用于反馈，权限开关不影响蓝牙控车是否执行。本版已在 GitHub Actions 通过协议编解码、绑定导入、连接策略、入口路由与后台策略测试，完成完整 iOS 工程 / 模拟器编译、iPhone Air 绑定导入与小组件链接 UI 测试及设备 IPA 打包；真机签名安装和实车验证仍待进行，详见下文及 Release 说明。

0.2.7（build 9，历史版本）：桌面小组件改为点按后请求一次后台开锁、上锁或后备箱控制，不打开 App、不增加业务确认弹窗；新增三个 App 快捷指令，可通过系统“快捷指令”控件放到锁屏。首次使用须先在 App 内完成绑定和车辆鉴权，让 App 记住车辆。每个后台请求最多 25 秒，仅使用已有连接或记住的车辆直连，不扫描、不自动重试车辆操作；请求不排队，实际提交后至少冷却 2 秒。最近结果保存在本机，可自行开启结果通知。系统要求的面容 ID、触控 ID 或密码验证仍须完成。[云端检查 #16](https://github.com/duanyiba/mzd-ble-key/actions/runs/45040349834) 已全部通过，包括实际桌面中号小组件的后台入口 UI 测试；用户重签安装、锁屏入口和实车行为仍待验证。

0.2.6（build 8，历史版本）：修复系统恢复的连接没有接入前台查找补救流程的问题。恢复连接超时后先等待旧连接释放，再补一次限时查找（最多 12 秒）；不无限重复恢复。首页直接显示恢复、服务发现、获取鉴权挑战、提交鉴权及具体失败原因，避免仅凭“车辆已连接”误认为已经可以控车。连接或释放期间暂停“查找绑定车辆”，释放中显示“等待连接释放”，仍可主动断开。当时的小组件打开 App 后确认操作；0.2.7 的新小组件已改用下文的后台操作流程，旧 URL 入口仍保留确认流程。

0.2.5（build 7）：打开或切回 App 时优先连接记住的车辆，无法恢复或连接失败时再限时查找，不再每次都先扫描。每次连接仍重新完成车辆鉴权，不自动执行开锁、启动等动作。本版直接连接流程尚待用户车辆上的实际验证。

0.2.4（build 6）：默认开启“打开 App 自动连接”。打开 App 或回到前台时自动查找已保存车辆，扫描最长 12 秒，连接后仍须完成车辆鉴权；与“断线后自动尝试重连”分别设置。主动断开后停止本次自动连接，下次打开 App 再尝试。自动连接不会执行任何控车动作。同时统一主控、状态和设置图标的尺寸比例，并随系统字体缩放。本版自动连接尚未完成用户车辆上的实车验证。

用户已反馈 0.2.3 安装后可用，后续反馈 0.2.4 每次打开仍会先扫描，并反馈 0.2.5 在车旁提示“恢复连接超时”。0.2.5 增加优先连接记住的车辆，0.2.6 补齐系统恢复连接超时后的查找流程；这些用户反馈不代表全部控车功能、异常场景或本版修复已完成实车验证。

0.2.3（build 5）：增加深蓝底、青色与白色汽车钥匙图标，接入 AppIcon 资源目录，补齐 iPhone 桌面、设置、搜索和通知所需尺寸。

0.2.2（build 4）：针对真实 iPhone Air 上“文件可见但点选后无反应”的反馈，改用 UIKit 文件复制导入及代理回调，串行处理面板关闭、读取和反馈；增加用户主动粘贴绑定 JSON/XML 的独立入口。粘贴内容遮蔽显示，不自动读取剪贴板；取消或退出会清空临时内容。首页按可用高度调整按钮大小，提高深色模式下的可读性，保留所有操作首屏可达和大字体滚动。原设备上的文件选择问题尚不能仅凭编译判定已解决，需更新后确认。

0.2.1（build 3）调整：文件选择器允许选择通用文件，再按内容校验 JSON/plist，避免文件提供方没有正确标记类型时绑定文件变灰。首页采用紧凑蓝牙状态和两列四行按钮（七项控车操作及刷新）；连接、绑定、诊断集中到右上角“设置”。普通字号针对小屏竖屏布局；放大字体或横屏时保留滚动。导入结果使用提示框显示。

这是针对已绑定 TBox6 车辆的独立 iOS 客户端源码，最低支持 iOS 16。已接入本地绑定导入、蓝牙扫描与连接、车辆鉴权、开锁、上锁、启动、熄火、后备箱控制、升窗和降窗，以及有限自动重连和诊断导出。界面不包含会员到期弹窗；使用已有车辆绑定完成鉴权，不创建或更改车辆授权。所有车辆动作仅由用户主动触发；连接、靠近和重连不会自动执行动作。

2026-11-20：已分析可解密的原 App，并用用户实际偏好文件中的绑定资料离线核对已采集会话：鉴权吻合，三条指令依次为“解锁 → 上锁 → 解锁”，校验均通过。此结果只验证已有报文与算法的一致性，没有验证新会话或车辆物理动作。工程中不附带用户真实密钥、偏好文件或蓝牙抓包。

**初版已于 2026-11-21 完成云端 Swift 测试、模拟器和真机编译，生成未签名 IPA。云端验证记录见 analysis/云端构建验证.json；用户对 0.2.3 的使用反馈见上方说明。** 构建通过不能证明蓝牙稳定性或车辆物理动作。`analysis/` 中旧文档是此前阶段记录，其中“原程序仍加密”“尚未还原协议”等内容已被后续进展更新。

## Windows 用户：在自己的云端 macOS 构建

工程附带 GitHub Actions 工作流 `.github/workflows/build-ios.yml`。向 `main` 分支推送 App、小组件、Xcode 工程、测试、构建脚本、此工作流或 `.gitattributes` 的变更时自动构建，也保留手动运行入口。它使用 macOS 构建机，运行合成协议、绑定解析、连接策略、入口路由和后台请求策略测试，以及模拟器检查，最后生成**未签名 IPA**。流程不需要 Apple 账号、证书、车辆绑定或 GitHub 自定义 secrets；模拟器 UI 测试使用本地临时签名，真机 IPA 不签名。[GitHub 工作流触发说明](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)

1. 在自己的 GitHub 账号建立私有仓库，把本工程的内容放在仓库根目录：`VehicleBLE.xcodeproj`、`VehicleBLE/`、`VehicleBLEWidget/`、`Tests/`、`scripts/`、`.github/`、`.gitattributes`、`.gitignore` 和本 README。注意包含以点开头的 `.github` 目录；不要把整个工作目录或车辆资料上传。
2. 将工程提交到 `main` 分支后，在 **Actions → Build unsigned iOS app** 查看自动启动的构建。也可点 **Run workflow** 手动重跑；工作流必须位于仓库默认分支才会出现该入口。如果默认分支不是 `main`，请相应调整工作流的 `push.branches`。[GitHub 手动运行说明](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow)
3. 等待各步骤成功后，在该运行页面的 **Artifacts** 下载 `VehicleBLE-unsigned-运行编号`。其中有 `VehicleBLE-unsigned.ipa`、SHA-256 校验文件及 Xcode/SDK 构建信息。Actions 产物保留 7 天；0.2.9 的已核验 IPA 和校验文件已发布到 [GitHub Release v0.2.9](https://github.com/duanyiba/mzd-ble-key/releases/tag/v0.2.9)。
4. 未签名 IPA 不能直接装进普通 iPhone。需要在自己的签名环境中完成签名和描述文件配置，再安装测试；下节给出 Mac/Xcode 路径。云端编译解决的是没有本地 Mac 的编译问题，签名仍是后续步骤。

也可在已经建立并上传源码的仓库中使用 GitHub CLI 手动触发和查看进度：

```powershell
gh workflow run build-ios.yml
gh run watch
```

GitHub Actions workflow 默认使用官方 `macos-26-intel` runner；0.2.9 发布验证构建 #34 通过 `workflow_dispatch` 选择 GitHub-hosted `macos-26`（arm64 原生模拟器），在 `GitHub Actions 1000000471`、Xcode 26.6 / Build version 17F113 上整个工作流全部通过并包含 iPhone Air 模拟器 UI 测试。`workflow_dispatch` 仍可选择 `macos-26-intel` 或 `macos-15-intel` 作为备用；本版前几轮 Intel 软件模拟器曾出现 SpringBoard 辅助功能服务失联或崩溃重启，录屏抽帧确认小组件菜单实际已显示，因此只调整 UI 测试以兼容 iOS 26 编辑模式，未弱化持久化、后台入口或未发送断言。工作流保留 120 分钟总超时和 UI 步骤 60 分钟超时。私有仓库运行会使用账号 Actions 额度，超额可能计费；实际 Xcode / SDK 版本写入构建信息。[GitHub runner 说明](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)

## 有 Mac 后：编译、签名和安装

安装完整 Xcode 及 iOS SDK，在终端进入本工程目录：

```bash
bash Tests/run-codec-tests.sh
bash scripts/check-build.sh
bash scripts/build-unsigned.sh
```

第一步运行不含真实车辆资料的协议合成用例；第二步检查模拟器目标编译；第三步使用 `iphoneos` SDK 构建真机 `.app`，将其放入 `Payload/VehicleBLE.app` 后打包到 `build/UnsignedExport/VehicleBLE-unsigned.ipa`。这里关闭签名，没有生成可安装的分发包。模拟器编译不验证真实蓝牙。

直接真机调试：用 Xcode 打开 `VehicleBLE.xcodeproj`，在项目的 **Build Settings** 设置自己的 `VEHICLEBLE_BUNDLE_ID`，App 与小组件分别使用该标识及其 `.widget` 子标识。在 `VehicleBLE` 和 `VehicleBLEWidget` 两个 target 的 **Signing & Capabilities** 选择同一个开发团队，连接 iPhone、启用 Developer Mode，选择该手机后运行。使用独立 Bundle ID，不覆盖原 App。[Apple 真机分发与安装说明](https://developer.apple.com/documentation/Xcode/distributing-your-app-to-registered-devices)

需要已签名 IPA 时，先用 Xcode 的 Archive / Distribute App 选择适合自己设备的导出方式，取得该 Xcode 版本生成的 `ExportOptions.plist`，再运行：

```bash
TEAM_ID=ABCDE12345 BUNDLE_ID=com.yourname.vehicleble \
  bash scripts/build-ipa.sh /绝对路径/ExportOptions.plist
```

脚本使用自动签名，归档位于 `build/VehicleBLE.xcarchive`，导出位于 `build/Export`。开发或 Ad Hoc 真机分发需要适用的签名证书及私钥、匹配的 App ID/描述文件，且目标 iPhone 的设备标识（UDID）必须注册并包含在相应描述文件中；Ad Hoc 还需具备对应 Apple Developer Program 资格。证书和私钥留在自己的签名环境，无需交给此工程或云端无签名工作流。[Apple Ad Hoc 描述文件要求](https://developer.apple.com/help/account/provisioning-profiles/create-an-ad-hoc-provisioning-profile/)

0.2.7 的 IPA 包含 `PlugIns/VehicleBLEWidget.appex`。安装或重新签名时应保留并签名这个扩展，同时处理主 App；保留两者不同的 Bundle Identifier，并分别配置匹配的描述文件。构建脚本通过共享 `VEHICLEBLE_BUNDLE_ID` 设置标识基数，避免把两个目标覆盖为同一个标识。本工程不需要 App Groups 或 Keychain Sharing；车辆绑定只由主 App 访问。主 App 的签名与描述文件仍须正确匹配，才能正常使用自己的 Keychain。

## 导入绑定并使用

安装后，点 **导入绑定文件**，从 iPhone 文件选择器选取原 App 的偏好 `plist`，或只含允许字段的 `binding.json`。JSON 使用 `format_version` 为整数 `1`、`bt_code` 为 32 位十六进制字符串、`dev_name` 为十进制设备标识字符串，`car_role` 可选。设备标识建议写为字符串，避免 JSON 工具的大整数精度损失。不要把真实字段填进源码或测试数据。

App 仅提取蓝牙密钥、设备标识和可选车辆角色，持久化到此 iPhone 的 Keychain；不导入原账号登录资料，不通过 iCloud Keychain 同步，也不将密钥或业务报文写入诊断。原始导入文件仍由用户保管，导入不会自动删除它。**移除本机绑定**会删除本 App 保存的绑定并断开连接。

记住的蓝牙设备标识只用于再次连接，并与当前车辆资料关联。更换或移除车辆资料时会清除这项记忆，避免沿用上一辆车的连接目标。记住车辆不代表已通过本次鉴权；每次重新连接仍执行完整鉴权，所有车辆动作仍须用户主动发起。

在停车状态、车旁能够观察门锁时首次验证：

1. 允许蓝牙权限，导入车辆资料。设置中的 **打开 App 自动连接** 默认开启，之后打开 App 或回到前台会先连接记住的车辆；没有车辆记忆、无法恢复或连接失败时，才查找与所保存资料匹配的车辆，查找最长 12 秒。也可在设置手动点 **查找绑定车辆**。
2. 自动连接时等待车辆鉴权完成；手动查找时点匹配设备连接。扫描匹配或 GATT 连接成功均不等于鉴权完成。
3. 分别验证 **开锁** 和 **上锁**，每次等待响应并核对实际门锁。协议回包不等于物理动作已完成；操作超时后先查看车辆状态，再决定是否再次操作。
4. 检查断线重连、主动断开、关闭自动重连、手机蓝牙开关、离车返回和前后台切换。若需排查，生成诊断文件后检查内容再分享。

车辆操作一次只允许一个请求，等待写入确认与匹配回包，不在超时后自动重发动作。“打开 App 自动连接”负责打开或返回前台时先连接记住的车辆、必要时再查找；“断线后自动尝试重连”只面向选定设备，最多连续尝试 5 次。主动断开会停止本次自动连接并取消重连，但保留车辆记忆，下次打开 App 时仍按开关设置处理。两种自动连接都不会执行开锁、启动等车辆动作。系统后台执行与恢复由 iOS 管理，不能保证 App 常驻、强制退出后恢复或任何情况下无缝重连。[Apple Core Bluetooth 后台说明](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html)

0.2.7 已通过 Xcode 26.3 / iOS SDK 26.2 的模拟器与未签名真机包构建、384 项协议检查及附加命令/时长校验、153 项绑定导入检查、59 个自动连接场景（266 项断言）、79 项 URL 检查，以及使用生产后台策略的 41 个场景（173 项断言）。iPhone Air UI 测试包含真实 SpringBoard 安装中号小组件，依次点击三个按钮，确认 App 不进入前台、主 App 保存“未发送”结果；首个操作从已终止的 App 开始。测试使用合成绑定，不能证明真实蓝牙或车辆动作。中号桌面组件与小号图库预览已目视复核，小号实际桌面交互未单独验证。仍需在授权车辆旁验证用户重签安装、快捷指令、锁屏入口、前后台切换、超时及连续点按。若鉴权失败或收到异常响应，应保留诊断、检查车辆资料与协议，不直接重复发送控制请求。

## 桌面小组件、快捷指令与锁屏

本版后台操作入口按安装包实际生成的 App Intent 元数据要求 iOS 17.2 或更高版本；0.2.9 的锁屏矩形小组件和 0.2.10 新增、0.2.11 修复圆形底板、0.2.12 改为方向盘与打开尾门图标的锁屏圆形小组件同样属于后台操作入口。iOS 18 及以上还可使用本 App 的独立控制项，锁屏底部的系统“快捷指令”控件需要 iOS 18 或更高版本。主 App 仍支持 iOS 16，后台入口已在 iOS 26.2 模拟器测试，其他系统版本未逐一验证。先打开 App，导入绑定、允许蓝牙，并在车旁至少成功连接和鉴权一次。更换或移除绑定后需重新完成这一步。未记住当前车辆时，后台请求会报告未发送，不会自行扫描寻找车辆。

添加桌面小组件：长按主屏幕空白处，进入编辑并选择添加小组件，找到 **蓝牙车钥匙 → 车辆后台操作**，选择小号或中号后添加。两个尺寸均有 **开锁、上锁、后备箱控制**，每次点按请求一次后台操作。[Apple 添加小组件说明](https://support.apple.com/zh-cn/118610)

从 0.2.6 更新后，先移除桌面上的旧小组件再重新添加，避免系统继续使用旧版打开 App 的布局。沿用原签名身份和 App 标识覆盖安装，保留并签名 Widget 扩展。

创建快捷指令：打开系统 **快捷指令** App，点 **＋ → 添加操作**，搜索“蓝牙车钥匙”，从 **车辆开锁、车辆上锁、切换上锁、后备箱控制、打开后备箱、关闭后备箱、切换后备箱** 七项中选择，为快捷指令命名并保存。运行保存项即可请求对应操作，无需添加“打开 App”步骤。覆盖安装新版后，请先打开一次 App 以更新快捷指令列表；旧版已保存的“车辆开锁 / 车辆上锁 / 后备箱控制”快捷指令继续可用，新操作需要重新添加。[Apple 创建快捷指令说明](https://support.apple.com/zh-cn/guide/shortcuts/-apd84c576f8c/ios)

添加到锁屏（四种方式，按系统版本和需要选择）：

- **锁屏圆形小组件（0.2.10 新增、0.2.11 修复圆形底板与尾门图标、0.2.12 将门锁改为方向盘，单个图标）**：长按锁定屏幕，进入 **自定义 → 锁定屏幕**；在小组件栏位点 **＋**，选择“蓝牙车钥匙”的 **门锁** 或 **尾门** 圆形小组件，再点 **完成**。两者各只有一个图标和一个 `Button(intent:)`：门锁为方向盘 `steeringwheel`（切换上锁），尾门为打开的车尾 `car.side.rear.open.fill`（切换后备箱）；两者均带 `AccessoryWidgetBackground()` 圆形底板和细圆环；均为固定操作按钮，不显示实时状态，也不会自动修改你的锁屏布局，需要手动添加。覆盖安装 0.2.12 后，请先打开 App，再把旧的门锁 / 尾门小组件移除后重新添加，避免系统继续显示 0.2.11 的旧图标。
- **锁屏矩形小组件（0.2.9 起，保留的双按钮版本）**：同一入口选择“蓝牙车钥匙”的 **车辆锁屏操作**，同屏显示 **切换上锁** 和 **切换后备箱**。0.2.10、0.2.11 和 0.2.12 均未移除或改动该组件；如果系统仍缓存旧版，可移除后重新添加。
- **iOS 18 及以上，直接添加本 App 控件**：长按锁定屏幕，进入 **自定义 → 锁定屏幕**；移除底部一个现有控件，点 **＋**，在控件库中选择“蓝牙车钥匙”的 **切换上锁** 或 **切换后备箱**，再点 **完成**。这两个是点按即发送一次请求的按钮，不会显示实时门锁或尾门状态，也不代表自动把控件加到了你的锁屏，需要手动添加。控制中心同样可按系统步骤添加这两个控制项。
- **通过系统“快捷指令”控件（可选用七项中的任意一项）**：先在“快捷指令”App 保存好快捷指令，再长按锁定屏幕，进入 **自定义 → 锁定屏幕**；移除底部一个现有控件，点 **＋**，选系统的 **快捷指令** 控件，点它并选择刚保存的快捷指令，最后点 **完成**。底部两个位置可分别配置不同操作；具体名称随 iOS 版本变化。

[Apple 锁屏自定义说明](https://support.apple.com/zh-cn/guide/iphone/iph4d0e6c351/26/ios/26)、[Apple 快捷指令控制项说明](https://support.apple.com/zh-cn/121131)

这些入口使用同一后台请求流程，不主动打开主 App，也没有额外的控车确认弹窗。操作要求系统身份验证；手机锁定时按系统提示完成面容 ID、触控 ID 或密码验证，不能绕过。请在能够观察车辆的位置点按。“打开后备箱”“关闭后备箱”只是用户入口名称：已还原的协议只有一条后备箱控制指令，三个后备箱入口发送的字节完全相同，车辆是否按下一次状态切换来执行由车辆固件决定，因此不能保证“打开”一定打开、“关闭”一定关闭。

后台请求从主 App 接收后最多等待 25 秒。已有可用连接时复用连接，否则只尝试一次连接记住的车辆，并完成鉴权和状态检查；不扫描、不重试连接、不重发车辆指令。同一时间只处理一个请求，重复点按不排队；在同一 App 进程内，车辆指令实际提交后至少 2 秒才接受下一次后台请求。系统可能更早终止执行，不能保证冷启动、强制退出后或任何后台状态都能完成操作，也不承诺 App 常驻。

在 App **设置 → 小组件与快捷指令** 查看本机最近结果和时间。通知按钮会显示系统当前权限状态：尚未决定时点按会弹出系统授权；已拒绝时显示 **前往系统设置开启通知** 并跳转到本 App 的系统设置页；已允许时显示 **管理系统通知设置** 并可跳转。iOS 不允许 App 在已拒绝后反复弹系统授权框，系统开关本身也只在系统设置里。从系统设置返回 App 时会重新读取权限状态；App 在前台时收到结果也会显示横幅。结果通知仍可能受专注模式、静音、系统通知设置或后台调度影响而延迟或不显示，最近结果始终保存在本机；通知权限开关不影响蓝牙控车是否执行。**已收到车辆应答**仅表示收到协议回包；**结果未确认**可能是提交后超时或中断，先查看车辆实际状态再决定下一步。系统“快捷指令”运行结束本身也不等于车辆动作完成。

小组件只显示固定操作按钮，不展示推测的门锁、连接或操作结果。扩展不读取或保存车辆密钥，不使用 App Groups 或 Keychain Sharing；实际蓝牙和 Keychain 访问在主 App 中完成，若系统未将请求交给主 App 则拒绝发送。本版这些后台执行路径仍待真机及实车验证。

旧 URL 导航入口继续接受 `vehicleble://widget/panel`、`/unlock`、`/lock`、`/trunk` 四条完整固定地址；它们打开 App 并等待用户确认，不直接发送车辆指令。其他操作、参数或地址形式会被忽略。0.2.7 的新桌面小组件和 App 快捷指令使用上述后台流程。

## 0.2.12 方向盘门锁图标、0.2.11 圆形底板修复、0.2.10 单个圆形锁屏小组件、0.2.9 矩形小组件与 0.2.8 的切换逻辑、通知修复

**0.2.12 门锁与尾门图标区分**：0.2.11 的单图标“门锁”使用打开的前车门 `car.side.front.open.fill`，在很小的锁屏圆形组件中容易看成打开的后备箱。本版只把门锁图标改为方向盘 SF Symbol `steeringwheel`；尾门保持打开的车尾 `car.side.rear.open.fill`。两个组件的 Widget kind、显示名、`ToggleVehicleLockIntent` / `ToggleVehicleTrunkIntent`、无障碍标识、`AccessoryWidgetBackground()` 系统圆形底板、细圆环与按钮行为均未改变。原矩形双按钮 `VehicleBLELockScreenToggles` 的布局、kind、按钮标识和图标（`arrow.triangle.2.circlepath`、`car.fill`）也完全保留。桌面小组件、快捷指令、iOS 18 控制项、设置页通知权限处理与后台动作策略均未改动。

**0.2.11 圆形底板与图标修复**：0.2.10 的两个单图标圆形锁屏小组件在部分 iOS 版本上只显示图标、没有圆圈。本版改为 WidgetKit 官方推荐结构：`ZStack` 最底层放 `AccessoryWidgetBackground()`，其上叠加 `Circle().strokeBorder(Color.primary.opacity(0.30), lineWidth: 1)` 细圆环，再放 `Button(intent:)`；`.containerBackground(for: .widget)` 只返回 `Color.clear`，不再把 `AccessoryWidgetBackground()` 单独放进 `containerBackground`。门锁图标由 `lock.fill` 换成打开的车门 `car.side.front.open.fill`，尾门图标由 `car.fill` 换成打开的车尾 `car.side.rear.open.fill`（SF Symbols 4.1，iOS 16.1 起可用，满足当前小组件最低系统要求）。两个组件的 Widget kind、显示名“门锁 / 尾门”、`ToggleVehicleLockIntent` / `ToggleVehicleTrunkIntent` 与无障碍标识均未改变；原矩形双按钮 `VehicleBLELockScreenToggles` 的 kind、按钮标识和图标（`arrow.triangle.2.circlepath`、`car.fill`）保持原样。

**0.2.10 单图标锁屏小组件**：新增两个独立 `StaticConfiguration`：`VehicleBLELockScreenLock`（显示名“门锁”）和 `VehicleBLELockScreenTrunk`（显示名“尾门”），均为 WidgetKit `.accessoryCircular` 单个圆形小组件，各有一个 `Button(intent:)` 和一个图标。门锁按钮调用已有 `ToggleVehicleLockIntent`，尾门按钮调用已有 `ToggleVehicleTrunkIntent`；两个按钮都只显示单个图标，不读取或展示实时车辆状态，不扫描车辆、不重试，也不由扩展直接访问蓝牙或密钥。原 0.2.9 的 `VehicleBLELockScreenToggles` 矩形双按钮小组件保持不变，两个新组件与它并列出现在小组件列表中。

**0.2.9 锁屏小组件**：新增 `VehicleBLELockScreenToggles`（WidgetKit `.accessoryRectangular`，显示名“车辆锁屏操作”），同一矩形小组件内提供 **切换上锁** 与 **切换后备箱** 两个 `Button(intent:)`。它不读取或展示实时车辆状态，不扫描车辆、不重试；两个按钮分别调用已有 `ToggleVehicleLockIntent` 和 `ToggleVehicleTrunkIntent`，与快捷指令及 iOS 18 控制项共用同一后台鉴权、车况上报有效期、冷却和结果记录。仍可能要求面容 ID、触控 ID 或密码验证，实际可用性取决于系统是否把按钮请求交给主 App。

**能否读取当前解锁状态**：车辆鉴权后会推送 20 字节的 `0A` 状态报告，其中第 5–8 字节（从 0 开始计数为 `bytes[4..<8]`）按大端组成 32 位状态字。原 App 只把状态字低四位 `statusWord & 0x0F` 当作锁车报告：低四位为 0 视为已锁，非 0 视为未锁；原协议没有单独的“查询门锁”指令，界面显示的“已锁 / 未锁”只来自这一上报，不是独立测得的实锁确认。状态报告只在当前鉴权会话内有效，历史抓包中也出现过锁位与按钮动作不一致，所以 App 不会把它称为“已确认锁好”。

**切换上锁**：快捷指令 `切换上锁`、0.2.10 起锁屏圆形小组件“门锁”（0.2.12 显示方向盘）、0.2.9 矩形小组件“切换上锁”以及 iOS 18 锁屏控制项“切换上锁”都走同一条后台策略。只有在本次后台请求已经取得可用鉴权会话、并收到 15 秒以内的状态报告时，才由低四位决定方向：报告已锁（低四位为 0）就请求开锁，报告未锁（低四位非 0）就请求上锁。方向一旦决定便固定到本次请求结束，之后重复或相反的推送不会中途翻转；没有报告、报告已过期、洗修模式开启或绑定被改动时不会发送，结果为“未发送”，不会猜测方向。等待状态回包和全流程合计仍受 25 秒后台时限约束。

**打开 / 关闭 / 切换后备箱**：已还原的原 App 指令里，后备箱只有一条通用控制指令 `83 00`，没有独立的打开、关闭操作码，也没有已证实的后备箱开合状态位。因此 `打开后备箱`、`关闭后备箱`、`切换后备箱` 三个快捷指令和旧的后备箱入口发送的是同一条指令，结果文案对打开 / 关闭会标注“（发送切换指令）”。一个“切换后备箱”快捷指令可以反复运行：只有车辆固件把这条通用指令实现为按当前尾门状态切换时，连续运行才会交替打开、关闭；是否自动关闭取决于车辆是否有电动尾门，App 无法验证结果。

**锁屏入口**：App 无法自动往用户锁屏上添加控件。0.2.10 起，除了 0.2.9 保留的矩形双按钮小组件“车辆锁屏操作”，App 还提供两个独立的单个圆形锁屏小组件：**门锁**（系统圆形底板 + 细圆环 + 方向盘图标，切换上锁）与 **尾门**（系统圆形底板 + 细圆环 + 打开的车尾图标，切换后备箱）；iOS 18 及以上还可在控件库分别添加这两个直接控制项（`ControlWidgetButton`），两者都仅在点按时发送一次请求，不显示实时状态。其他五个操作，或不到 iOS 17.2 的环境，仍用系统“快捷指令”控件绑定自己保存的快捷指令。锁屏小组件、控制项和快捷指令仍受系统身份验证要求约束，不能绕过面容 ID、触控 ID 或密码。

**通知开关**：原设置页只有一个按钮，既不随从系统设置返回而刷新权限，也在已拒绝后再次调用授权申请（iOS 不会再次弹窗），且 App 在前台时未设置通知代理，结果横幅不显示，看起来像开关无效。本版改为：按钮文案和说明跟随系统权限状态；未决定时申请授权，已拒绝 / 已允许时打开系统设置；回到前台自动刷新；按要求把通知代理指向 AppDelegate 以在前台显示横幅。结果通知只做反馈，不带操作按钮，也不会触发第二次控车。

### 本版验证状态

GitHub Actions [构建 #38](https://github.com/duanyiba/mzd-ble-key/actions/runs/52924579189) 在 GitHub-hosted `macos-26`（arm64，runner `GitHub Actions 1000000476`）上**整个工作流成功，全部步骤通过**：协议编解码、绑定导入、前台自动连接、小组件路由、后台动作策略各步骤通过；Xcode 26.6 / Build version 17F113 / iOS SDK: 26.5 完成 Release 设备与 iOS 模拟器构建，并通过 iPhone Air 上的绑定导入、组件入口及后台调度 UI 测试，随后生成未签名 IPA 且 `unzip -tq` 完整性检查通过。发布资产已独立核验 `SHA256SUMS.txt`、IPA ZIP CRC、`Payload/VehicleBLE.app/Info.plist` 与 `Payload/VehicleBLE.app/PlugIns/VehicleBLEWidget.appex/Info.plist` 的版本 `0.2.12`（build 14），核对源码与扩展二进制包含原矩形小组件 `VehicleBLELockScreenToggles`、两个圆形小组件 `VehicleBLELockScreenLock`、`VehicleBLELockScreenTrunk` 的 kind 与按钮标识及打开尾门 `car.side.rear.open.fill`，旧的前门 `car.side.front.open.fill` 已不存在；源码确认门锁单图标使用短字符串 `steeringwheel`（Swift 小字符串会内联到指令，不保证以连续字节出现在二进制中）；`VehicleBLE-unsigned.ipa` 的 SHA-256 为 `dcff3bcba98a3db4a25de7ccfd6bca62bab5589fbab5a4d3bd8ffd08daf929b7`（556098 字节）。详情见 [Release v0.2.12](https://github.com/duanyiba/mzd-ble-key/releases/tag/v0.2.12) 与 [构建 #38](https://github.com/duanyiba/mzd-ble-key/actions/runs/52924579189)。上一版 0.2.11 的验证记录保留在 [Release v0.2.11](https://github.com/duanyiba/mzd-ble-key/releases/tag/v0.2.11)。**尚未实车验证**：CI 的蓝牙状态与后台路径使用受控测试或模拟环境，不能替代真实门锁、实体尾门、车辆固件、真机锁屏小组件或通知横幅验证；请在真机上分别手动添加“门锁”和“尾门”，确认方向盘、打开的车尾、圆形底板和细圆环正常显示并点按核对行为，同时确认原“车辆锁屏操作”仍显示两个按钮。

实车建议至少确认：① 覆盖安装 0.2.12 并打开 App 后，在真机锁屏移除旧组件，再分别添加“门锁”和“尾门”圆形小组件，确认门锁显示**方向盘**、尾门显示**打开的车尾**，两者仍有系统圆形底板 + 细圆环，不会自动打开主 App，并点按核对系统身份验证及本机“最近结果”；② 同时确认原“车辆锁屏操作”矩形小组件仍并列显示“切换上锁”和“切换后备箱”，图标保持 `arrow.triangle.2.circlepath` 与 `car.fill`；③ 已锁车状态下运行“切换上锁”或点按“门锁”，结果应为“开锁：…”并核对车辆是否开锁；未锁状态再运行一次，结果应为“上锁：…”；④ 连续运行或点按同一个“切换后备箱 / 尾门”两次，核对车辆是否交替开合，以及不带电动尾门的车关闭是否有效；⑤ 状态报告缺失 / 超过 15 秒时是否提示未发送；⑥ 被拒绝通知后按钮是否显示跳转系统设置，授权后从设置返回是否刷新，前台执行时是否出现横幅。

## 新增控制与清晰状态

首页分别显示手机蓝牙、车辆连接和车辆鉴权。手机“蓝牙已开”只表示系统蓝牙可用，车辆“已连接”只表示蓝牙链路已建立；两者都不代表鉴权通过。鉴权“待开始”包括服务发现等准备阶段，“进行中”表示获取挑战或提交认证，“未完成”只说明尚未取得通过结果，不能单凭这三个字认定密钥错误。顶部直接显示具体阶段或失败原因，点按可查看完整状态，设置页也保留完整文字。鉴权通过后等待有效车辆状态，收到洗修模式开启报告时暂停控车；界面会显示具体限制。

- 启动：5、10、15、20、25、30、35、40 分钟，默认 15；需状态检查通过并由用户再次确认车辆已上锁、处于停车挡、不在维修中且现场通风。时长是协议请求值，实际执行由模块决定。
- 熄火：独立操作，发送前确认车辆已安全停稳。
- 后备箱控制：原协议为单一切换命令，不能承诺独立开或关；关闭需要车辆具备相应电动尾门功能。0.2.8 的“打开后备箱 / 关闭后备箱 / 切换后备箱”快捷指令同样只发这一条指令，只是入口名称和结果文案不同。
- 切换上锁（快捷指令）：不是新的车辆指令，而是根据当前会话 15 秒内的锁车报告，在 `81 01`（开锁）与 `81 00`（上锁）之间选择其一；报告缺失或过期时不发送。
- 升窗、降窗：保留原 App 固定控制范围，不承诺指定窗户、天窗范围或开度。

发动机启动仅接受当前会话 15 秒以内的状态，并复现原 App 的低四位检查；bit 19 表示设备报告的洗修模式。历史日志中的锁位与按钮动作存在不一致，所以状态检查不等于证明车辆实际已锁，也没有自动验证停车挡。不得用写入确认或“上锁请求已发送”替代实车确认。状态过期时点“刷新车辆状态”，只重新连接并鉴权，不发送车辆动作。

新增功能的命令组装已与原 ARM64 指令进行 144 组离线对照；新增功能仍缺用户车辆上的实际回包和动作验证。不要把离线编码与编译通过当作实车测试通过。
