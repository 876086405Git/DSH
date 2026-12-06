# 后台屏首帧就绪与安全窗口

Refs #621、#515 第1点。近黑像素不证明 FLAG_SECURE：初始未绘制、普通黑色画面和被保护内容都可能近黑。当前 ImageReader 后台屏捕获没有可靠 FLAG_SECURE 检测源；保留显式 secureWindow 错误优先级，不把该已有分支描述为可靠检测器。

一次 capture 只创建一个 ImageReader、设置一次 surface，共用原2500毫秒等待期限。首帧近黑后先关闭 Image，再短等至多200毫秒且不超过剩余期限，最多额外取得一帧；不重复 launch、tap、text、scroll、key，也不为重试再次读取整棵树。

已知无帧到期或两帧仍近黑时不输出截图。如果本次 readTree 成功返回非空可见原生树，沿既有 tree-only 路径返回这些元素，保留原 complete、overflow、来源与脱敏事实；不能把不完整树改成完整。可选 imageUnavailable=true 只说明本次没有可用图片，正文提示仅有文字，不能使用 tap_xy 或 OCR；它不证明 FLAG_SECURE。不为此增加读树，不重放刚才的动作。

若本次树为空或不存在，纯 OP_OBSERVE 仍返回 frameNotReady；BackgroundDisplay 的失败读取路径清掉旧screen/element标识。已经派发的动作保持原OK结果，观察Bundle返回 frameNotReady=true、secure=false、n=0，不含image或element数组；BackgroundDisplay产生明确“画面尚未就绪；稍后仅重新读屏，不要重放刚才动作”快照，同时清掉旧元素与比较缓存。不能用上次的树替代本次失败的树。

IMAGE_OMITTED 仍只表示秘密/控件树不完整，不承载未就绪；原完整树、秘密脱敏与截图限制保持。显式secure错误仍优先。树读取错误按既有纯读传播/写后观察可省略的区别处理，不由黑帧改写；截图格式/编码等故障不归类为frameNotReady。截图取消/中断必须立即退出；其它截图故障保持原有“没有截图但仍可读取有效树”的语义，纯读与写后观察均不因这些故障新增整次失败，也不把它们标为frameNotReady。无新增权限、自检或FLAG_SECURE绕过。

验证需分别记录真实 JVM、Android 和设备执行范围，不能把缺少平台 API 导致的编译失败算语义首红。设备复现应对照：正常应用冷启、持续黑画面且原生树非空、无帧且树为空、明确不可读树、取消/释放和动作次数，并记录等待上界。后台捕获没有可靠 FLAG_SECURE 来源，不能从黑画面反推该标志；原生树可读性与图片可用性须分别记录。
