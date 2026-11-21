# 蓝牙车钥匙 · 本地控车工程

0.2.5（build 7）：打开或切回 App 时优先连接记住的车辆，无法恢复或连接失败时再限时查找，不再每次都先扫描。每次连接仍重新完成车辆鉴权，不自动执行开锁、启动等动作。本版直接连接流程尚待用户车辆上的实际验证。

0.2.4（build 6）：默认开启“打开 App 自动连接”。打开 App 或回到前台时自动查找已保存车辆，扫描最长 12 秒，连接后仍须完成车辆鉴权；与“断线后自动尝试重连”分别设置。主动断开后停止本次自动连接，下次打开 App 再尝试。自动连接不会执行任何控车动作。同时统一主控、状态和设置图标的尺寸比例，并随系统字体缩放。本版自动连接尚未完成用户车辆上的实车验证。

用户已反馈 0.2.3 安装后可用，后续反馈 0.2.4 每次打开仍会先扫描。本版据此改为优先连接记住的车辆；这些用户反馈不代表全部控车功能、异常场景或 0.2.5 直接连接均已完成实车验证。

0.2.3（build 5）：增加深蓝底、青色与白色汽车钥匙图标，接入 AppIcon 资源目录，补齐 iPhone 桌面、设置、搜索和通知所需尺寸。

0.2.2（build 4）：针对真实 iPhone Air 上“文件可见但点选后无反应”的反馈，改用 UIKit 文件复制导入及代理回调，串行处理面板关闭、读取和反馈；增加用户主动粘贴绑定 JSON/XML 的独立入口。粘贴内容遮蔽显示，不自动读取剪贴板；取消或退出会清空临时内容。首页按可用高度调整按钮大小，提高深色模式下的可读性，保留所有操作首屏可达和大字体滚动。原设备上的文件选择问题尚不能仅凭编译判定已解决，需更新后确认。

0.2.1（build 3）调整：文件选择器允许选择通用文件，再按内容校验 JSON/plist，避免文件提供方没有正确标记类型时绑定文件变灰。首页采用紧凑蓝牙状态和两列四行按钮（七项控车操作及刷新）；连接、绑定、诊断集中到右上角“设置”。普通字号针对小屏竖屏布局；放大字体或横屏时保留滚动。导入结果使用提示框显示。

这是针对已绑定 TBox6 车辆的独立 iOS 客户端源码，最低支持 iOS 16。已接入本地绑定导入、蓝牙扫描与连接、车辆鉴权、开锁、上锁、启动、熄火、后备箱控制、升窗和降窗，以及有限自动重连和诊断导出。界面不包含会员到期弹窗；使用已有车辆绑定完成鉴权，不创建或更改车辆授权。所有车辆动作仅由用户主动触发；连接、靠近和重连不会自动执行动作。

2026-11-20：已分析可解密的原 App，并用用户实际偏好文件中的绑定资料离线核对已采集会话：鉴权吻合，三条指令依次为“解锁 → 上锁 → 解锁”，校验均通过。此结果只验证已有报文与算法的一致性，没有验证新会话或车辆物理动作。工程中不附带用户真实密钥、偏好文件或蓝牙抓包。

**初版已于 2026-11-21 完成云端 Swift 测试、模拟器和真机编译，生成未签名 IPA。云端验证记录见 analysis/云端构建验证.json；用户对 0.2.3 的使用反馈见上方说明。** 构建通过不能证明蓝牙稳定性或车辆物理动作。`analysis/` 中旧文档是此前阶段记录，其中“原程序仍加密”“尚未还原协议”等内容已被后续进展更新。

## Windows 用户：在自己的云端 macOS 构建

工程附带 GitHub Actions 工作流 `.github/workflows/build-ios.yml`。向 `main` 分支推送 App、Xcode 工程、测试、构建脚本、此工作流或 `.gitattributes` 的变更时自动构建，也保留手动运行入口。它使用 macOS 构建机，先运行合成协议用例，再编译模拟器和真机目标，最后生成**未签名 IPA**。流程不需要 Apple 账号、证书、车辆绑定或 GitHub 自定义 secrets，也不进行签名。[GitHub 工作流触发说明](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)

1. 在自己的 GitHub 账号建立私有仓库，把本工程的内容放在仓库根目录：`VehicleBLE.xcodeproj`、`VehicleBLE/`、`Tests/`、`scripts/`、`.github/`、`.gitattributes`、`.gitignore` 和本 README。注意包含以点开头的 `.github` 目录；不要把整个工作目录或车辆资料上传。
2. 将工程提交到 `main` 分支后，在 **Actions → Build unsigned iOS app** 查看自动启动的构建。也可点 **Run workflow** 手动重跑；工作流必须位于仓库默认分支才会出现该入口。如果默认分支不是 `main`，请相应调整工作流的 `push.branches`。[GitHub 手动运行说明](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow)
3. 等待各步骤成功后，在该运行页面的 **Artifacts** 下载 `VehicleBLE-unsigned-运行编号`。其中有 `VehicleBLE-unsigned.ipa`、SHA-256 校验文件及 Xcode/SDK 构建信息。产物保留 7 天，不发布 Release。
4. 未签名 IPA 不能直接装进普通 iPhone。需要在自己的签名环境中完成签名和描述文件配置，再安装测试；下节给出 Mac/Xcode 路径。云端编译解决的是没有本地 Mac 的编译问题，签名仍是后续步骤。

也可在已经建立并上传源码的仓库中使用 GitHub CLI 手动触发和查看进度：

```powershell
gh workflow run build-ios.yml
gh run watch
```

GitHub 官方提供 `macos-15` runner。私有仓库运行会使用账号的 Actions 额度，超额可能计费；启动等待和可用 Xcode 版本由构建镜像决定，实际版本会写入构建信息。[GitHub runner 说明](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)

## 有 Mac 后：编译、签名和安装

安装完整 Xcode 及 iOS SDK，在终端进入本工程目录：

```bash
bash Tests/run-codec-tests.sh
bash scripts/check-build.sh
bash scripts/build-unsigned.sh
```

第一步运行不含真实车辆资料的协议合成用例；第二步检查模拟器目标编译；第三步使用 `iphoneos` SDK 构建真机 `.app`，将其放入 `Payload/VehicleBLE.app` 后打包到 `build/UnsignedExport/VehicleBLE-unsigned.ipa`。这里关闭签名，没有生成可安装的分发包。模拟器编译不验证真实蓝牙。

直接真机调试：用 Xcode 打开 `VehicleBLE.xcodeproj`，在 target 的 **Signing & Capabilities** 选择自己的团队和唯一 Bundle Identifier，连接 iPhone、启用 Developer Mode，选择该手机后运行。使用独立 Bundle ID，不覆盖原 App。[Apple 真机分发与安装说明](https://developer.apple.com/documentation/Xcode/distributing-your-app-to-registered-devices)

需要已签名 IPA 时，先用 Xcode 的 Archive / Distribute App 选择适合自己设备的导出方式，取得该 Xcode 版本生成的 `ExportOptions.plist`，再运行：

```bash
TEAM_ID=ABCDE12345 BUNDLE_ID=com.yourname.vehicleble \
  bash scripts/build-ipa.sh /绝对路径/ExportOptions.plist
```

脚本使用自动签名，归档位于 `build/VehicleBLE.xcarchive`，导出位于 `build/Export`。开发或 Ad Hoc 真机分发需要适用的签名证书及私钥、匹配的 App ID/描述文件，且目标 iPhone 的设备标识（UDID）必须注册并包含在相应描述文件中；Ad Hoc 还需具备对应 Apple Developer Program 资格。证书和私钥留在自己的签名环境，无需交给此工程或云端无签名工作流。[Apple Ad Hoc 描述文件要求](https://developer.apple.com/help/account/provisioning-profiles/create-an-ad-hoc-provisioning-profile/)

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

0.2.5 需要完成本版云端检查及授权车辆上的直接连接与失败后查找验证。若协议用例或编译失败，应先根据失败日志修正源码；若鉴权失败或收到异常响应，应保留诊断、检查车辆资料与协议，不直接重复发送控制请求。

## 新增控制与清晰状态

首页分别显示手机蓝牙、车辆连接和车辆鉴权。鉴权通过后等待有效车辆状态，收到洗修模式开启报告时暂停控车；界面会显示具体限制。

- 启动：5、10、15、20、25、30、35、40 分钟，默认 15；需状态检查通过并由用户再次确认车辆已上锁、处于停车挡、不在维修中且现场通风。时长是协议请求值，实际执行由模块决定。
- 熄火：独立操作，发送前确认车辆已安全停稳。
- 后备箱控制：原协议为单一切换命令，不能承诺独立开或关；关闭需要车辆具备相应电动尾门功能。
- 升窗、降窗：保留原 App 固定控制范围，不承诺指定窗户、天窗范围或开度。

发动机启动仅接受当前会话 15 秒以内的状态，并复现原 App 的低四位检查；bit 19 表示设备报告的洗修模式。历史日志中的锁位与按钮动作存在不一致，所以状态检查不等于证明车辆实际已锁，也没有自动验证停车挡。不得用写入确认或“上锁请求已发送”替代实车确认。状态过期时点“刷新车辆状态”，只重新连接并鉴权，不发送车辆动作。

新增功能的命令组装已与原 ARM64 指令进行 144 组离线对照；新增功能仍缺用户车辆上的实际回包和动作验证。不要把离线编码与编译通过当作实车测试通过。
