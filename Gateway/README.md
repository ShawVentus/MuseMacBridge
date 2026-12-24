# 已有微信入口的适配示例

这是面向开发者的可选接口。普通用户请看[独立安装说明](../docs/guide.md)。只有 DMG 和这个示例不能自动接管现有机器人。

适用场景是已有服务已负责登录、筛选绑定用户和收发微信，且有经过授权的 Muse 窗口工具。原服务保持唯一的微信收件进程。Swift 程序以 `--gateway` 启动，读取一份标准输入 JSON，返回一份标准输出 JSON 后退出。它不读取微信凭据，不启动第二个收件进程，不开放网络端口。

## 接口分工

- [adapter.mjs](adapter.mjs) 导出 `createGateway({binary, ax, get, put, log, route, focus})`。宿主提供已验证的应用内可执行文件绝对路径、窗口读写函数、持久键值存储。日志只能记录状态。可选的 `focus` 用于激活 Muse。测试中的模拟窗口见 [test.mjs](test.mjs)。
- `ax()` 返回 `{rows}`，行结构见 [Gateway.swift](../Sources/MuseMacBridge/Gateway.swift)。`ax('type', ...)` 和 `ax('press', ...)` 由宿主核对进程、焦点、草稿、控件路径和按钮标签后执行。宿主不得将其他应用或会话的内容传入。
- 只有宿主初始化完成后，才在用户专属、权限为 0700 的 `~/Library/Application Support/MuseMacBridgeGateway` 目录创建内容为 `legacy` 的 `route` 文件。这是本机选择器，单独创建文件不会完成接入。
- 宿主先确认主聊天，初始化 `mainCursor` 为最近 2 至 12 条可见消息的指纹 JSON 数组。每条以 `user:` 或 `assistant:` 拼接正文后取 UTF-8 SHA-256 小写十六进制。初次只建立起点，不发历史消息。
- 在验证微信绑定人、拒绝非私聊、按消息 ID 去重后，串行调用 `await gateway.handle(parts, id, send)`。返回 true 表示已处理，false 才由原服务接管。不得在结果不明时再向另一路提交同一请求。
- 宿主在没有提交操作时调用 `gateway.scan(rows)`。返回 null 表示沿用旧版扫描；返回计划时，连续两次核对相同的 signature 后，把 replies 与新 cursor 在同一事务中写入宿主队列。异常时保持原位置，避免重复转发。宿主负责实际投递、分段失败处理及收件确认。
- 切换命令为 `/新版`、`/旧版`、`/版本`。示例中的 `/codex` 和 `/muse` 会交还旧宿主，仅在原宿主支持这些命令时有意义。

## 验证范围

适配器与一个已有宿主完成过一次微信到 Muse 再到手机的真实文字往返。其他部署需自行验证。仓库不包含任何个人宿主程序、服务配置、聊天库、窗口工具安装实例或登录信息。宿主如何保存数据由宿主自身决定。
