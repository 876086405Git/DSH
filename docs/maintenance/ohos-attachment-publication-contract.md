# 鸿蒙本机附件持久化边界

[#2499](https://github.com/ccch1mneyyy/dsh-go/issues/2499) 中，鸿蒙本机引擎在创建附件存储前逐级打开 `DSH_HOME` 的祖先目录。应用沙箱允许遍历系统祖先，但不允许打开它们做目录同步，导致附件写入失败。文件选择与图片解码不是这条链路的一部分。

- ArkTS 启动前逐级确认应用私有的 `runtime/rootfs/root/.dsh`，并同步每项的父目录，即便该项已存在。这样建目录后同步失败的启动可以安全重试。原生宿主核对规范化布局、拒绝符号链接重定向，并在进入 Node 前设置 `HOME` 和 `DSH_HOME`。
- 鸿蒙主引擎的预加载仅为启动时已校验、精确等于 `HOME/.dsh` 的 `DSH_HOME` 提供 `HOME` 边界。插件随后改写环境变量不会改变边界；配置路径不匹配时，保留通用同步规则。
- 首次写入仍同步 `HOME`（持久化 `.dsh` 目录项），但不开其父目录。附件目录和文件的同步、哈希校验与发布流程保持不变。边界内的 I/O 失败仍返回 `ATTACHMENT_WRITE_FAILED`，首次屏障失败不会缓存为成功。
- 覆盖补丁仅选入 OHOS；普通主机、Android Direct 与远程引擎的行为不变。

[runtime-channel.test.mjs](../../tooling/ohos/tests/runtime-channel.test.mjs) 验证启动重试不会跳过已存在目录的同步，[publication-startup.py](../../runtime/tests/ohos/publication-startup.py) 核对启动快照及符号链接反例，[publication-platform.test.mjs](../../runtime/tests/ohos/publication-platform.test.mjs) 对实际补丁的附件上传路径注入外层 `EACCES` 与内层 `EIO`，验证失败重试、读回字节和非 OH 对照。Linux 模拟不代替签名 HAP 上的真机上传验证。
