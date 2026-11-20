TBoxCodec 离线验证

在装有 Xcode / Swift 编译器的 Mac 上，在工程根目录执行：
  bash Tests/run-codec-tests.sh

脚本只编译并运行 Foundation 命令行代码；不加载 App，不使用蓝牙，不访问网络。
codec-fixtures.json 由已通过原 ARM64 指令对照的 Python 模块生成，所有 key/challenge/payload
均为固定种子的合成数据，不包含用户车辆凭据或真实抓包。

测试比较变换结果、上下文派生、signed-byte FNV、连续多次打包的状态推进、逆变换，
并检查长度错误、校验错误、序号字节序、锁/解锁的明文标识。
Swift 打包器明确初始化 18 字节暂存区，测试向量使用完全相同的零初始化条件。
原始 App 命令路径可能包含未初始化的填充字节；不能要求历史密文与这些合成向量相同。

这些文件仅用于离线命令行测试，不应加入 iOS App target。
这套测试通过也不等同于真机 BLE 连接、设备鉴权或车辆执行测试。
